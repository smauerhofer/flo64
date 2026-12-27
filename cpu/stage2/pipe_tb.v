// pipe_tb.v: decode, execute and the checks of stage 4 on random machine code (make test).
//   Fetch and the memory are models here. Fetch hands out the instructions of code.txt, one
//   after the other, whatever the address; it takes redirects, puts EXC and INTR in, and
//   now and then jumps ahead for an UNEXT or a RET, as the real one will.
//   What each instruction (each step) has done is written to trace.txt when it leaves stage 4;
//   check_trace.py then goes through the same instructions one by one.
//   vvp pipe_tb.vvp +code=<file> +trace=<file> +seed=<n>

`timescale 1ns/1ps
`include "control.vh"

module pipe_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset = 1;
    reg [8*200-1:0] codefile, tracefile;
    integer seed, fc, ft, got, i, lines = 0;
    function integer rnd(input integer n); rnd = $unsigned($random(seed)) % n; endfunction

    // ================================================================ the parts
    reg         f_valid = 0, f_inject = 0, f_pred = 0;
    reg  [31:0] f_pc = 0, f_instr = 0;
    wire [31:5] f_after = f_pc[31:5] + 27'd1;
    reg         c_valid = 0, c_inject = 0, c_pred = 0;         // the next one, ready
    reg  [31:0] c_pc = 0, c_instr = 0, c_next = 0, pc = 0;
    wire        stall, redirect, redirect_exc, advance;
    wire [31:0] redirect_pc;
    wire [7:0]  redirect_n;
    wire        f_load = c_valid & (!f_valid | !stall);

    reg         w_en = 0, w2_en = 0;
    reg  [5:0]  w_sel = 0;
    reg  [1:0]  w2_sel = 0;
    reg  [63:0] w_data = 0, w2_data = 0;

    wire        ex_jump, fault, ex_redirect_exc, d_valid, d_a_use, d_b_use, d_sr_bank;
    wire [31:0] ex_redirect_pc, d_pc;
    wire [7:0]  ex_redirect_n;
    wire [5:0]  d_a_sel, d_b_sel;
    wire [63:0] d_a_data, d_b_data, d_imm, r;
    wire [4:0]  d_sr;
    wire [`CONTROL_BITS-1:0] d_control;
    wire [12:0] st;
    wire [38:0] n_p, f_p;
    predecode pre0 (.instr(c_instr), .p(n_p));
    predecode pre1 (.instr(f_instr), .p(f_p));
    wire        fp_en;
    wire [5:0]  fp_sel;
    wire [63:0] fp_data;
    decode dec (
        .fp_en(fp_en), .fp_sel(fp_sel), .fp_data(fp_data),
        .clk(clk), .reset(reset), .f_valid(f_valid), .f_pc(f_pc), .f_after(f_after), .f_instr(f_instr), .f_inject(f_inject),
        .f_pred(f_pred), .f_p(f_p), .f_next_p(n_p), .f_load(f_load), .stall(stall), .advance(advance), .bank(st[5]),
        .ex_fault(fault), .ex_jump(ex_jump), .ex_redirect_pc(ex_redirect_pc), .ex_redirect_exc(ex_redirect_exc),
        .ex_redirect_n(ex_redirect_n), .redirect(redirect), .jump(), .last(), .redirect_pc(redirect_pc),
        .redirect_exc(redirect_exc), .redirect_n(redirect_n),
        .w_en(w_en), .w_sel(w_sel), .w_data(w_data), .w2_en(w2_en), .w2_sel(w2_sel), .w2_data(w2_data),
        .d_valid(d_valid), .d_pc(d_pc), .d_a_use(d_a_use), .d_a_sel(d_a_sel), .d_a_data(d_a_data),
        .d_b_use(d_b_use), .d_b_sel(d_b_sel), .d_b_data(d_b_data), .d_sr(d_sr), .d_sr_bank(d_sr_bank),
        .d_imm(d_imm), .d_control(d_control), .t(), .s(), .r(r), .l());

    reg         irq = 0, irq_live = 1;
    reg  [5:0]  irq_num = 0;
    wire        x_valid, x_load, x_store, x_again, x_cons, x_two, x_stack, x_vec, x_full, x_past, x_signed, x_wen, x2_wen;
    wire [7:0]  fault_n;
    wire [3:0]  x_limit;
    wire [1:0]  x_size, x2_sel;
    wire [63:0] x_addr, x_wdata, x_result, x2_data, eaddr;
    wire [31:0] x_addr2;
    wire [5:0]  x_rd;
    wire [4:0]  x_scf;
    integer     busy = 0;
    // a device asks, more urgent than LEVEL. Random code can set LEVEL so high that none is:
    // then a WAIT ends after 20 ticks
    wire        asks = irq & (7'd64 - {1'b0, irq_num} > st[12:6]);
    integer     waited = 0, quiet = 0;
    wire        mem_stall = x_valid & (x_load | x_store) & !fault & (busy != 0);
    execute ex (
        .fp_en(fp_en), .fp_sel(fp_sel), .fp_data(fp_data),
        .clk(clk), .reset(reset), .d_valid(d_valid), .d_pc(d_pc), .d_a_use(d_a_use), .d_a_sel(d_a_sel),
        .d_a_data(d_a_data), .d_b_use(d_b_use), .d_b_sel(d_b_sel), .d_b_data(d_b_data), .d_sr(d_sr),
        .d_sr_bank(d_sr_bank), .d_imm(d_imm), .d_control(d_control), .advance(advance),
        .irq(asks | (waited > 20)), .irq_num(irq_num), .irq_live(irq_live),
        .mem_stall(mem_stall), .mem_hit(1'b1), .stall_hit(mem_stall), .stall_miss(1'b1), .fault(fault), .fault_n(fault_n), .eaddr(eaddr),
        .x_mem(), .x_valid(x_valid), .x_load(x_load), .x_store(x_store), .x_again(x_again), .x_cons(x_cons), .x_two(x_two),
        .x_stack(x_stack), .x_spop(), .x_spsel(), .x_bank(), .x_adj(), .x_vec(x_vec), .x_full(x_full),
        .x_limit(x_limit), .x_past(x_past), .x_size(x_size), .x_signed(x_signed), .x_addr(x_addr), .x_addr2(x_addr2), .x_wdata(x_wdata), .x_scf(x_scf),
        .x_wen(x_wen), .x_rd(x_rd), .x_result(x_result), .x2_wen(x2_wen), .x2_sel(x2_sel), .x2_data(x2_data),
        .w_data(w_data), .w2_data(w2_data), .jump(ex_jump), .redirect_pc(ex_redirect_pc),
        .redirect_exc(ex_redirect_exc), .redirect_n(ex_redirect_n), .st(st),
        .psp0(), .rsp0(), .psp1(), .rsp1(), .lsp());
    check chk (
        .clk(clk), .reset(reset), .boot_lock(1'b1), .x_valid(x_valid), .x_load(x_load), .x_store(x_store), .x_again(x_again),
        .x_cons(x_cons), .x_two(x_two), .x_stack(x_stack), .x_vec(x_vec), .x_full(x_full), .x_limit(x_limit), .x_past(x_past),
        .x_size(x_size), .x_addr(x_addr), .x_addr2(x_addr2), .io_fault(1'b0), .io_blit(1'b0), .fault(fault), .fault_n(fault_n), .eaddr(eaddr));

    // ================================================================ the memory: 4096 cells
    reg  [63:0] mem [0:4095];
    initial for (i = 0; i < 4096; i = i + 1) mem[i] = i * 64'h0101_0101_0101_0101;
    wire [63:0] cell_ = mem[x_addr[14:3]];
    wire [5:0]  sh    = {x_addr[2:0], 3'd0};
    wire [63:0] part  = cell_ >> sh;
    wire [63:0] loaded = (x_size == 2'd0) ? {{56{x_signed & part[7]}}, part[7:0]} :
                         (x_size == 2'd1) ? {{48{x_signed & part[15]}}, part[15:0]} :
                         (x_size == 2'd2) ? {{32{x_signed & part[31]}}, part[31:0]} : part;
    wire [63:0] smask = (x_size == 2'd0) ? 64'hFF : (x_size == 2'd1) ? 64'hFFFF :
                        (x_size == 2'd2) ? 64'hFFFF_FFFF : {64{1'b1}};
    wire [63:0] xdata = x_load ? loaded : x_result;

    // ================================================================ for the trace
    reg  [31:0] e_instr, e_pc, m_instr, m_pc;
    reg  [1:0]  e_step, m_step;
    reg         e_inj, m_inj;
    reg  [13+32*6+64*2+32*12-1:0] snap;                        // execute's registers after it

    // ================================================================ each tick
    reg         q_red, q_exc, q_load, q_stall, q_adv, q_mstall, q_act, q_xv, q_fault, q_w, q_w2;
    reg  [31:0] q_rpc;
    reg  [7:0]  q_n;
    reg  [5:0]  q_rd;
    reg  [1:0]  q_rd2;
    reg  [63:0] q_d, q_d2;
    reg         pend = 0;
    reg  [7:0]  pend_n;
    integer     gap = 0;
    integer     n_ref = 0, n_loop = 0, n_ret = 0, n_mul = 0, n_raise = 0;   // the rare cases
    reg  [31:0] word;
    reg  [5:0]  low;
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("code=%s", codefile)) $finish;
        if (!$value$plusargs("trace=%s", tracefile)) $finish;
        fc = $fopen(codefile, "r"); ft = $fopen(tracefile, "w");
        repeat (3) @(posedge clk);
        #1 reset = 0;
    end

    always @(posedge clk) if (!reset) begin
        // ---- what is there before the edge
        q_red = redirect; q_exc = redirect_exc; q_rpc = redirect_pc; q_n = redirect_n;
        q_load = f_load; q_stall = stall; q_adv = advance; q_mstall = mem_stall; q_act = ex.act;
        q_xv = x_valid; q_fault = fault;
        q_w = x_wen; q_rd = x_rd; q_d = xdata; q_w2 = x2_wen; q_rd2 = x2_sel; q_d2 = x2_data;
        if (x_valid & !mem_stall) begin
            $fdisplay(ft, "%h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h %h",
                m_pc, m_instr, m_step, m_inj, fault, fault_n, x_wen, x_rd, xdata, x2_wen, x2_sel, x2_data,
                x_store, x_addr, x_size, x_wdata & smask, x_scf, snap, eaddr);
            lines = lines + 1;
            if (x_store & !fault) mem[x_addr[14:3]] = (cell_ & ~(smask << sh)) | ((x_wdata & smask) << sh);
        end
        // a result of the FPU; an instruction that ends in execute with an exception
        if (fp_en) $fdisplay(ft, "FP %h %h", fp_sel, fp_data);
        if (ex.go & ex.raise) begin
            $fdisplay(ft, "%h %h %h %h 1 %h 0 0 0 0 0 0 0 0 0 0 0 0 %h", e_pc, e_instr, e_step, e_inj, ex.redirect_n, eaddr);
            lines = lines + 1; n_raise = n_raise + 1; quiet = 0;
        end
        if (!mem_stall) begin m_pc = e_pc; m_instr = e_instr; m_step = e_step; m_inj = e_inj; end
        if (advance) begin e_pc = f_pc; e_instr = f_instr; e_step = dec.step; e_inj = f_inject; end
        // what the trace does not show
        if (ex.act & ex.c_hw & !(irq_live & irq & (irq_num == ex.a[8:3])))
            $display("pipe: WRONG, an interrupt that nobody asks for");
        if (ex.go & ex.jumping & ex.c_jump & ex.c_pred & !ex.c_wait)
            $display("pipe: WRONG, a RET that fetch has taken jumps again");
        waited = (ex.valid & ex.c_wait & !advance) ? waited + 1 : 0;
        n_ref  = n_ref + (ex.go & ex.refuse);
        n_loop = n_loop + (ex.go & ex.c_loop & ex.c_pred);
        n_ret  = n_ret + (ex.go & ex.c_jump & ex.c_pred & !ex.c_wait);
        n_mul  = n_mul + (ex.valid & ex.c_mul & ex.waits);
        quiet  = (x_valid & !mem_stall) ? 0 : quiet + 1;
        if (quiet > 200) begin
            $display("pipe: HANGS at %h, instruction %h; pend %h late %b %b taken %b div %b busy %b trial %b %b %b a %h b %h", e_pc, e_instr, ex.pend, ex.fwd.a.late, ex.fwd.b.late, ex.taken, ex.div_busy, ex.f_busy, ex.trial, ex.t_run, ex.t_have, ex.a, ex.b); $fclose(ft); $finish;
        end
        #1;
        // ---- after it
        if (q_act) snap = {st, ex.psp0, ex.rsp0, ex.psp1, ex.rsp1, ex.fp, ex.lsp, ex.tmpl, ex.tmph,
            ex.lims.lim[0], ex.lims.lim[1], ex.lims.lim[2], ex.lims.lim[3], ex.lims.lim[4], ex.lims.lim[5],
            ex.lims.lim[6], ex.lims.lim[7], ex.lims.lim[8], ex.lims.lim[9], ex.lims.lim[10], ex.lims.lim[11]};
        w_en = q_xv & !q_mstall & !q_fault & q_w;  w2_en = q_xv & !q_mstall & !q_fault & q_w2;
        w_sel = q_rd; w2_sel = q_rd2;
        w_data  = (q_xv & !q_mstall) ? q_d  : {$random(seed), $random(seed)};
        w2_data = (q_xv & !q_mstall) ? q_d2 : {$random(seed), $random(seed)};
        if (!q_mstall) busy = rnd(3) ? 0 : 1 + rnd(4); else busy = busy - 1;

        // ---- fetch
        if (q_red) begin
            f_valid = 0; c_valid = 0; pc = q_rpc; pend = q_exc; pend_n = q_n; gap = rnd(2) ? 0 : rnd(8);
        end else if (q_load) begin
            f_valid = 1; f_pc = c_pc; f_instr = c_instr; f_inject = c_inject; f_pred = c_pred;
            pc = c_next; c_valid = 0;
            if (rnd(12) == 0) gap = rnd(8);
        end else if (!q_stall) f_valid = 0;
        if (rnd(16) == 0) begin irq = rnd(4) != 0; irq_num = rnd(64); end
        irq_live = rnd(16) != 0;
        if (!c_valid) begin
            if (gap > 0) gap = gap - 1;
            else begin
                c_valid = 1; c_pc = pc; c_inject = 0; c_pred = 0; c_next = pc;
                if (pend) begin c_instr = {16'h0, pend_n, 8'h4A}; c_inject = 1; pend = 0; end
                else if ((st[4] & asks & (rnd(3) == 0)) | (rnd(300) == 0)) begin
                    c_instr = {16'h0, 2'b01, irq_num, 8'h49}; c_inject = 1;
                end else begin
                    got = $fscanf(fc, "%h", word);
                    if (got != 1) begin
                        $display("pipe: %0d lines; %0d interrupts refused, %0d UNEXT and %0d RET taken by fetch, %0d MUL waited for a load, %0d exceptions of the FPU and DIV",
                            lines, n_ref, n_loop, n_ret, n_mul, n_raise); $fclose(ft); $finish;
                    end
                    for (i = 0; i < 4; i = i + 1) if (pc[4:0] + i >= 32 || i > word[7:6]) word[8*i +: 8] = 0;
                    c_instr = word;
                    low = pc[4:0] + word[7:6] + 1;
                    c_next = (low[5] | (word[7:0] == 8'h3C)) ? {pc[31:5] + 27'd1, 5'd0} : {pc[31:5], low[4:0]};
                    if (word[7:0] == 8'h48 && word[15:13] == 0 && rnd(2)) begin
                        c_pred = 1; c_next = {pc[31:5], word[12:8]};
                    end
                    if (word[7:0] == 8'h01 && !f_valid && !ex.valid && !x_valid && !w_en && !w2_en && !ex.pend[34]) begin
                        c_pred = 1; c_next = r[31:0];
                    end
                end
            end
        end
    end
endmodule
