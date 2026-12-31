// jpegwrite.v: the pixels' way into the DDR3 (jpeg.md, "The writer"): their address, RGB565 or ARGB8888, up to a line of 32 bytes in one order.
//   Only pixels inside the picture are written. What a line does not get stays as it is in the memory.
//   base, stride, wide, shrink, width, height hold from the picture's first pixel to its last (idle).
module jpegwrite (
    input  wire         clk,
    input  wire         reset,                  // forgets the pixels that are here, not the orders that are given
    input  wire [29:0]  base,
    input  wire [23:0]  stride,
    input  wire         wide,                   // ARGB8888
    input  wire [1:0]   shrink,
    input  wire         h2, v2,
    input  wire [15:0]  width, height,          // before it is made smaller
    input  wire         p_valid,
    input  wire [23:0]  p,
    input  wire [3:0]   p_x, p_y,
    input  wire         p_last,
    input  wire [25:0]  p_place,                // the MCU's row, column
    output wire         p_take,
    output wire         idle,                   // all is with the DDR3's controller
    // ---- to blitport.v
    output reg          put,
    output reg  [29:5]  addr,
    output reg  [255:0] data,
    output reg  [31:0]  bytes,
    input  wire [4:0]   used
);
    initial     put = 1'b0;                     // blitport.v knows no reset
    // up to 5 pixels are on their way here, and each may need an order of its own; one more is in put
    assign      p_take = used <= 5'd9;

    // ================================================================ the place in the picture, the address
    wire [2:0]  up_x = 3'd3 + h2 - shrink, up_y = 3'd3 + v2 - shrink;
    wire [2:0]  round = ~(3'b111 << shrink);
    wire [16:0] wide_x = ({1'b0, width} + round) >> shrink, high_y = ({1'b0, height} + round) >> shrink;
    reg         a1, a2, a3, l1, l2, l3, in2, in3;               // a pixel; the MCU's last; it is inside
    reg  [23:0] c1, c2, c3;
    reg  [16:0] x1, y1, x2;
    reg  signed [42:0] down;
    reg  [29:0] at;
    always @(posedge clk) begin
        a1 <= p_valid & p_take; l1 <= p_last; c1 <= p;
        x1 <= ({4'd0, p_place[12:0]} << up_x) + p_x;
        y1 <= ({4'd0, p_place[25:13]} << up_y) + p_y;
        a2 <= a1; l2 <= l1; c2 <= c1; x2 <= x1;
        in2  <= x1 < wide_x & y1 < high_y;
        down <= $signed({1'b0, y1}) * $signed({1'b0, stride});
        a3 <= a2; l3 <= l2; c3 <= c2; in3 <= in2;
        at <= base + down[29:0] + (wide ? {x2, 2'b00} : {x2, 1'b0});
        if (reset) {a1, a2, a3} <= 3'd0;
    end

    // ================================================================ a line's bytes, until a pixel of another line comes or the MCU ends
    wire [31:0]  pixel = wide ? {8'hFF, c3} : {2{c3[23:19], c3[15:10], c3[7:3]}};
    wire [31:0]  here = wide ? 32'hF << {at[4:2], 2'b00} : 32'h3 << {at[4:1], 1'b0};
    reg          open, close;
    reg  [29:5]  line;
    reg  [255:0] kept;
    reg  [31:0]  marks;
    wire         draw = a3 & in3;
    wire         other = close | line != at[29:5];              // not to the open one
    integer      i;
    always @(posedge clk) begin
        put <= open & (close | (draw & other));
        addr <= line; data <= kept; bytes <= marks;
        if (draw) begin
            for (i = 0; i < 32; i = i + 1) if (here[i]) kept[8*i +: 8] <= pixel[8*(i%4) +: 8];
            line <= at[29:5];
            marks <= (open & !other ? marks : 32'd0) | here;
        end
        open  <= draw | (open & !close);
        close <= a3 & l3;
        if (reset) begin open <= 1'b0; close <= 1'b0; put <= 1'b0; end
    end
    assign      idle = !(a1 | a2 | a3 | open | put) & used == 0;
endmodule
