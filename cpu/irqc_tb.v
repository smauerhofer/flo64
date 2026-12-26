// irqc_tb.v: the interrupt controller against a model that knows the flags without any delay. At random: lines
// that come and go, stores and loads of all registers and of other places, LEVEL, resets.
//   make test-irqc in stage1
// Checked: every load; irq and irq_num against the model of two ticks ago (LEVEL: of one); and what the
// processor relies on: when it could take an interrupt (irq, irq_live), and no line went away by itself in the
// last ticks, then interrupt irq_num still asks and is enabled.
`timescale 1ns/1ps
module irqc_tb;
    reg         clk = 0, reset = 1, sel = 0, we = 0, other = 0;
    always #10 clk = !clk;
    reg  [63:0] lines = 0, wdata = 0, r1, r2, r3;
    reg  [6:0]  level = 0;
    reg  [1:0]  size = 3;
    reg  [11:0] addr = 0;
    wire [63:0] rdata;
    wire        ready, irq, live;
    wire [5:0]  num;
    irqc dut (.clk(clk), .reset(reset), .lines(lines), .level(level), .irq(irq), .irq_num(num), .irq_live(live), .io_busy(sel | other),
        .io_sel(sel), .io_we(we), .io_size(size), .io_addr(addr), .io_wdata(wdata), .io_rdata(rdata), .io_ready(ready));
    integer     seed = 1, number = 1, wrong = 0, loads = 0, irqs = 0, held = 0, cleared = 0, resets = 0, i, t, away = 0, k, pause = 0;
    // ---- the model
    reg  [63:0] en = 0, last = 0, f, a0 = 0, a1 = 0, a2 = 0, want;
    reg  [17:0] ed = 0, kp = 0;
    reg  [1:0]  sw = 0;
    reg  [6:0]  l1 = 0;
    reg  [63:0] r_num = 0;
    reg  [17:0] before = 0;
    reg         ok;
    function [6:0] lowest(input [63:0] v);
        begin lowest = 64; for (k = 63; k >= 0; k = k - 1) if (v[k]) lowest = k; end
    endfunction
    function [63:0] flags(input integer dummy);
        begin
            flags = lines; flags[63:62] = sw;
            for (k = 0; k < 18; k = k + 1) if (ed[k]) flags[32 + k] = kp[k];
        end
    endfunction
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        number = seed;
        for (t = 0; t < 200000; t = t + 1) begin
            @(negedge clk);                                  // everything new comes here, and is compared before the next edge
            r1 = {$random(seed), $random(seed)}; r2 = {$random(seed), $random(seed)}; r3 = {$random(seed), $random(seed)};
            reset = (t < 3) | (r1[63:52] == 0);
            if (r1[3:0] == 0) begin i = r2[5:0]; if (lines[i]) away = 0; lines[i] = !lines[i]; end else away = away + 1;
            if (r1[9:4] == 0) level = (r2[8:6] == 0) ? 7'd0 : {1'b0, r2[14:9]} + 7'd1;
            if (reset) begin sel = 0; other = 0; pause = 0; end
            else if (!sel & (pause == 0)) begin
                sel = (r1[11:10] == 0);
                other = !sel & (r1[13:10] == 1);
                we = r2[20]; size = (r2[24:22] == 0) ? r2[26:25] : 2'd3;
                addr = {(r2[30:28] == 0) ? r2[36:31] : 6'd0, r2[39:37], (r2[42:40] == 0) ? r2[45:43] : 3'd0};
                wdata = r2[46] ? r3 & {$random(seed), $random(seed)} & {$random(seed), $random(seed)} : 64'd1 << r3[5:0];
                if (r2[47] & r2[48]) wdata = {r3[1:0], 62'd0};
            end
            if (pause != 0) pause = pause - 1;
            @(posedge clk);                                  // the values before this edge
            f = flags(0);
            a2 = a1; a1 = a0; a0 = f & en;                   // the model's asks now, and 1 and 2 ticks ago
            if (!reset & t > 10) begin
                want = lowest(a2);
                ok = (want < 64) & (64 - want > l1);
                if (resets == 0 | held > 3) begin
                    if (irq !== ok | (irq & num !== want[5:0])) begin
                        wrong = wrong + 1; if (wrong < 10) $display("tick %0d: irq %b %0d, not %b %0d   WRONG", t, irq, num, ok, want); end
                end
                held = held + 1;
                if (irq & live) begin
                    irqs = irqs + 1;
                    if (!a0[num] & away > 3) begin wrong = wrong + 1; if (wrong < 10) $display("tick %0d: %0d does not ask any more   WRONG", t, num); end
                end else if (irq & !a0[num]) cleared = cleared + 1;
                if (sel & ready & !we) begin
                    loads = loads + 1; want = 0;
                    if (size == 3 & addr[11:6] == 0 & addr[2:0] == 0)
                        case (addr[5:3]) 0: want = last; 1: want = en; 2: want = {14'd0, ed, 32'd0}; 4: want = {57'd0, lowest(r_num)}; default: ; endcase
                    if (rdata !== want) begin wrong = wrong + 1; if (wrong < 10) $display("tick %0d: load %h: %h, not %h   WRONG", t, addr, rdata, want); end
                end
            end
            r_num = a2; last = f; l1 = level;
            for (k = 0; k < 18; k = k + 1) if (sel & ready & we & size == 3 & addr == 0 & wdata[32 + k]) kp[k] = 0;
            kp = kp | (lines[49:32] & ~before);
            before = lines[49:32];
            if (sel & ready & we & size == 3 & addr[11:6] == 0 & addr[2:0] == 0)
                case (addr[5:3])
                    0: sw = sw & ~wdata[63:62];
                    1: en = wdata;
                    2: ed = wdata[49:32];
                    3: sw = sw | wdata[63:62];
                    5: en = en | wdata;
                    6: en = en & ~wdata;
                    default: ;
                endcase
            if (reset) begin en = 0; ed = 0; kp = 0; sw = 0; a0 = 0; a1 = 0; a2 = 0; r_num = 0; resets = resets + 1; held = 0; end
            if (sel & ready) begin sel <= 0; pause = 1; end
        end
        $display("irqc: seed %0d, %0d loads, %0d ticks with an interrupt, %0d ticks held back as it was served, %0d resets; %0d wrong",
            number, loads, irqs, cleared, resets, wrong);
        $finish;
    end
endmodule
