// cache_tb.v: the caches on ddr3.v and the model of the DDR3, with random accesses (make test).
//   One side does what stage 4 does (loads on the short way, then on the data port; stores, whole lines), the
//   other what fetch does, at the same time. 40 lines: 5 sets, 8 tags, two of them in the write-through
//   region: so lines are thrown out all the time. "right" holds what each line must be. Checked:
//     every load and every line of code; every q_hit, also for addresses that nobody asks;
//     what is in the DDR3 at the end of a run, with what the D-cache holds dirty.
//   Now and then a reset: what was only in the D-cache is lost then, so "right" is taken from the DDR3.
//   vvp cache_tb.vvp +seed=<n> +count=<ticks>
`timescale 1ns/1ps
module cache_tb;
    reg  clk = 0, reset = 1;
    always #10 clk = !clk;
    integer seed, seed0, count;
    function integer rnd(input integer n); rnd = $unsigned($random(seed)) % n; endfunction

    reg          l_sel = 0, snoop = 0, m_sel = 0, b_we = 0, b_line = 0, flush = 0;
    reg  [29:5]  l_addr = 0, snoop_line = 0, idle_line = 0;
    reg  [29:3]  b_addr = 0, x_addr = 0, next_x = 0;
    reg  [7:0]   b_be = 0;
    reg  [255:0] b_wdata = 0;
    wire [255:0] l_rdata, m_rdata, d_wdata, d_rdata;
    wire         l_ready, m_ready, q_hit, d_sel, d_we, d_take, d_rvalid;
    wire [63:0]  q_cell;
    wire [29:5]  d_addr;
    wire [31:0]  d_bytes;
    reg  [29:5]  next_line = 0;
    cache dut (
        .clk(clk), .reset(reset), .next_line(next_line), .l_sel(l_sel), .l_addr(l_addr), .l_rdata(l_rdata), .l_ready(l_ready),
        .snoop(snoop), .snoop_line(snoop_line), .m_sel(m_sel), .b_we(b_we), .b_line(b_line), .b_addr(b_addr), .b_be(b_be),
        .b_wdata(b_wdata), .m_rdata(m_rdata), .m_ready(m_ready), .q_index(next_x[13:5]), .x_addr(x_addr), .q_hit(q_hit),
        .q_cell(q_cell), .wt_base(18'h3C000), .wt_mask(18'h3C000), .wt_on(1'b1), .flush(flush),
        .d_sel(d_sel), .d_we(d_we), .d_addr(d_addr), .d_wdata(d_wdata), .d_bytes(d_bytes), .d_take(d_take),
        .d_rvalid(d_rvalid), .d_rdata(d_rdata));
    ddr3 mem (.v_sel(1'b0), .v_addr(25'd0), .b_sel(1'b0), .b_we(1'b0), .b_addr(25'd0), .b_wdata(256'd0), .b_bytes(32'd0),
        .clk(clk), .reset(reset), .sel(d_sel), .we(d_we), .addr(d_addr), .wdata(d_wdata), .bytes(d_bytes),
        .take(d_take), .rvalid(d_rvalid), .rdata(d_rdata));

    // ================================================================ the lines, and what they must be
    reg  [15:0]  tags [0:7];
    reg  [8:0]   sets [0:4];
    reg  [255:0] right [0:39];
    integer      i, j, n, wrong = 0, ticks = 0;
    function [29:5] line_of(input integer k); line_of = {tags[k / 5], sets[k % 5]}; endfunction
    task find(input [29:5] a); begin n = -1; for (i = 0; i < 40; i = i + 1) if (line_of(i) === a) n = i; end endtask
    task sync;
        for (j = 0; j < 40; j = j + 1) begin mem.mc.find(line_of(j)); right[j] = mem.mc.line; end
    endtask

    // ================================================================ stage 4
    // op: 0 nothing; 1 a load in execute, 10 in stage 4, 2 on the data port; 3 a store in stage 4, 4 and 5 on its way
    integer      op = 0, k4, near = 0, gap = 0;
    reg  [29:3]  a4;
    integer      n_fast = 0, n_load = 0, n_store = 0, n_code = 0, n_code1 = 0, n_changed = 0, n_resets = 0;
    integer      lwait = 0, waited4 = 0, waitedf = 0;
    reg          stores, l_changed = 0;
    reg          n_fast_hit, done4, donef;         // what was answered at the edge
    reg  [255:0] now;
    integer      in_reset = 4;
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        seed0 = seed;
        if (!$value$plusargs("count=%d", count)) count = 20000;
        for (i = 0; i < 6; i = i + 1) tags[i] = 4 + rnd(16'hF000 - 4 - 8) + i;
        tags[5] = tags[0] ^ (1 << rnd(4)); if (tags[5] < 4) tags[5] = 16'h0100;
        for (i = 0; i < 5; i = i + 1) if (tags[i] === tags[5]) tags[i] = tags[i] + 16'h0010;
        tags[6] = 16'hF000 + rnd(2000); tags[7] = 16'hF800 + rnd(2000);
        sets[0] = 0; sets[1] = 1; sets[2] = 511; sets[3] = 256 + rnd(200); sets[4] = 2 + rnd(200);
        idle_line = line_of(0);
        #1 sync;
    end
    always @(posedge clk) begin
        ticks = ticks + 1;
        if (!reset) begin
            // ---- every short answer
            find(x_addr[29:5]);
            if (q_hit !== 1'b0) begin
                if (n < 0 | q_hit === 1'bx) begin $display("cache: WRONG, a hit for %h", {x_addr, 3'd0}); wrong = wrong + 1; end
                else if (q_cell !== right[n][{x_addr[4:3], 6'd0} +: 64]) begin
                    $display("cache: WRONG, short way %h: %h, not %h", {x_addr, 3'd0}, q_cell, right[n][{x_addr[4:3], 6'd0} +: 64]); wrong = wrong + 1; end
            end
            // ---- the data port
            if (m_ready !== 1'b0 & m_sel) begin
                find(b_addr[29:5]);
                if (b_we) begin
                    for (i = 0; i < 32; i = i + 1)
                        if (b_line | ((i / 8 == b_addr[4:3]) & b_be[i % 8])) right[n][8*i +: 8] = b_wdata[8*i +: 8];
                end else if (m_rdata !== right[n]) begin
                    $display("cache: WRONG, line %h: %h, not %h, tick %0d", {b_addr[29:5], 5'd0}, m_rdata, right[n], ticks); wrong = wrong + 1; end
            end
            if (m_ready !== 1'b0 & !m_sel) begin $display("cache: WRONG, ready for nobody"); wrong = wrong + 1; end
            // ---- the line port
            if (l_sel & snoop & (snoop_line == l_addr)) l_changed = 1;
            if (l_sel & (l_ready !== 1'b0)) begin
                find(l_addr);
                n_code = n_code + 1; n_code1 = n_code1 + (waitedf == 0); n_changed = n_changed + l_changed;
                if (!l_changed & (l_rdata !== right[n])) begin
                    $display("cache: WRONG, code %h: %h, not %h, tick %0d", {l_addr, 5'd0}, l_rdata, right[n], ticks); wrong = wrong + 1; end
            end
            if (wrong > 5) begin $display("cache: %0d wrong", wrong); $finish; end
        end
        n_fast_hit = q_hit; done4 = m_ready & m_sel; donef = l_ready & l_sel;
        #1;
        // ================================================================ after the edge
        snoop = 0; flush = (rnd(60) == 0) & (op == 0);
        x_addr = next_x;
        if (reset) begin
            if (in_reset > 0) in_reset = in_reset - 1;
            else if (mem.ready & (mem.c_order == mem.c_answer[2]) & (mem.c_answer[2] == mem.c_answer[0])) begin reset = 0; sync; end
        end else begin
            case (op)
                0: if (gap > 0) gap = gap - 1; else begin
                    if (rnd(4) == 0) near = rnd(40);
                    else if (rnd(4) == 0) near = near ^ 1;
                    if (near > 39) near = 39;
                    k4 = near; a4 = {line_of(k4), 2'd0} + rnd(4);
                    gap = rnd(4) ? 0 : rnd(40);
                    if (rnd(2)) begin next_x = a4; op = 1; n_load = n_load + 1; end
                    else begin op = 3; next_x = a4; n_store = n_store + 1; end
                end
                1: op = 10;                        // it is in stage 4 now, next_x -> x_addr
                10: if (n_fast_hit) begin op = 0; n_fast = n_fast + 1; end
                    else begin op = 2; m_sel = 1; b_we = 0; b_line = 0; b_addr = a4; b_be = 8'hFF; end
                2: if (done4) begin m_sel = 0; op = 0; end
                3: begin snoop = 1; snoop_line = a4[29:5]; op = 4; end
                4: begin op = 5; end
                5: begin
                    m_sel = 1; b_we = 1; b_line = (rnd(4) == 0); b_addr = b_line ? {a4[29:5], 2'd0} : a4;
                    b_be = rnd(3) ? 8'h01 << rnd(8) : rnd(2) ? 8'hFF : 8'h0F;
                    b_wdata = {$random(seed), $random(seed), $random(seed), $random(seed), $random(seed), $random(seed), $random(seed), $random(seed)};
                    if (!b_line) b_wdata = {4{b_wdata[63:0]}};
                    op = 2;
                end
            endcase
            if (op == 0 & rnd(2)) next_x = {line_of(rnd(40)), 2'd0} + rnd(4);
            // ---- fetch: a line is begun only while no store is on its way
            stores = snoop | ((op == 4) | (op == 5)) | (m_sel & b_we);
            if (l_sel & donef) begin l_sel = 0; lwait = rnd(3) ? 0 : rnd(30); if (rnd(3) == 0) idle_line = line_of(rnd(3) ? near : rnd(40)); end
            else if (l_sel) waitedf = waitedf + 1;
            else if (lwait > 0) lwait = lwait - 1;
            else if (!stores) begin l_sel = 1; l_changed = 0; waitedf = 0; l_addr = idle_line; end
            next_line = l_sel ? l_addr : idle_line;
            // ---- nobody waits for ever
            waited4 = m_sel ? waited4 + 1 : 0;
            if (waited4 > 1000 | waitedf > 1500) begin $display("cache: HANGS, %b %h, %b %h, state %0d, 1 or more wrong", m_sel, {b_addr, 3'd0}, l_sel, {l_addr, 5'd0}, dut.dc.state); $finish; end
            if (rnd(8000) == 0) begin
                reset = 1; in_reset = 4; m_sel = 0; l_sel = 0; op = 0; snoop = 0; n_resets = n_resets + 1; lwait = 0; gap = 0; waitedf = 0;
            end
        end
        if (ticks >= count & op == 0 & !reset & !l_sel) begin
            // ---- the end: what the D-cache does not hold must be in the DDR3
            repeat (200) @(posedge clk);
            for (j = 0; j < 40; j = j + 1) begin
                mem.mc.find(line_of(j)); now = mem.mc.line;
                if (dut.dc.tag0.ram[sets[j % 5]][17] & (dut.dc.tag0.ram[sets[j % 5]][15:0] == tags[j / 5]))
                    now = {dut.dc.cells[3].way0.ram[sets[j%5]], dut.dc.cells[2].way0.ram[sets[j%5]], dut.dc.cells[1].way0.ram[sets[j%5]], dut.dc.cells[0].way0.ram[sets[j%5]]};
                if (dut.dc.tag1.ram[sets[j % 5]][17] & (dut.dc.tag1.ram[sets[j % 5]][15:0] == tags[j / 5]))
                    now = {dut.dc.cells[3].way1.ram[sets[j%5]], dut.dc.cells[2].way1.ram[sets[j%5]], dut.dc.cells[1].way1.ram[sets[j%5]], dut.dc.cells[0].way1.ram[sets[j%5]]};
                if (now !== right[j]) begin $display("cache: WRONG at the end, %h", {line_of(j), 5'd0}); wrong = wrong + 1; end
            end
            wrong = wrong + mem.mc.wrong;
            $display("cache: seed %0d, %0d ticks, %0d resets; %0d loads (%0d on the short way), %0d stores; %0d lines of code (%0d in 1 tick, %0d changed meanwhile); DDR3 %0d read, %0d written; %0d wrong",
                seed0, ticks, n_resets, n_load, n_fast, n_store, n_code, n_code1, n_changed, mem.mc.reads, mem.mc.writes, wrong);
            $finish;
        end
    end
endmodule
