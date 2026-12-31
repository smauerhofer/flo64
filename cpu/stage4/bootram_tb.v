// bootram_tb.v: the boot RAM with random accesses at both ports, against an array of bytes.
//   vvp bootram_tb.vvp      (make test-boot in ../stage1)
`timescale 1ns/1ps
module bootram_tb;
    reg          clk = 0, reset = 1, a_sel = 0, b_sel = 0, b_we = 0, b_line = 0;
    always #5 clk = !clk;
    reg  [8:0]   a_addr = 0;
    reg  [10:0]  b_addr = 0;
    reg  [7:0]   b_be = 0;
    reg  [255:0] b_wdata = 0, want;
    wire [255:0] a_rdata, b_rdata;
    wire         a_ready, b_ready;
    bootram dut (.clk(clk), .reset(reset), .a_sel(a_sel), .a_addr(a_addr), .a_rdata(a_rdata), .a_ready(a_ready),
        .b_sel(b_sel), .b_we(b_we), .b_line(b_line), .b_addr(b_addr), .b_be(b_be), .b_wdata(b_wdata),
        .b_rdata(b_rdata), .b_ready(b_ready));
    reg  [7:0]   m [0:16383];
    integer      i, n, ticks, wrong = 0, seed = 1, reads = 0, writes = 0, lines = 0;
    // few lines, at both ends of the RAM
    function [8:0] some(input integer r); some = {{6{r[5]}}, r[2:0]}; endfunction
    task line_of(input [8:0] a);
        for (i = 0; i < 32; i = i + 1) want[8*i +: 8] = m[{a, 5'd0} + i];
    endtask
    initial begin
        for (i = 0; i < 16384; i = i + 1) m[i] = 0;
        repeat (3) @(negedge clk);
        reset = 0;
        for (n = 0; n < 40000; n = n + 1) begin
            if ($random(seed) & 1) begin
                b_sel = 1; b_we = $random(seed); b_line = b_we & ($random(seed) >> 3); b_be = $random(seed);
                b_addr = {some($random(seed)), 2'd0} | ($random(seed) & 3);
                b_wdata = {$random(seed), $random(seed), $random(seed), $random(seed),
                           $random(seed), $random(seed), $random(seed), $random(seed)};
                ticks = 0;
                #1 while (!b_ready & ticks < 9) begin @(negedge clk); ticks = ticks + 1; #1; end
                line_of(b_addr[10:2]);
                if (ticks != (b_we ? 1 : 2)) begin wrong = wrong + 1; $display("b takes %0d ticks", ticks + 1); end
                if (!b_we) begin
                    reads = reads + 1;
                    if (b_rdata !== want) begin wrong = wrong + 1; $display("b %h: %h, not %h   WRONG", b_addr, b_rdata, want); end
                end else writes = writes + 1;
                @(negedge clk);
                if (b_we) for (i = 0; i < 32; i = i + 1)
                    if (b_line | ((i / 8 == b_addr[1:0]) & b_be[i % 8])) m[{b_addr[10:2], 5'd0} + i] = b_wdata[8*i +: 8];
                b_sel = 0;
            end else begin
                a_sel = 1; a_addr = some($random(seed)); lines = lines + 1;
                ticks = 0;
                #1 while (!a_ready & ticks < 9) begin @(negedge clk); ticks = ticks + 1; #1; end
                line_of(a_addr);
                if (ticks != 2) begin wrong = wrong + 1; $display("a takes %0d ticks", ticks + 1); end
                if (a_rdata !== want) begin wrong = wrong + 1; $display("a %h: %h, not %h   WRONG", a_addr, a_rdata, want); end
                @(negedge clk); a_sel = 0;
            end
            if ($random(seed) & 1) @(negedge clk);
            if (wrong > 5) $finish;
        end
        $display("bootram: %0d reads, %0d writes, %0d lines of code, %0d wrong", reads, writes, lines, wrong);
        $finish;
    end
endmodule
