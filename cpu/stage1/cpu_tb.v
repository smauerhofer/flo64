// cpu_tb.v: the whole processor (../cpu.v) on random machine code (make test).
//   The code is in a memory that begins empty: a line that is asked for the first time gets the
//   next instructions of code.txt. Now and then a line changes, as if a store had changed it:
//   that tests the snoop, and no loop runs for ever. The same line, asked for again, is
//   the same again.
//   Each instruction that leaves stage 4 is written to trace.txt; ../stage2/check_trace.py does
//   the same ones. Here is checked that every instruction fetched is what the memory holds.
//   The data is in a memory of its own, behind the data port, that answers after 1 to 12 ticks; to half of
//   the loads the D-cache's short way answers at once, with what is in the memory now. The
//   devices answer with any data, and to some stores with "no room".
//   vvp cpu_tb.vvp +code=<file> +trace=<file> +seed=<n>

`timescale 1ns/1ps
`include "control.vh"

module cpu_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset = 1;
    reg [8*200-1:0] codefile, tracefile;
    integer seed, fc, ft, got, i, lines = 0;
    function integer rnd(input integer n); rnd = $unsigned($random(seed)) % n; endfunction

    // ================================================================ the processor
    wire         line_sel, b_sel, b_we, b_line, io_sel, io_we;
    wire [31:5]  line_addr, next_line;
    reg  [255:0] line_data = 0, b_rdata = 0;
    reg          line_ready = 0, b_ready = 0, io_ready = 0, io_full = 0;
    wire [31:3]  b_addr;
    wire [7:0]   b_be;
    wire [255:0] b_wdata;
    wire [1:0]   io_size;
    wire [20:0]  io_addr;
    wire [63:0]  io_wdata;
    reg  [63:0]  io_rdata = 0, q_cell = 0;
    reg          q_hit = 0;
    wire [31:3]  q_addr;
    wire [13:5]  q_index;
    reg  [13:5]  q_was;
    reg  [31:5]  next_was;
    integer      n_quick = 0;
    wire [12:0]  st;
    reg          irq = 0, irq_live = 1, lock = 1;
    reg  [5:0]   irq_num = 0;
    wire         asks = irq & (7'd64 - {1'b0, irq_num} > st[12:6]);
    cpu dut (
        .clk(clk), .reset(reset), .line_sel(line_sel), .line_addr(line_addr), .line_data(line_data),
        .line_ready(line_ready), .next_line(next_line), .irq(asks), .irq_num(irq_num), .irq_live(irq_live),
        .boot_lock(lock), .b_sel(b_sel), .b_we(b_we), .b_line(b_line), .b_addr(b_addr), .b_be(b_be),
        .b_wdata(b_wdata), .b_rdata(b_rdata), .b_ready(b_ready), .q_index(q_index), .q_addr(q_addr), .q_hit(q_hit), .q_cell(q_cell),
        .snoop(), .io_sel(io_sel), .io_we(io_we),
        .io_size(io_size), .io_addr(io_addr), .io_wdata(io_wdata), .io_rdata(io_rdata), .io_ready(io_ready),
        .io_full(io_full), .st(st));
    wire         mem_stall = dut.mem_stall, fault = dut.fault, x_valid = dut.x_valid;
    wire         x_load = dut.x_load, x_store = dut.x_store;
    wire [1:0]   x_size = dut.x_size;
    wire [63:0]  x_addr = dut.x_addr, x_wdata = dut.x_wdata;
    wire [4:0]   x_scf = dut.x_scf;
    wire [63:0]  smask = (x_size == 2'd0) ? 64'hFF : (x_size == 2'd1) ? 64'hFFFF :
                         (x_size == 2'd2) ? 64'hFFFF_FFFF : {64{1'b1}};
    wire [63:0]  xdata = dut.m_result;

    // ================================================================ the memory
    // the whole address space: the lines that were written are in a table, found by their address;
    // a cell that never was written has a value made from its address
    localparam   PLACES = 16384;
    reg  [31:5]  place [0:PLACES-1];
    reg          taken [0:PLACES-1];
    reg  [255:0] store [0:PLACES-1];
    integer      pi, n_taken = 0;
    reg  [255:0] ml;
    task find(input [31:5] a);                     // pi = its place, or the free one for it
        begin
            pi = (a ^ (a >> 11)) & (PLACES - 1);
            while (taken[pi] && place[pi] !== a) pi = (pi + 1) & (PLACES - 1);
        end
    endtask
    function [63:0] never(input [31:3] a); never = {35'd0, a} * 64'h9E37_79B9_7F4A_7C15; endfunction
    task mem_read(input [31:5] a);
        begin
            find(a);
            ml = taken[pi] ? store[pi] : {never({a, 2'd3}), never({a, 2'd2}), never({a, 2'd1}), never({a, 2'd0})};
        end
    endtask
    task forget;
        begin for (pi = 0; pi < PLACES; pi = pi + 1) taken[pi] = 0; n_taken = 0; end
    endtask
    initial forget;
    reg          b_on = 0;                         // an access is going on, with these
    reg  [326:0] b_held;
    integer      b_wait = 0, io_wait = 0, io_count = 0, bk;
    reg          io_on = 0;
    reg  [87:0]  io_held;
    integer      n_hit = 0, n_fresh = 0, n_fill = 0, n_drop1 = 0, n_out = 0, n_job = 0, n_sbh = 0, n_io = 0, n_full = 0;

    // ================================================================ the code: 2048 lines
    // code_of: the address a line has here; two addresses that share a place are never both here
    reg  [255:0] code [0:2047];
    reg  [31:16] code_of [0:2047];
    reg          there [0:2047];
    initial for (i = 0; i < 2048; i = i + 1) there[i] = 0;
    reg          over = 0;
    reg  [31:0]  word;
    integer      at, k;
    reg  [255:0] made;
    task make_line(input [4:0] from);              // an instruction begins at from
        begin
            at = 0;
            while (at < 32) begin
                got = $fscanf(fc, "%h", word);
                if (got != 1) begin over = 1; word = 0; end
                for (k = 0; k <= word[7:6]; k = k + 1) begin
                    if (at < 32) made[8*at +: 8] = word[8*k +: 8];
                    at = at + 1;
                    if (at == from) k = 4;
                end
            end
        end
    endtask

    // ================================================================ the line port
    reg          reading = 0, sampled, fresh_line;
    reg  [31:5]  want;
    reg  [255:0] sample;
    integer      wait_n;

    // ================================================================ for the trace
    reg  [31:0] e_instr, e_pc, m_instr, m_pc;
    reg  [1:0]  e_step, m_step;
    reg         e_inj, m_inj;
    reg  [13+32*6+64*2+32*12-1:0] snap;
    task take_snap;
        snap = {st, dut.ex.psp0, dut.ex.rsp0, dut.ex.psp1, dut.ex.rsp1, dut.ex.fp, dut.ex.lsp, dut.ex.tmpl, dut.ex.tmph,
            dut.ex.lims.lim[0], dut.ex.lims.lim[1], dut.ex.lims.lim[2], dut.ex.lims.lim[3], dut.ex.lims.lim[4],
            dut.ex.lims.lim[5], dut.ex.lims.lim[6], dut.ex.lims.lim[7], dut.ex.lims.lim[8], dut.ex.lims.lim[9],
            dut.ex.lims.lim[10], dut.ex.lims.lim[11]};
    endtask

    // ================================================================ each tick
    integer     quiet = 0, waited = 0, excs = 0, resets = 0, ticks = 0, sn, wrong = 0;
    integer     n_ref = 0, n_loop = 0, n_ret = 0, n_late = 0, n_drop = 0, n_bad = 0, n_line = 0, n_five = 0, n_fp = 0, n_raise = 0;
    reg         q_act, forced = 0, played = 0;
    reg  [31:5] pl;
    reg  [31:0] fpc;
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("code=%s", codefile)) $finish;
        if (!$value$plusargs("trace=%s", tracefile)) $finish;
        fc = $fopen(codefile, "r"); ft = $fopen(tracefile, "w");
        lock = (seed % 3 != 0);                    // in some runs the boot RAM can be written
        $fdisplay(ft, "LOCK %0d", lock);
    end

    integer in_reset = 3;
    always @(posedge clk) begin
        q_act = !reset & dut.ex.act;
        q_was = q_index; next_was = next_line; n_quick = n_quick + (dut.mem.quick & !reset & mem_stall);
        if (!reset) begin
            ticks = ticks + 1;
            // ---- fetch: what goes into f_* is what the memory holds now
            fpc = dut.fe.pc;
            if (dut.f_load & !dut.fe.inject) begin
                word = 0;
                for (i = 0; i < 4; i = i + 1)
                    if (fpc[4:0] + i < 32) word[8*i +: 8] = code[fpc[15:5]][8*(fpc[4:0] + i) +: 8];
                if (!there[fpc[15:5]] | (code_of[fpc[15:5]] !== fpc[31:16]) | (dut.f_next_instr !== word))
                    begin $display("cpu: WRONG, %h at %h, not %h", dut.f_next_instr, fpc, word); wrong = wrong + 1; end
                if (dut.fe.snoop & (dut.fe.snoop_line === fpc[31:5]))
                    begin $display("cpu: WRONG, taken from a line that a store changes, %h", fpc); wrong = wrong + 1; end
                n_late = n_late + (dut.fe.ret & dut.f_valid & dut.f_store);
            end
            if (line_sel & (line_addr[31:30] != 0)) begin $display("cpu: WRONG, a line at %h", {line_addr, 5'd0}); wrong = wrong + 1; end
            if (reading & (!line_sel | (line_addr !== want))) begin $display("cpu: WRONG, the line port does not hold"); wrong = wrong + 1; end
            // ---- the line that is there now; a store changes one
            if (line_sel & line_ready) begin
                if (fresh_line) begin code[want[15:5]] = line_data; code_of[want[15:5]] = want[31:16]; there[want[15:5]] = 1; end
                reading = 0; n_line = n_line + 1;
                n_bad = n_bad + (dut.fe.line_bad | dut.fe.snoop_read);
            end
            if (dut.fe.snoop) begin
                pl = dut.fe.snoop_line;
                if (there[pl[15:5]] & (code_of[pl[15:5]] === pl[31:16]) & (played | !mem_stall)) begin
                    make_line(pl == fpc[31:5] ? fpc[4:0] : 5'd0);
                    code[pl[15:5]] = made; n_drop = n_drop + 1;
                end
            end
            // ---- the stack caches: a line that is thrown away though it was written
            if (dut.mem.sc.acc & dut.mem.sc.full & dut.mem.sc.dead & !fault &
                    ((dut.mem.sc.fresh & x_store) | dut.mem.sc.miss)) begin
                $fdisplay(ft, "DROP %h %h %h", dut.mem.own, {dut.mem.sc.tag, x_addr[6:5], 5'd0}, x_addr); n_drop1 = n_drop1 + 1;
            end
            if (x_valid & !mem_stall & !fault & (|x_scf) & (dut.mem.sp_v | (|(dut.mem.sc.valid & dut.mem.sc.dirty &
                    {12'd0, {4{x_scf[4]}}, {4{x_scf[3]}}, {4{x_scf[2]}}, {4{x_scf[1]}}, {4{x_scf[0]}}}))))
                begin $display("cpu: WRONG, SCF ends too early"); wrong = wrong + 1; end
            if (dut.mem.sb_v & dut.mem.sp_v & !b_sel) begin $display("cpu: WRONG, two buffers wait at once"); wrong = wrong + 1; end
            n_out = n_out + dut.mem.take_spill;  n_job = n_job + dut.mem.sc.out_job;
            n_fill = n_fill + (dut.mem.b_done & dut.mem.filling);
            if (x_valid & !mem_stall & !fault & (x_load | x_store) & !x_addr[30]) begin
                n_hit = n_hit + dut.mem.hit; n_fresh = n_fresh + (dut.mem.fresh & !dut.mem.hit & x_store);
                n_sbh = n_sbh + (!dut.mem.hit & x_load & !dut.mem.got);
            end
            // ---- the data port and the devices
            if (b_on & (!b_sel | (b_held !== {b_we, b_line, b_addr, b_be, b_we ? b_wdata : 256'd0})))
                begin $display("cpu: WRONG, the data port does not hold"); wrong = wrong + 1; end
            if (b_sel & b_ready) begin
                b_on = 0;
                if (b_we) begin
                    mem_read(b_addr[31:5]);
                    for (bk = 0; bk < 32; bk = bk + 1)
                        if (b_line | ((bk / 8 == b_addr[4:3]) & b_be[bk % 8])) ml[8*bk +: 8] = b_wdata[8*bk +: 8];
                    if (!taken[pi]) begin taken[pi] = 1; place[pi] = b_addr[31:5]; n_taken = n_taken + 1; end
                    store[pi] = ml;
                end
            end
            if (io_on & (!io_sel | (io_held !== {io_we, io_size, io_addr, io_wdata})))
                begin $display("cpu: WRONG, the device's port does not hold"); wrong = wrong + 1; end
            if (io_sel & io_ready) begin
                io_on = 0; io_count = io_count + 1; n_io = n_io + 1; n_full = n_full + (io_full & io_we);
                if (dut.mem.sb_v | dut.mem.sp_v) begin $display("cpu: WRONG, a device before an older store"); wrong = wrong + 1; end
            end
            // ---- the trace
            if (x_valid & (!mem_stall | fault)) begin
                $fdisplay(ft, "%h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h",
                    m_pc, m_instr, m_step, m_inj, fault, dut.fault_n, dut.x_wen, dut.x_rd, xdata, dut.x2_wen, dut.x2_sel,
                    dut.x2_data, x_store, x_addr, x_size, x_wdata & smask, x_scf, snap, dut.eaddr, x_load);
                lines = lines + 1;
                // the devices: asked exactly once for each access
                if (io_count != ((x_load | x_store) & x_addr[30] & (!fault | (dut.fault_n == 7) | (dut.fault_n == 14))))
                    begin $display("cpu: WRONG, a device is asked %0d times", io_count); wrong = wrong + 1; end
                io_count = 0;
                excs = (m_inj & (m_instr[7:0] == 8'h4A)) ? excs + 1 : 0;
                n_five = n_five + (m_inj & (m_instr[15:0] == 16'h054A));
            end
            // a result of the FPU; an instruction that ends in execute with an exception
            if (dut.fp_en) begin $fdisplay(ft, "FP %h %h", dut.fp_sel, dut.fp_data); n_fp = n_fp + 1; end
            if (dut.ex.go & dut.ex.raise) begin
                $fdisplay(ft, "%h %h %h %h 1 %h 0 0 0 0 0 0 0 0 0 0 0 0 %h 0", e_pc, e_instr, e_step, e_inj, dut.ex.redirect_n, dut.eaddr);
                lines = lines + 1; n_raise = n_raise + 1; quiet = 0;
            end
            if (!mem_stall) begin m_pc = e_pc; m_instr = e_instr; m_step = e_step; m_inj = e_inj; end
            if (dut.advance) begin e_pc = dut.f_pc; e_instr = dut.f_instr; e_step = dut.dec.step; e_inj = dut.f_inject; end
            if (dut.ex.act & dut.ex.c_hw & !(irq_live & irq & (irq_num == dut.ex.a[8:3])))
                begin $display("cpu: WRONG, an interrupt that nobody asks for"); wrong = wrong + 1; end
            if (dut.ex.go & dut.ex.jumping & dut.ex.c_jump & dut.ex.c_pred & !dut.ex.c_wait)
                begin $display("cpu: WRONG, a RET that fetch has taken jumps again"); wrong = wrong + 1; end
            n_ref  = n_ref + (dut.ex.go & dut.ex.refuse);
            n_loop = n_loop + (dut.ex.go & dut.ex.c_loop & dut.ex.c_pred);
            n_ret  = n_ret + (dut.ex.go & dut.ex.c_jump & dut.ex.c_pred & !dut.ex.c_wait);
            waited = (dut.ex.valid & dut.ex.c_wait & !dut.advance) ? waited + 1 : 0;
            quiet  = (x_valid & (!mem_stall | fault)) ? 0 : quiet + 1;
            if (quiet > 300) begin
                $display("cpu: HANGS at %h, instruction %h, pc %h", e_pc, e_instr, fpc);
                $display("  x: load %b store %b stack %b op %0d addr %h; hit %b need %b; stage 4 stall %b, execute waits %b, b_sel %b, sb %b sp %b, io %b, scf_busy %b", x_load, x_store, dut.x_stack, dut.x_spop, x_addr, dut.mem.hit, dut.mem.need, mem_stall, dut.ex.waits, b_sel, dut.mem.sb_v, dut.mem.sp_v, io_sel, dut.mem.scf_busy); $fclose(ft); $finish;
            end
            if (over | (wrong > 5)) begin
                $display("cpu: %0d results of the FPU and the divider, %0d exceptions", n_fp, n_raise);
                $display("cpu: stack caches: %0d hits, %0d lines taken without reading, %0d read, %0d written (%0d of them old ones or SCF), %0d thrown away; %0d loads from the store buffer, %0d on the short way; devices %0d, %0d had no room",
                    n_hit, n_fresh, n_fill, n_out, n_job, n_drop1, n_sbh, n_quick, n_io, n_full);
                $display("cpu: %0d lines of trace, %0d ticks, %0d resets; %0d interrupts refused, %0d UNEXT and %0d RET taken by fetch (%0d right behind a store), %0d EXC 5; %0d lines read, %0d of them for nothing, %0d changed",
                    lines, ticks, resets, n_ref, n_loop, n_ret, n_late, n_five, n_line, n_bad, n_drop);
                $fclose(ft); $finish;
            end
        end
        #1;
        // ================================================================ after the edge
        if (q_act) take_snap;
        if (forced) begin release dut.fe.snoop; release dut.fe.snoop_line; forced = 0; end
        played = 0;
        if (waited > 20) force dut.ex.irq = 1'b1; else release dut.ex.irq;
        // ---- a reset: now and then, and when the vector table is where nothing is
        if (reset) begin
            in_reset = in_reset - 1;
            if (in_reset == 0) begin
                take_snap;
                $fwrite(ft, "RESET %h %h", snap, dut.eaddr);
                for (i = 0; i < 32; i = i + 1) $fwrite(ft, " %h", dut.dec.regs.in_fp[i] ? dut.dec.regs.fps_a[i] : dut.dec.regs.regs_a[i]);
                $fdisplay(ft, " %h %h %h %h", dut.t, dut.s, dut.r, dut.l);
                reset = 0;
            end
        end else if (excs > 12 || rnd(20000) == 0) begin
            reset = 1; in_reset = 3; excs = 0; resets = resets + 1; reading = 0; line_ready = 0; quiet = 0; waited = 0;
            b_on = 0; b_ready = 0; io_on = 0; io_ready = 0; io_count = 0; forget;
            for (i = 0; i < 2048; i = i + 1) there[i] = 0;
        end
        if (rnd(16) == 0) begin irq = rnd(4) != 0; irq_num = rnd(64); end
        irq_live = rnd(16) != 0;
        if (!reset) begin
            // ---- the data port, the devices
            b_ready = 0; b_rdata = {8{$random(seed)}};
            if (b_sel) begin
                if (!b_on) begin
                    b_on = 1; b_held = {b_we, b_line, b_addr, b_be, b_we ? b_wdata : 256'd0};
                    b_wait = rnd(3) ? rnd(2) : rnd(12);
                end
                if (b_wait == 0) begin b_ready = 1; if (!b_we) begin mem_read(b_addr[31:5]); b_rdata = ml; end end
                b_wait = b_wait - 1;
            end
            io_ready = 0; io_full = rnd(2); io_rdata = {$random(seed), $random(seed)};
            if (io_sel) begin
                if (!io_on) begin io_on = 1; io_held = {io_we, io_size, io_addr, io_wdata}; io_wait = rnd(5); end
                io_ready = (io_wait == 0); io_wait = io_wait - 1;
            end
            // ---- the D-cache's short way: its hints must have come a tick earlier
            q_hit = (rnd(2) == 0); mem_read(q_addr[31:5]); q_cell = q_hit ? ml[{q_addr[4:3], 6'd0} +: 64] : {$random(seed), $random(seed)};
            if (x_valid & x_load & !dut.x_stack & !dut.mem.later & (q_was !== q_addr[13:5]))
                begin $display("cpu: WRONG, q_index %h for %h", q_was, {q_addr, 3'd0}); wrong = wrong + 1; end
            if (line_sel & (next_was !== line_addr)) begin $display("cpu: WRONG, next_line %h for %h", next_was, line_addr); wrong = wrong + 1; end
            // ---- the line port: some reads take what is there at their begin, some at their end
            line_ready = 0; line_data = {8{$random(seed)}};
            if (line_sel) begin
                if (!reading) begin
                    reading = 1; want = line_addr; wait_n = rnd(3) ? rnd(3) : rnd(12);
                    fresh_line = !there[want[15:5]] | (code_of[want[15:5]] !== want[31:16]);
                    sampled = !fresh_line & (rnd(2) == 0);
                    if (sampled) sample = code[want[15:5]];
                end
                if (wait_n == 0) begin
                    line_ready = 1;
                    if (fresh_line) begin make_line(want == dut.fe.pc[31:5] ? dut.fe.pc[4:0] : 5'd0); line_data = made; end
                    else line_data = sampled ? sample : code[want[15:5]];
                end
                wait_n = wait_n - 1;
            end
            // ---- a store of somebody into a line near the PC
            if (rnd(48) == 0 && !(x_valid & x_store)) begin
                sn = rnd(4);
                pl = (sn == 0) ? line_addr : dut.fe.pc[31:5] + (sn == 1);
                force dut.fe.snoop = 1'b1; force dut.fe.snoop_line = pl;
                forced = 1; played = 1;
            end
        end
    end
endmodule
