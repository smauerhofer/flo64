// share_tb.v: share.v: two devices give numbered orders at random times. Each must arrive once, whole and in the device's order, must stand
//   still while it waits, and nobody may wait for more than one order of the other.
`timescale 1ns / 1ns
module share_tb;
    reg clk = 0; always #5 clk = !clk;
    reg g_sel = 0, j_sel = 0, g_we = 0, allow = 0; reg [31:0] g_n = 0, j_n = 0;
    wire g_take, j_take, b_sel, b_we; wire [29:5] b_addr; wire [255:0] b_wdata; wire [31:0] b_bytes;
    wire b_take = b_sel & allow;
    share dut (.d_clk(clk), .g_sel(g_sel), .g_we(g_we), .g_addr(g_sel ? {1'b0, g_n[23:0]} : 25'h0AAAAAA), .g_wdata({8{g_n}}), .g_bytes(~g_n), .g_take(g_take),
        .j_sel(j_sel), .j_addr(j_sel ? {1'b1, j_n[23:0]} : 25'h1555555), .j_wdata({8{~j_n}}), .j_bytes(j_n), .j_take(j_take),
        .b_sel(b_sel), .b_we(b_we), .b_addr(b_addr), .b_wdata(b_wdata), .b_bytes(b_bytes), .b_take(b_take));
    integer wrong = 0, seed = 1, t, g_got = 0, j_got = 0, g_over = 0, j_over = 0, idle = 0;
    reg was = 0; reg [313:0] o;
    task bad(input [8*20-1:0] what); begin wrong = wrong + 1; if (wrong < 9) $display("WRONG: %0s, %0t", what, $time); end endtask
    initial begin
        for (t = 0; t < 200000; t = t + 1) begin
            @(posedge clk);
            if (was & (!b_sel | {b_we, b_addr, b_wdata, b_bytes} !== o)) bad("an order that waits");
            was = b_sel & !b_take; o = {b_we, b_addr, b_wdata, b_bytes};
            if ((g_take & j_take) | (b_take !== (g_take | j_take)) | (g_take & !g_sel) | (j_take & !j_sel)) bad("take");
            if (b_take & b_addr[29]) begin
                if (b_addr[28:5] !== j_got[23:0] | b_wdata !== {8{~j_got}} | b_bytes !== j_got | !b_we | !j_take) bad("the decoder's");
                j_got = j_got + 1; g_over = g_sel ? g_over + 1 : 0; j_over = 0; if (g_over > 1) bad("the blitter waits");
            end else if (b_take) begin
                if (b_addr[28:5] !== g_got[23:0] | b_wdata !== {8{g_got}} | b_bytes !== ~g_got | b_we !== g_we | !g_take) bad("the blitter's");
                g_got = g_got + 1; j_over = j_sel ? j_over + 1 : 0; g_over = 0; if (j_over > 1) bad("the decoder waits");
            end
            idle = !b_sel & (g_sel | j_sel) ? idle + 1 : 0; if (idle > 1) bad("the port is empty");
            if (g_take) g_n <= g_n + 1; if (j_take) j_n <= j_n + 1;
            if (g_take | !g_sel) begin g_sel <= $random(seed) % (1 + (t >> 14) % 4) == 0; g_we <= $random(seed); end
            if (j_take | !j_sel) j_sel <= $random(seed) % (1 + (t >> 15) % 5) == 0;
            allow <= $random(seed) % (1 + (t >> 13) % 3) == 0;
        end
        if (g_got < 20000 | j_got < 20000) bad("too few");
        $display("share: %0d orders of the blitter, %0d of the decoder, %0d wrong", g_got, j_got, wrong);
        $finish;
    end
endmodule
