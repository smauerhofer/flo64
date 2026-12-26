// fpu_tb.v: fpu.v and divide.v alone, against fp_model.py (make test).
//   The operations of a file go in as execute sends them: one behind the other or with gaps, some killed in
//   their first tick, some as a trial first. Every result, its flags and its register are compared, FST
//   whenever the FPU is empty, and pend in every tick.
//   vvp fpu_tb.vvp +tests=<file> +seed=<n>

`timescale 1ns/1ps
module fpu_tb;
    reg clk = 0;
    always #5 clk = ~clk;
    reg reset = 1;
    reg [8*200-1:0] file;
    integer seed, f, got, i;
    function integer rnd(input integer n); rnd = $unsigned($random(seed)) % n; endfunction

    reg  [63:0] a = 0, b = 0;
    reg  [5:0]  op = 0, rd = 0;
    reg         load_c = 0, go = 0, try_ = 0, kill = 0, fast_go = 0, fst_we = 0;
    reg  [12:0] fst_d = 0;
    wire        div_busy, busy, t_done, w_en;
    wire [35:0] pend;
    wire [4:0]  t_flags;
    wire [5:0]  w_sel;
    wire [63:0] w_data, fast;
    wire [3:0]  fast_flags;
    wire [12:0] fst;
    fpu dut (.clk(clk), .reset(reset), .a(a), .b(b), .op(op), .load_c(load_c), .go(go), .try_(try_), .rd(rd), .kill(kill),
        .fast_go(fast_go), .div_busy(div_busy), .busy(busy), .pend(pend), .t_done(t_done), .t_flags(t_flags), .w_en(w_en),
        .w_sel(w_sel), .w_data(w_data), .fast(fast), .fast_flags(fast_flags), .fst_we(fst_we), .fst_d(fst_d), .fst(fst));

    // ================================================================ what is expected
    reg  [63:0] want [0:35];
    reg  [4:0]  want_fl [0:35];
    reg  [35:0] open = 0;
    reg  [35:0] whole = 0;
    reg  [4:0]  flags_q;
    reg  [12:0] model = 0;
    integer     n = 0, wrong = 0, n_trial = 0, n_kill = 0, n_fast = 0, results = 0, most = 0, ticks = 0, inside = 0;
    function [5:0] at(input [5:0] sel); at = sel[5] ? 6'd32 + sel[1:0] : sel; endfunction
    always @(posedge clk) flags_q <= dut.flags;
    always @(negedge clk) if (!reset) begin
        ticks = ticks + 1;
        if (w_en) begin
            i = at(w_sel); results = results + 1; inside = inside - 1;
            if (!open[i] | (w_data !== want[i]) | (!whole[i] & (flags_q !== want_fl[i]))) begin
                $display("fpu: WRONG, register %h: %h %h, not %h %h (open %b)", w_sel, w_data, flags_q, want[i], want_fl[i], open[i]);
                wrong = wrong + 1;
            end
        end
        if (pend !== open) begin $display("fpu: WRONG, pend %h, not %h", pend, open); wrong = wrong + 1; end
        if (w_en) open[at(w_sel)] = 0;
        if (!busy & (fst !== model)) begin $display("fpu: WRONG, FST %h, not %h", fst, model); wrong = wrong + 1; model = fst; end
        if (inside > most) most = inside;
        if (wrong > 9) $finish;
    end

    // ================================================================ the operations
    reg  [7:0]  t_op, t_fl;
    reg  [63:0] ta, tb, tc, tv, t2;
    reg  [4:0]  mask;
    reg         slow, div;
    integer     dead, k;
    task tick; begin @(posedge clk); #1; load_c = 0; go = 0; try_ = 0; kill = 0; fast_go = 0; fst_we = 0;
        a = {$random(seed), $random(seed)}; b = {$random(seed), $random(seed)}; op = rnd(64); rd = rnd(36); end endtask
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        if (!$value$plusargs("tests=%s", file)) $finish;
        f = $fopen(file, "r");
        repeat (3) tick;
        reset = 0;
        got = $fscanf(f, "%h %h %h %h %h %h %h", t_op, ta, tb, tc, tv, t_fl, t2);
        while (got == 7) begin
            div  = t_op[5] | (t_op == 0) | (t_op == 19);
            slow = 0;
            if (rnd(40) == 0) begin                       // FST is written when the FPU is empty
                while (busy) tick;
                fst_we = 1; fst_d = rnd(3) ? 13'd0 : {$random(seed)}; dead = fst_d & 13'h1F1F; @(posedge clk); model = dead; #1 fst_we = 0;
            end
            if (rnd(3) == 0) repeat (rnd(5)) tick;
            if (t_op[5:3] == 3) begin a = tc; load_c = 1; tick; end
            if ((t_op == 1) | (t_op == 2) | ((t_op >= 20) & (t_op < 23))) begin
                a = ta; b = tb; op = t_op; tick;
                a = ta; b = tb; op = t_op; fast_go = 1; n_fast = n_fast + 1; #1;
                if ((t_op == 20) ? (fast_flags !== tv[3:0]) : (fast !== tv)) begin
                    $display("fpu: WRONG, op %0d %h %h: %h %b, not %h", t_op, ta, tb, fast, fast_flags, tv); wrong = wrong + 1; end
                tick;
                if (rnd(4) == 0) kill = 1; else model[4] = model[4] | t_fl[4];
                tick;
            end else begin
                rd = rnd(4) ? rnd(32) : 32 + rnd(4);
                while (open[at(rd)] | (t_op[5] & t_op[3] & (open[33] | (rd == 33))) | (div & div_busy)) begin k = rd; tick; rd = rnd(36); end
                if (!t_op[5] & (rnd(4) == 0)) begin       // a trial first
                    k = rd; a = ta; b = tb; op = t_op; try_ = 1; tick; n_trial = n_trial + 1;
                    dead = 0;
                    while (!t_done & (dead < 100)) begin tick; dead = dead + 1; end
                    mask = (!t_op[5] & (fst[10:8] == 0)) ? 5'h18 : 5'h1F;
                    if ((dead == 100) | (!t_op[5] & ((t_flags & mask) !== (t_fl[4:0] & mask)))) begin
                        $display("fpu: WRONG, a trial of %0d %h %h %h: %h, not %h", t_op, ta, tb, tc, t_flags, t_fl); wrong = wrong + 1; end
                    while (div & div_busy) tick;
                    // the registers are free still: nothing else began
                    rd = k;
                    if (open[at(rd)]) begin $display("fpu: a mistake of the test"); wrong = wrong + 1; end
                end
                a = ta; b = tb; op = t_op; go = 1; k = at(rd);
                @(posedge clk); #1;
                open[k] = 1; want[k] = tv; want_fl[k] = t_fl[4:0]; whole[k] = t_op[5]; inside = inside + 1;
                if (t_op[5] & t_op[3]) begin open[33] = 1; want[33] = t2; whole[33] = 1; inside = inside + 1; end
                dead = k; go = 0; op = rnd(64); rd = rnd(36); a = {$random(seed), $random(seed)}; b = 0;
                if (rnd(12) == 0) begin
                    kill = 1; n_kill = n_kill + 1; tick;
                    open[dead] = 0; inside = inside - 1;
                    if (t_op[5] & t_op[3]) begin open[33] = 0; inside = inside - 1; end
                end else if (!t_op[5]) model[4:0] = model[4:0] | t_fl[4:0];
            end
            n = n + 1;
            got = $fscanf(f, "%h %h %h %h %h %h %h", t_op, ta, tb, tc, tv, t_fl, t2);
        end
        repeat (100) tick;
        if (open != 0) begin $display("fpu: WRONG, results that never came: %h", open); wrong = wrong + 1; end
        $display("fpu: %0d operations, %0d of them fast ones, %0d trials, %0d killed, up to %0d under way, %0d ticks: %0d wrong",
            n, n_fast, n_trial, n_kill, most, ticks, wrong);
        $finish;
    end
endmodule
