// perf_tb.v: the performance counters against a model with plain counters, written from perf.md. At random: what happens in the
// processor and the caches, for some ticks quiet or busy with one thing; stores into CTRL, loads of all counters and of other places,
// resets. Now and then a counter jumps ahead, so that its upper bits move, too.   make -C stage1 test-perf
`timescale 1ns/1ps
module perf_tb;
    reg         clk = 0, reset = 1, sel = 0, we = 0;
    always #10 clk = !clk;
    reg  [1:0]  size = 3;
    reg  [11:0] addr = 0;
    reg  [2:0]  wdata = 0;
    wire [63:0] rdata;
    wire        ready;
    reg  [17:0] ev = 0;                 // the wires of this tick; cpu.v has a flip-flop behind each
    reg  [17:0] e_perf = 0;
    reg  [5:0]  m_event = 0;
    always @(posedge clk) e_perf <= ev;
    perf dut (.clk(clk), .reset(reset), .e_perf(e_perf), .m_event(m_event), .io_sel(sel), .io_we(we), .io_size(size), .io_addr(addr),
        .io_wdata(wdata), .io_rdata(rdata), .io_ready(ready));
    wire        off_ready;
    wire [63:0] off_rdata;
    perf #(.ON(0)) off (.clk(clk), .reset(reset), .e_perf(e_perf), .m_event(m_event), .io_sel(sel), .io_we(we), .io_size(size), .io_addr(addr),
        .io_wdata(wdata), .io_rdata(off_rdata), .io_ready(off_ready));
    // ---- the model
    reg  [63:0] n [0:20], n1 [0:20], n2 [0:20], n3 [0:20], want, sum;     // now, and after the ticks before
    reg         run = 1, main = 0, lvl, io, stall, valid, holds, ld, sleeps, fault, jump, lack, mem, load, stack, hit, counts, hw, own, on, on4, end4, answered;
    reg  [2:0]  gap = 0;
    reg  [5:0]  before = 0;
    integer     seed = 1, number, wrong = 0, loads = 0, stores = 0, resets = 0, i, t, k, mood = 0;
    reg  [31:0] r, r2, r3;
    task count(input integer c, input yes); if (yes) n[c] = n[c] + 1; endtask
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        number = seed;
        for (i = 0; i < 21; i = i + 1) begin n[i] = 0; n1[i] = 0; n2[i] = 0; n3[i] = 0; end
        for (t = 0; t < 100000; t = t + 1) begin
            answered = sel & ready;
            @(posedge clk); #1;
            // ---- the answer that is there now
            if (sel & ready & !reset) begin
                want = 0;
                if (!we & size == 2 & addr == 0) want = {main, 1'b0, run};
                if (!we & size == 3 & addr[2:0] == 0 & addr >= 8 & addr <= 12'hA8) want = n3[addr / 8 - 1];
                if (!we) loads = loads + 1;
                if (!we & (rdata !== want | off_rdata !== 0)) begin wrong = wrong + 1; if (wrong < 10) $display("tick %0d, %h: %h, must be %h   WRONG", t, addr, rdata, want); end
            end
            if (ready !== off_ready) wrong = wrong + 1;
            // ---- the next tick's
            r = $random(seed); r2 = $random(seed); r3 = $random(seed);
            if (r3[5:0] == 0) mood = r3[8:6];
            for (i = 0; i < 6; i = i + 1) if (r3[10 + 2 * i +: 2] == 0) m_event[i] = !m_event[i];
            ev = r2[17:0];
            if (mood == 1) ev[14:13] = 2'b11;                                               // stage 4 holds
            if (mood == 2) begin ev[16:15] = 0; ev[12:8] = 0; ev[6] = 1; m_event[0] = 1; ev[14:13] = 0; end    // nothing to do, fetch waits
            if (mood == 3) begin ev[14:13] = 0; ev[8] = 0; ev[5] = 1; ev[1] = 1; end         // much to do
            if (mood == 4) ev[17] = (r2[31:28] != 0);
            {lvl, io, hit} = ev[17:15]; stall = hit ? ev[14] : ev[13]; {valid, holds, ld, sleeps, fault, jump, lack, mem, load, stack, counts, hw, own} = ev[12:0];
            if (answered) begin sel = 0; we = 0; end
            else if (!sel & r[2:0] == 0) begin
                sel = 1; we = (r[5:3] == 0); wdata = r[8:6]; if (r[20]) wdata[0] = 1;
                size = r[9] ? 3 : r[11:10]; addr = r[12] ? 8 * r[17:13] : we ? 0 : r[29:18];
                if (we & r[21]) begin size = 2; addr = 0; end
                if (!we & r[22] & r[23]) begin size = 2; addr = 0; end
            end
            reset = (t < 3) | (r[31:19] == 5);
            // does the store take place in this tick?
            for (i = 0; i < 21; i = i + 1) begin n3[i] = n2[i]; n2[i] = n1[i]; n1[i] = n[i]; end
            if (reset) begin run = 1; main = 0; resets = resets + 1; end
            else if (sel & ready & we & size == 2 & addr == 0) begin run = wdata[0]; main = wdata[2]; stores = stores + 1; end
            if (reset | (sel & ready & we & size == 2 & addr == 0 & wdata[1])) for (i = 0; i < 21; i = i + 1) begin n[i] = 0; n1[i] = 0; n2[i] = 0; n3[i] = 0; end
            // ---- this tick
            on = run & (lvl | !main); on4 = run & (own | !main); end4 = !stall & !fault;
            if (on) begin
                count(0, 1);
                if (fault) count(2, 1); else if (stall) count(5, 1); else if (!valid) count(2, 1);
                else if (!holds) count(1, 1); else if (ld) count(3, 1); else if (sleeps) count(6, 1); else count(4, 1);
                count(7, (fault | (!stall & !valid)) & gap[1]);
                count(8, stall & !fault & m_event[1]);
                count(9, stall & !fault & io & !m_event[1]);
                count(11, fault | (jump & !stall & !holds));
                count(15, m_event[0] & !before[0]); count(16, m_event[2] & !before[2]); count(17, m_event[3] & !before[3]);
                count(18, m_event[4] & !before[4]); count(19, m_event[5] & !before[5]);
            end
            if (on4 & end4) begin
                count(10, counts);
                if (mem) begin if (hit | stack) count(12, 1); else if (load) count(13, 1); else count(14, 1); end
            end
            count(20, run & end4 & hw);
            gap = {gap[1:0], lack & m_event[0]}; before = m_event;
            // ---- a counter jumps ahead: in the LUT RAM, when nothing is on its way there
            if (r3[31:22] == 7 & t > 10 & !reset) begin
                k = r[4:0] % 21; want = {16'd0, r2[15:0], 32'hFFFF_FFC0};
                if (!dut.c.none[k] & n[k][47:0] < want) begin
                    sum = want - dut.c.total[k]; dut.c.total[k] = want;
                    n[k] = n[k] + sum; n1[k] = n1[k] + sum; n2[k] = n2[k] + sum; n3[k] = n3[k] + sum;
                    for (i = 0; i < 21; i = i + 1) n[i] = n[i] & 64'hFFFF_FFFF_FFFF;
                end
            end
        end
        $display("performance counters, seed %0d: %0d loads, %0d stores into CTRL, %0d resets; %0d wrong", number, loads, stores, resets, wrong);
        $finish;
    end
endmodule
