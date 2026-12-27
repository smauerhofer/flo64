// mix.v: the layers over one another (video.md, "Composition"), on the pixel clock, in 5 ticks.
//   out = (a' * graphics + (256 - a') * below) / 256,   below = the text's pixel, or BACK where there is no text
module mix (
    input  wire         pix,
    input  wire         visible, hsync, vsync,
    input  wire [23:0]  back,
    // ---- the text's pixel
    input  wire         t_in,               // there is a cell
    input  wire         t_gfx, t_front,     // its flags
    input  wire         t_ink,              // its ink (not the paper), whichever colour that has
    input  wire [23:0]  t_rgb,
    // ---- the graphics' pixel
    input  wire         g_in,
    input  wire [31:0]  g_argb,
    input  wire [7:0]   g_alpha,            // the layer's
    output reg  [23:0]  rgb,
    output reg          solid,              // for the sprites' collisions: a text's ink, or graphics with alpha > 0
    output wire         o_visible, o_hsync, o_vsync
);
    // 1: which ones   2: the pixel's alpha times the layer's   3: 0 .. 256   4: times the difference   5: the sum
    reg  [23:0] below1, below2, below3, below4, g1, g2, g3;
    reg  [7:0]  a1;
    reg  [8:0]  layer = 0, a3;
    reg         ink1, solid2, solid3, solid4;
    reg  [16:0] a2;
    wire [7:0]  a2_ = a2[15:8];             // (255 * 256 at most)
    reg  signed [18:0] p4r, p4g, p4b;
    function [7:0] sum(input [7:0] b, input signed [18:0] p);
        reg signed [18:0] s;
        begin s = $signed({3'd0, b, 8'd0}) + p; sum = s[15:8]; end
    endfunction
    function signed [18:0] times(input [8:0] a, input [7:0] g, input [7:0] b);
        times = $signed({1'b0, a}) * ($signed({1'b0, g}) - $signed({1'b0, b}));
    endfunction
    always @(posedge pix) begin
        layer  <= g_alpha + g_alpha[7];
        below1 <= t_in ? t_rgb : back;
        g1     <= g_argb[23:0];
        a1     <= (g_in & (!t_in | (t_gfx & !(t_front & t_ink)))) ? g_argb[31:24] : 8'd0;
        a2     <= a1 * layer;
        ink1   <= t_in & t_ink;
        {solid, solid4, solid3, solid2} <= {solid4, solid3, solid2, ink1 | (a1 != 8'd0)};
        a3     <= a2_ + a2_[7];
        {below2, below3, below4} <= {below1, below2, below3};
        {g2, g3} <= {g1, g2};
        p4r    <= times(a3, g3[23:16], below3[23:16]);
        p4g    <= times(a3, g3[15:8],  below3[15:8]);
        p4b    <= times(a3, g3[7:0],   below3[7:0]);
        rgb    <= {sum(below4[23:16], p4r), sum(below4[15:8], p4g), sum(below4[7:0], p4b)};
    end
    reg  [14:0] sync = 0;
    always @(posedge pix) sync <= {sync[11:0], visible, hsync, vsync};
    assign {o_visible, o_hsync, o_vsync} = sync[14:12];
endmodule
