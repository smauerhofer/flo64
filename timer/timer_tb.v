// timer_tb.v: the timers against a model that knows only when the next event is due, not a count that goes
// down. At random: loads and stores of all registers and of other places, short periods, resets. Compared in
// every tick: the four interrupts; every load.   make test
`timescale 1ns/1ps
module timer_tb;
    reg         clk = 0, reset = 1, sel = 0, we = 0;
    always #10 clk = !clk;
    reg  [1:0]  size = 2;
    reg  [11:0] addr = 0;
    reg  [31:0] wdata = 0;
    wire [63:0] rdata;
    wire        ready;
    wire [3:0]  irq;
    timer dut (.clk(clk), .reset(reset), .io_sel(sel), .io_we(we), .io_size(size), .io_addr(addr), .io_wdata(wdata),
        .io_rdata(rdata), .io_ready(ready), .irq(irq));
    // ---- the model: while it counts, due = the tick of the event; while it does not, left = COUNT
    reg         en [0:3], ie [0:3], os [0:3], f [0:3], ov [0:3];
    reg  [31:0] per [0:3];
    reg  [63:0] due [0:3], left [0:3], now = 0, since = 0, seen = 0, want;
    reg         hit, ok;
    integer     seed = 1, number, wrong = 0, loads = 0, stores = 0, events = 0, lost = 0, both = 0, ends = 0, resets = 0, i, t;
    reg  [31:0] r, r2;
    function [63:0] count(input integer n); count = en[n] ? due[n] - now : left[n]; endfunction
    task set(input integer n, input [63:0] c); begin left[n] = c; due[n] = now + 1 + c; end endtask
    function [63:0] value(input integer dummy);
        begin
            i = addr[5:4]; value = 0;
            if (size == 2 & addr[11:6] == 0 & addr[1:0] == 0)
                case (addr[3:2]) 0: value = {os[i], ie[i], en[i]}; 1: value = per[i]; 2: value = count(i) & 64'hFFFF_FFFF; 3: value = {ov[i], f[i]}; endcase
            if (size == 3 & addr == 12'h40) value = now - since;
        end
    endfunction
    initial begin
        if (!$value$plusargs("seed=%d", seed)) seed = 1;
        number = seed;
        for (i = 0; i < 4; i = i + 1) begin en[i] = 0; ie[i] = 0; os[i] = 0; f[i] = 0; ov[i] = 0; per[i] = 0; due[i] = 0; left[i] = 0; end
        for (t = 0; t < 400000; t = t + 1) begin
            @(negedge clk);
            r = $random(seed); r2 = $random(seed);
            reset = (t < 3) | (r[31:20] == 0);
            if (reset) sel = 0;
            else if (!sel & (r[1:0] == 0)) begin
                sel = 1; we = (r[3:2] != 0); size = (r[7:4] == 0) ? r[9:8] : 2'd2;
                addr = {(r[14:10] == 0) ? r[20:15] : 6'd0, r2[3:0], (r[25:21] == 0) ? r[27:26] : 2'd0};
                if (r2[7:4] == 0) begin addr = 12'h040; if (r2[10:8] != 0) begin size = 3; we = r2[11]; end end
                wdata = (r2[14:12] == 0) ? $random(seed) : (r2[14:12] == 1) ? 32'd0 : {27'd0, r2[19:15]};
            end
            #1;                                              // ---- this tick, before its edge
            if (t > 3)
                for (i = 0; i < 4; i = i + 1) if (irq[i] !== (f[i] & ie[i])) begin
                    wrong = wrong + 1; if (wrong < 10) $display("tick %0d: irq %b   WRONG", t, irq); end
            if (sel & ready & !we) begin
                loads = loads + 1;
                if (rdata !== seen) begin wrong = wrong + 1; if (wrong < 10) $display("tick %0d: load %h: %h, not %h   WRONG", t, addr, rdata, seen); end
            end
            seen = value(0);
            ok = sel & ready & we & size == 2 & addr[11:6] == 0 & addr[1:0] == 0;
            if (ok) stores = stores + 1;
            for (i = 0; i < 4; i = i + 1) begin
                hit = en[i] & (due[i] == now);
                if (hit) begin
                    events = events + 1;
                    if (ok & addr[5:4] == i & addr[3:2] == 3) both = both + 1;
                    if (f[i] & !(ok & addr[5:4] == i & addr[3:2] == 3 & wdata[0])) begin ov[i] = 1; lost = lost + 1; end
                    else if (ok & addr[5:4] == i & addr[3:2] == 3 & wdata[1]) ov[i] = 0;
                    f[i] = 1;
                    if (os[i]) begin en[i] = 0; left[i] = 0; ends = ends + 1; end
                    else due[i] = now + ((per[i] == 0) ? 64'h1_0000_0000 : {32'd0, per[i]});
                end
                if (ok & addr[5:4] == i)
                    case (addr[3:2])
                        0: begin                             // the count of this tick is the old EN's
                            if (!hit & en[i] & !wdata[0]) left[i] = due[i] - now - 1;
                            if (hit & en[i] & !wdata[0]) left[i] = due[i] - now - 1;
                            if (!en[i] & wdata[0]) due[i] = now + 1 + left[i];
                            {os[i], ie[i], en[i]} = wdata[2:0];
                        end
                        1: begin per[i] = wdata; set(i, {32'd0, wdata - 32'd1}); end
                        2: set(i, {32'd0, wdata});
                        3: if (!hit) begin if (wdata[0]) f[i] = 0; if (wdata[1]) ov[i] = 0; end
                    endcase
                if (reset) begin en[i] = 0; ie[i] = 0; os[i] = 0; f[i] = 0; ov[i] = 0; per[i] = 0; left[i] = 0; end
            end
            now = now + 1;
            if (reset) begin since = now; resets = resets + 1; end
            @(posedge clk); if (sel & ready) #1 sel = 0;
        end
        $display("timer: seed %0d, %0d loads, %0d stores, %0d events (%0d missed ones, %0d in the tick of a store to FLAGS, %0d of ONESHOT), %0d resets; %0d wrong",
            number, loads, stores, events, lost, both, ends, resets, wrong);
        $finish;
    end
endmodule
