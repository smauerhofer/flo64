// port_tb.v: the two ports of ddr3.v together, on the model (make test). The processor's side writes and reads at random in 64 lines, the video
// unit's reads groups of lines elsewhere, sometimes without a pause. Each must get its own lines, in order; the processor must not wait long.
`timescale 1ns/1ps
module port_tb;
    reg          clk = 0, reset = 1;
    always #10 clk = !clk;
    reg          sel = 0, we = 0;
    reg  [29:5]  addr = 0;
    reg  [255:0] wdata = 0;
    reg  [31:0]  bytes = 0;
    wire         take, rvalid, ready, error, v_clk, v_take, v_valid;
    wire [255:0] rdata, v_data;
    reg          v_sel = 0;
    reg  [29:5]  v_addr = 0;
    ddr3 mem (.b_sel(1'b0), .b_we(1'b0), .b_addr(25'd0), .b_wdata(256'd0), .b_bytes(32'd0),
        .clk(clk), .reset(reset), .sel(sel), .we(we), .addr(addr), .wdata(wdata), .bytes(bytes), .take(take), .rvalid(rvalid),
        .rdata(rdata), .ready(ready), .error(error), .v_clk(v_clk), .v_sel(v_sel), .v_addr(v_addr), .v_take(v_take), .v_valid(v_valid), .v_data(v_data));
    integer      seed = 5, wrong = 0, i, j, a, n = 0, lines = 0, vseed = 9, left = 0, longest = 0, ticks, busy = 0, burst = 0, t0, t1;
    reg  [255:0] mine [0:63];
    reg  [24:0]  asked [0:63];
    integer      put = 0, get = 0;
    function [255:0] first(input [24:0] l); first = {8{{7'h55, l} ^ 32'h1234_5678}}; endfunction
    task bad(input [8*40-1:0] what); begin wrong = wrong + 1; if (wrong < 20) $display("%0t %0s   WRONG", $time, what); end endtask
    // ---- the video unit
    always @(posedge v_clk) begin
        if (v_take === 1'b1) begin asked[put % 64] = v_addr; put = put + 1; left = left - 1; end
        if (v_valid === 1'b1) begin
            if (put == get) bad("a line nobody asked for"); else if (v_data !== first(asked[get % 64])) bad("another line for the video unit");
            get = get + 1; lines = lines + 1;
        end
        #1 if (left == 0) begin
            v_sel = 0;
            if (ready & (n < 3000) & ((n % 1000 > 500) | (($random(vseed) & 63) == 0))) begin left = 1 + $unsigned($random(vseed)) % 60; v_sel = 1; v_addr = 25'h40_0000 + ($random(vseed) & 25'hFFFFF); end
        end else if (v_take === 1'b1 || asked[(put - 1) % 64] == v_addr) v_addr = v_addr + 1;
    end
    // ---- the processor
    initial begin
        #100 reset = 0;
        for (i = 0; i < 64; i = i + 1) mine[i] = first(i);
        for (n = 0; n < 3000; n = n + 1) begin
            @(posedge clk); #1;
            a = $unsigned($random(seed)) % 64; we = $random(seed); addr = a; bytes = $random(seed) | {32{(n & 1) == 0}};
            wdata = {8{$random(seed)}} ^ {4{$random(seed), 32'd0}};
            sel = 1; ticks = 0;
            #1; while (!take) begin @(posedge clk); #2; ticks = ticks + 1; if (ticks > 4000) begin bad("no take"); $finish; end end
            @(posedge clk); #1 sel = 0;
            if (we) begin for (j = 0; j < 32; j = j + 1) if (bytes[j]) mine[a][8*j +: 8] = wdata[8*j +: 8]; end
            else begin
                ticks = 0; while (!rvalid) begin @(posedge clk); #1; ticks = ticks + 1; end
                if (error) bad("error");
                if (rdata !== mine[a]) bad("another line for the processor");
                if (ticks > longest) longest = ticks;
            end
            if (n % 100 < 30) repeat ($unsigned($random(seed)) % 40) @(posedge clk);
        end
        wait (left == 0); #3000;
        if (put != get) bad("lines are lost");
        if (longest > 90) bad("the processor waits too long");
        // how fast: 64 lines alone
        $display("ddr3 ports: %0d lines for the video unit, at most %0d at once on their way; the processor waits at most %0d ticks; %0d wrong",
            lines, mem.mc.most, longest, wrong + mem.mc.wrong);
        $finish;
    end
    initial begin #40_000_000 $display("ddr3 ports: HANGS, 1 or more wrong"); $finish; end
endmodule
