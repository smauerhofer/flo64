// blitdraw.v: draws what blitwalk.v says, a step a tick (blitter.md, "How it is built"): takes the lines from the DDR3, shifts the source
// to its place, works out the pixels, and gathers the bytes of a line of the destination until it is complete.
//   The steps wait here, up to 16. A step goes when its line has come and there is room for what it writes; then nothing holds it any more:
//     1 the lines   2 shifted   3 the pixels: FILL, COPY, COPY-KEY, ROP, EXPAND, STRETCH   (BLEND, FILL-BLEND: 3 to 6)   then gathered, and written
module blitdraw (
    input  wire         clk,
    input  wire         kill,
    // ---- the command
    input  wire [3:0]   op,
    input  wire [1:0]   fmt,
    input  wire [3:0]   rop,
    input  wire         see_through,        // TRANSPARENT
    input  wire         keyed,              // STRETCH with KEY
    input  wire [31:0]  colour, colour2, key,
    input  wire [7:0]   alpha,
    // ---- the steps
    input  wire         st,
    output wire         st_ok,
    input  wire         pop_s, pop_d, exec, whole, fin, sel_lo, sel_hi,
    input  wire [4:0]   shift, lo, hi,
    input  wire [2:0]   sbit,
    input  wire [1:0]   pos,
    input  wire [29:5]  to,
    output wire         ended,              // the last step is done, and what it wrote is in blitport.v
    // ---- the lines
    input  wire         have,
    input  wire [255:0] line,
    output wire         get,
    // ---- what is written: put may come in any tick; used is blitport.v's
    input  wire [4:0]   used,
    output wire [4:0]   coming,             // how many lines are on the way to put
    output reg          put,
    output reg  [29:5]  put_addr,
    output reg  [255:0] put_data,
    output reg  [31:0]  put_bytes
);
    localparam [3:0] FILL = 0, COPY = 1, COPYKEY = 2, BLEND = 3, FILLBLEND = 4, ROP = 5, EXPAND = 6, LINE = 7, FRAME = 8, STRETCH = 9;
    genvar g;
    reg  use_key, blend, solid, wipe;       // from the command, which stands
    always @(posedge clk) begin
        use_key <= (op == COPYKEY) | ((op == STRETCH) & keyed);
        blend   <= (op == BLEND) | (op == FILLBLEND);
        solid   <= (op == FILL) | (op == LINE) | (op == FRAME);
    end

    // ================================================================ the steps that wait
    localparam W = 52;
    reg  [W-1:0] steps [0:15] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [4:0]   sw = 0, sr = 0;
    reg          uv = 0;
    reg  [W-1:0] u;
    wire         u_pop_s, u_pop_d, u_exec, u_whole, u_fin, u_sel_lo, u_sel_hi;
    wire [4:0]   u_shift, u_lo, u_hi;
    wire [2:0]   u_sbit;
    wire [1:0]   u_pos;
    wire [29:5]  u_to;
    assign {u_pop_s, u_pop_d, u_exec, u_whole, u_fin, u_sel_lo, u_sel_hi, u_shift, u_lo, u_hi, u_sbit, u_pos, u_to} = u;
    reg  [3:0]   pipe = 0;                  // whole lines between here and put
    assign       coming = {1'b0, pipe};
    wire         room = (coming + used < 5'd14);
    wire         go   = uv & (!(u_pop_s | u_pop_d) | have) & (!(u_exec & u_whole) | room);
    assign       get  = go & (u_pop_s | u_pop_d);
    assign       st_ok = (sw - sr != 5'd16);
    always @(posedge clk) begin
        if (st) steps[sw[3:0]] <= {pop_s, pop_d, exec, whole, fin, sel_lo, sel_hi, shift, lo, hi, sbit, pos, to};
        if (st) sw <= sw + 1'b1;
        if (!uv | go) begin
            uv <= (sw != sr);
            if (sw != sr) sr <= sr + 1'b1;
            u  <= steps[sr[3:0]];
        end
        if (kill) begin sw <= 5'd0; sr <= 5'd0; uv <= 1'b0; end
    end

    // ================================================================ 1: the lines
    reg  [255:0] s_new, s_old, d;
    reg          v1 = 0, v2 = 0, v3 = 0, v4 = 0, v5 = 0, v6 = 0;
    reg          whole1, whole2, whole3, whole4, whole5, whole6, fin1 = 0, fin2 = 0, fin3 = 0, fin4 = 0, fin5 = 0, fin6 = 0;
    reg          sel_lo1, sel_hi1;
    reg  [4:0]   shift1, lo1, hi1;
    reg  [2:0]   sbit1, sbit2;
    reg  [1:0]   pos1;
    reg  [29:5]  to1, to2, to3, to4, to5, to6;
    always @(posedge clk) begin
        if (go & u_pop_s) begin s_new <= line; s_old <= s_new; end
        if (go & u_pop_d) d <= line;
        v1 <= go & u_exec; fin1 <= go & u_fin;
        {whole1, sel_lo1, sel_hi1, shift1, lo1, hi1, sbit1, pos1, to1} <= {u_whole, u_sel_lo, u_sel_hi, u_shift, u_lo, u_hi, u_sbit, u_pos, u_to};
        if (kill) begin v1 <= 1'b0; fin1 <= 1'b0; end
    end

    // ================================================================ 2: the source's first byte comes to byte 0
    wire [255:0] low = sel_lo1 ? s_new : s_old, high = sel_hi1 ? s_new : s_old;
    wire [503:0] f0 = {high[247:0], low};
    wire [375:0] f1 = shift1[4] ? f0[503:128] : f0[375:0];
    wire [311:0] f2 = shift1[3] ? f1[375:64]  : f1[311:0];
    wire [279:0] f3 = shift1[2] ? f2[311:32]  : f2[279:0];
    wire [263:0] f4 = shift1[1] ? f3[279:16]  : f3[263:0];
    reg  [255:0] s2, d2;
    reg  [31:0]  m2;
    wire [31:0]  m1;
    generate for (g = 0; g < 32; g = g + 1) begin : masks assign m1[g] = (g >= lo1) & (g <= hi1); end endgenerate
    always @(posedge clk) begin
        s2 <= shift1[0] ? f4[263:8] : f4[255:0];
        d2 <= !blend ? d : fmt[1] ? {128'd0, pos1[1] ? d[255:128] : d[127:0]} : {192'd0, d[{pos1, 6'd0} +: 64]};
        m2 <= m1;
        {v2, fin2, whole2, sbit2, to2} <= {v1 & !kill, fin1 & !kill, whole1, sbit1, to1};
    end

    // ================================================================ 3: all but blending
    wire [31:0]  ink   = fmt[1] ? colour  : fmt[0] ? {2{colour[15:0]}}  : {4{colour[7:0]}};
    wire [31:0]  paper = fmt[1] ? colour2 : fmt[0] ? {2{colour2[15:0]}} : {4{colour2[7:0]}};
    wire [31:0]  keys  = fmt[1] ? key     : fmt[0] ? {2{key[15:0]}}     : {4{key[7:0]}};
    // EXPAND: bit 7 of the first byte is the pixel on the left
    wire [38:0]  row   = {s2[7:0], s2[15:8], s2[23:16], s2[31:24], s2[39:33]} << sbit2;
    wire [31:0]  bits  = row[38:7];
    wire [31:0]  same, on;                  // for each byte: it equals KEY's; its pixel's bit
    wire [255:0] r2;
    generate for (g = 0; g < 32; g = g + 1) begin : lanes
        assign same[g] = (s2[8*g +: 8] == keys[8*(g%4) +: 8]);
        assign on[g]   = fmt[1] ? bits[31 - g/4] : fmt[0] ? bits[31 - g/2] : bits[31 - g];
        wire   hole = fmt[1] ? &same[4*(g/4) +: 4] : fmt[0] ? &same[2*(g/2) +: 2] : same[g];
        wire [7:0] s_ = s2[8*g +: 8], d_ = d2[8*g +: 8];
        assign r2[8*g +: 8] = solid ? ink[8*(g%4) +: 8] :
                              (op == EXPAND) ? (on[g] ? ink[8*(g%4) +: 8] : paper[8*(g%4) +: 8]) :
                              (op == ROP) ? (({8{rop[3]}} & s_ & d_) | ({8{rop[2]}} & s_ & ~d_) | ({8{rop[1]}} & ~s_ & d_) | ({8{rop[0]}} & ~s_ & ~d_)) : s_;
    end endgenerate
    wire [31:0]  holes;
    generate for (g = 0; g < 32; g = g + 1) begin : gone
        assign holes[g] = (use_key & lanes[g].hole) | ((op == EXPAND) & see_through & !on[g]);
    end endgenerate
    reg  [255:0] r3;
    reg  [31:0]  m3, m4, m5, m6;
    always @(posedge clk) begin
        r3 <= r2;
        m3 <= m2 & ~(holes & {32{!blend}});
        {v3, fin3, whole3, to3} <= {v2 & !kill, fin2 & !kill, whole2, to2};
        {v4, fin4, whole4, to4, m4} <= {v3 & !kill, fin3 & !kill, whole3, to3, m3};
        {v5, fin5, whole5, to5, m5} <= {v4 & !kill, fin4 & !kill, whole4, to4, m4};
        {v6, fin6, whole6, to6, m6} <= {v5 & !kill, fin5 & !kill, whole5, to5, m5};
    end

    // ================================================================ 3 to 6: four pixels with alpha, as mix.v does it
    wire [127:0] q6;
    reg  [8:0]   layer;
    always @(posedge clk) layer <= alpha + alpha[7];
    generate for (g = 0; g < 4; g = g + 1) begin : px
        wire [15:0] half = d2[16*g +: 16];
        wire [31:0] below2 = fmt[1] ? d2[32*g +: 32] : {8'hFF, half[15:11], half[15:13], half[10:5], half[10:9], half[4:0], half[4:2]};
        wire [31:0] over2  = (op == FILLBLEND) ? colour : s2[32*g +: 32];
        reg  [31:0] below3, below4, below5;
        reg  [23:0] over3, over4;
        reg  [16:0] a3;                     // the source's alpha times ALPHA
        reg  [7:0]  a4, a5;                 // over 256
        reg  [16:0] b5;                     // what is left of the destination's alpha
        reg  signed [18:0] r5, g5, b_5;
        reg  [31:0] out6;
        wire [8:0]  a4_ = a4 + a4[7];       // 0 .. 256
        wire [7:0]  left4  = ~a4;
        wire [8:0]  left4_ = left4 + left4[7];
        wire [16:0] b6  = b5 + 17'd128;
        function signed [18:0] times(input [8:0] a, input [7:0] s, input [7:0] b);
            times = $signed({1'b0, a}) * ($signed({1'b0, s}) - $signed({1'b0, b}));
        endfunction
        function [7:0] sum(input [7:0] b, input signed [18:0] q);
            reg signed [18:0] t;
            begin t = $signed({3'd0, b, 8'd0}) + q; sum = t[15:8]; end
        endfunction
        always @(posedge clk) begin
            a3 <= over2[31:24] * layer; over3 <= over2[23:0]; below3 <= below2;
            a4 <= a3[15:8];             over4 <= over3;       below4 <= below3;
            a5 <= a4;                   below5 <= below4;
            r5  <= times(a4_, over4[23:16], below4[23:16]);
            g5  <= times(a4_, over4[15:8],  below4[15:8]);
            b_5 <= times(a4_, over4[7:0],   below4[7:0]);
            b5  <= below4[31:24] * left4_;
            out6 <= {a5 + b6[15:8], sum(below5[23:16], r5), sum(below5[15:8], g5), sum(below5[7:0], b_5)};
        end
        assign q6[32*g +: 32] = out6;
    end endgenerate
    wire [63:0]  q6h;                       // RGB565
    generate for (g = 0; g < 4; g = g + 1) begin : small_
        assign q6h[16*g +: 16] = {q6[32*g + 19 +: 5], q6[32*g + 10 +: 6], q6[32*g + 3 +: 5]};
    end endgenerate

    // ================================================================ the line is gathered, and written when it is complete
    wire         v   = blend ? v6 : v3, w_ = blend ? whole6 : whole3, f = blend ? fin6 : fin3;
    wire [31:0]  m   = blend ? m6 : m3;
    wire [255:0] r   = !blend ? r3 : fmt[1] ? {2{q6}} : {4{q6h}};
    reg  [31:0]  have_m = 0;
    reg  [255:0] have_r;
    wire [31:0]  all_m = m | have_m;
    reg  [2:0]   end_ = 0;
    assign       ended = end_[2];
    initial      put = 0;
    integer      i;
    always @(posedge clk) begin
        put <= 1'b0;
        end_ <= {end_[1:0], f};
        for (i = 0; i < 32; i = i + 1) if (v & m[i]) have_r[8*i +: 8] <= r[8*i +: 8];
        if (v) have_m <= w_ ? 32'd0 : all_m;
        if (f) have_m <= 32'd0;
        if (v & w_) begin
            put <= (all_m != 32'd0);
            put_addr <= blend ? to6 : to3; put_bytes <= all_m;
        end
        for (i = 0; i < 32; i = i + 1) put_data[8*i +: 8] <= m[i] ? r[8*i +: 8] : have_r[8*i +: 8];
        pipe <= pipe + (go & u_exec & u_whole) - (v & w_);
        if (kill) begin put <= 1'b0; have_m <= 32'd0; end_ <= 3'd0; pipe <= 4'd0; end
    end
endmodule
