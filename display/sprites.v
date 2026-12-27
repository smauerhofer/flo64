// sprites.v: the sprites (video.md, "The sprites"), on the pixel clock.
//
//   While a line of the picture is shown, the next one is drawn into the other half of a line buffer. An entry of it, one a pixel, is what all the
//   sprites there give together: the colour times its coverage, the coverage (0: empty .. 256: opaque) and the front sprite's place in the list.
//     1. eol of the last output line of a pixel's line: the drawing for the line that comes now ends, whatever is missing (OVERFLOW)
//     2. 17 ticks later, when everything on its way is written: the halves change places
//     3. scan, 128 ticks: the live table; the first 32 sprites on the line go into the list
//     4. the rows of their patterns are ordered from the DDR3, all in one go (videofetch.v)
//     5. drawing: as soon as a sprite's row is there, 4 pixels a tick, from the front sprite to the back one. So each adds what the ones before it
//        let through, and a word of the buffer is read, 6 ticks later written; until then nobody else may take it (clash)
//   What is shown is cleared behind the display; in the vertical blank both halves are.
module sprites (
    input  wire         pix,
    input  wire         reset,
    // ---- the registers
    input  wire         w,
    input  wire [5:0]   w_reg,
    input  wire [31:0]  w_data,
    output reg          copying,            // the table is being copied: the frame interrupt waits for it
    output wire [6:0]   t_addr,             // the processor's table; the answer a tick later
    input  wire [127:0] t_q,
    // ---- the raster and the picture's lines, from text.v
    input  wire [11:0]  width,
    input  wire         ended,              // a visible line of the output is over
    input  wire         starts,             // the halves change; next is to be drawn
    input  wire [11:0]  next,
    input  wire         wipes,              // in the blank
    input  wire         visible,
    input  wire [11:0]  px,
    input  wire         px_step,
    input  wire         half,               // py[0]
    input  wire         last_rep,           // the last output line of this one
    // ---- the fetch
    input  wire         d_clk,
    output reg          go,
    output reg  [5:0]   f_count,
    input  wire         done,
    input  wire [5:0]   f_gray,             // how many rows ever came, modulo 64
    input  wire [4:0]   f_a, f_b,
    output wire [27:0]  f_order,            // of place f_a: address, lines - 1
    output wire [2:0]   f_last,             // of place f_b: lines - 1
    input  wire         p_we,
    input  wire [7:0]   p_wa,               // place, line
    input  wire [255:0] p_d,
    // ---- four copies of the palette
    output wire [31:0]  pal_addr,
    input  wire [127:0] pal_q,
    // ---- over the picture, 2 ticks
    input  wire [23:0]  i_rgb,
    input  wire         i_visible, i_hsync, i_vsync,
    input  wire         i_solid,            // graphics or a text's ink
    output reg  [23:0]  rgb,
    output reg          o_visible, o_hsync, o_vsync,
    // ---- to the processor's side
    output reg          over,               // turns over: OVERFLOW
    output reg          c_go,               // turns over: c_item is a sprite with a collision
    output reg  [8:0]   c_item,             // {sprite, with a sprite, with the background}
    input  wire         c_ack
);
    integer i;
    initial begin copying = 0; go = 0; over = 0; c_go = 0; f_count = 0; end
    // ================================================================ the registers, the live table
    reg         on = 0;
    reg  [1:0]  scale = 0;
    reg  [7:0]  cc = 0;
    reg  [11:0] pw = 0;                     // the picture's width, a part of a pixel too
    wire [27:0] third = (width + 12'd2) * 16'd21846;
    reg  [127:0] live [0:127] /* synthesis syn_ramstyle = "block_ram" */;
    reg  [127:0] live_q;
    reg  [7:0]  sn = 0;
    assign      t_addr = cc[6:0];
    wire [6:0]  cc_was = cc[6:0] - 1'b1;
    always @(posedge pix) begin
        if (w & (w_reg == 6'd1)) scale <= w_data[5:4];
        if (w & (w_reg == 6'd48)) begin
            on <= w_data[0]; copying <= w_data[0] & !w_data[3]; cc <= 8'd0;
        end else if (copying) begin
            cc <= cc + 1'b1; copying <= !cc[7];
        end
        pw <= (scale == 2'd0) ? width : (scale == 2'd1) ? (width + 1'b1) >> 1 : (scale == 2'd2) ? third[27:16] : (width + 2'd3) >> 2;
        if (copying & (cc != 8'd0)) live[cc_was] <= t_q;
        live_q <= live[sn[6:0]];
    end

    // ================================================================ what happens when
    reg  [16:0] wait_e = 0, wait_s = 0;     // 17 ticks: the display and the drawing are through
    reg  [11:0] line = 0;
    reg         draw_half = 0;              // the half that is drawn
    wire        ended_ = wait_e[16], start_ = wait_s[16];
    wire        stop = starts | wipes | reset;
    always @(posedge pix) begin
        wait_e <= {wait_e[15:0], ended};
        wait_s <= {wait_s[15:0], starts & !reset};
        if (starts) line <= next;
        if (start_) draw_half <= line[0];
    end
    reg  [2:0]  d = 0;
    always @(posedge pix) d <= {d[1:0], done};
    wire        fetching = (d[2] != go);    // the last order is not all there: its list must stay

    // ================================================================ the scan: which sprites are on the line
    reg         scanning = 0;
    reg         v1 = 0, v2 = 0, v3 = 0, v_4 = 0, v_5 = 0, end1 = 0, end2 = 0, end3 = 0, end4 = 0, end5 = 0, end6 = 0;
    wire [31:0] look = live_q[95:64];
    function [6:0] side(input [1:0] size); side = size[1] ? 7'd64 : size[0] ? 7'd32 : 7'd16; endfunction
    function [8:0] wide(input [1:0] size, input [1:0] sc); wide = sc[1] ? {side(size), 2'd0} : sc[0] ? {1'b0, side(size), 1'b0} : {2'd0, side(size)}; endfunction
    reg  signed [16:0] dy2, xe2;            // the line within the sprite; the pixel behind its right edge
    reg  signed [15:0] x2;
    reg  [31:0] look2, look3, look4, look5;
    reg  [29:4] pat2, pat3, pat4, at5;
    reg  [15:0] pst2, stride3;
    wire [6:0]  side2 = side(look2[2:1]);
    wire [8:0]  high2 = wide(look2[2:1], look2[9:8]);
    wire [5:0]  row2  = look2[9] ? dy2[7:2] : look2[8] ? dy2[6:1] : dy2[5:0];
    wire [5:0]  flip2 = (side2 - 1'b1) & {6{look2[5]}};
    wire signed [16:0] pw_ = {5'd0, pw};
    wire [11:0] xl2 = ((xe2 > pw_) ? pw : xe2[11:0]) - 1'b1;
    reg  [5:0]  row3;
    reg  [8:0]  first3, first4, first5, last3, last4, last5;            // the words of the buffer, 4 pixels each
    reg  [9:0]  dx3, dx4, dx5;              // the first word's first pixel, within the sprite: -3 .. 255
    reg  [21:0] product4;
    reg  [5:0]  count = 0;
    reg         over_draw = 0, over_shown = 0, run = 0;     // run: drawing
    // the list, of the line that is drawn: attributes for the drawing, orders for the fetch. The numbers are needed until the line has been shown
    localparam  ATTR = 51;
    reg  [ATTR-1:0] attr [0:31] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [27:0] order  [0:31] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [2:0]  lasts  [0:31] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [6:0]  number [0:63] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [6:0]  sn1, sn2, sn3, sn4, sn5;    // the sprite that is in stage 5
    wire [2:0]  lines5 = look5[3] ? (look5[2] ? 3'd7 : look5[1] ? 3'd3 : 3'd1) : (look5[2] ? 3'd1 : 3'd0);       // - 1
    assign      f_order = order[f_a];
    assign      f_last  = lasts[f_b];
    wire        put = v_5 & !count[5] & !stop;
    always @(posedge pix) begin
        if (start_) begin
            scanning <= on & !fetching; sn <= 8'd0; count <= 6'd0;
        end else if (scanning) begin
            sn <= sn + 1'b1; if (sn[6:0] == 7'd127) scanning <= 1'b0;
        end
        v1    <= scanning;      end1 <= scanning & (sn[6:0] == 7'd127);
        // 2
        v2    <= v1 & look[0];  end2 <= end1;
        dy2   <= {5'd0, line} - {live_q[31], live_q[31:16]};
        x2    <= live_q[15:0];
        xe2   <= {live_q[15], live_q[15:0]} + wide(look[2:1], look[7:6]);
        look2 <= look; pat2 <= live_q[61:36]; pst2 <= live_q[111:96];
        // 3
        v3    <= v2 & !dy2[16] & (dy2[15:0] < high2) & !xe2[16] & (xe2 != 17'd0) & (x2 < pw_);
        end3  <= end2;
        row3  <= row2 ^ flip2;
        stride3 <= (pst2 != 16'd0) ? pst2 : look2[3] ? {side2, 2'd0} : side2;
        first3 <= x2[15] ? 9'd0 : x2[10:2];
        dx3   <= 10'd0 - (x2[15] ? x2[9:0] : {8'd0, x2[1:0]});
        last3 <= xl2[10:2];
        look3 <= look2; pat3 <= pat2;
        // 4
        v_4   <= v3; end4 <= end3; product4 <= row3 * stride3;
        {first4, last4, dx4, look4, pat4} <= {first3, last3, dx3, look3, pat3};
        // 5
        v_5   <= v_4; end5 <= end4; at5 <= pat4 + product4[21:4];
        {first5, last5, dx5, look5} <= {first4, last4, dx4, look4};
        {sn5, sn4, sn3, sn2, sn1} <= {sn4, sn3, sn2, sn1, sn[6:0]};
        if (v_5 & count[5]) over_draw <= 1'b1;
        if (put) count <= count + 1'b1;
        end6  <= end5;
        if (stop) begin scanning <= 1'b0; {v1, v2, v3, v_4, v_5, end1, end2, end3, end4, end5, end6} <= 11'd0; end
        if (stop & (scanning | v1 | v2 | v3 | v_4 | v_5 | end6 | run)) over_draw <= 1'b1;
        if (start_) over_draw <= on & fetching;             // the DDR3 has not even brought the last line's
        if (wipes)  over_draw <= 1'b0;
    end
    // (a RAM's write is best alone)
    always @(posedge pix) if (put) begin
        attr[count[4:0]]   <= {first5, last5, dx5, look5[31:16], look5[7:6], look5[4:1], at5[4] & !look5[3] & (look5[2:1] == 2'd0)};
        order[count[4:0]]  <= {at5[29:5], lines5};
        lasts[count[4:0]]  <= lines5;
        number[{draw_half, count[4:0]}] <= sn5;
    end

    // ================================================================ drawing: which word next
    reg  [4:0]  place = 0;                  // in the list
    reg  [5:0]  place_next = 0;
    reg  [8:0]  word, word_last;
    reg  [9:0]  dx;
    reg  [15:0] looks;                      // ALPHA, PAL_OFS
    reg  [1:0]  sx, size;
    reg         flipx, argb, odd16;         // odd16: 16 bytes, in the upper half of the 32
    wire [5:0]  gray_bin;
    reg  [5:0]  gray1 = 0, gray2 = 0, came = 0, base = 0, before_ = 0;
    assign gray_bin = {gray2[5], ^gray2[5:4], ^gray2[5:3], ^gray2[5:2], ^gray2[5:1], ^gray2};
    reg         t1 = 0, t2 = 0, t3 = 0, t4 = 0, t5 = 0, t6 = 0; // a word was taken 1 .. 6 ticks ago
    reg  [8:0]  word1, word2, word3, word4, word5, word6, word7, word8, word9, word10, word11, word12, word13;
    wire        clash = (t1 & (word1 == word)) | (t2 & (word2 == word)) | (t3 & (word3 == word)) | (t4 & (word4 == word))
                      | (t5 & (word5 == word)) | (t6 & (word6 == word));
    wire        fire  = run & (came > {1'b0, place}) & !clash;
    wire        load  = (end6 & (count != 6'd0) & !stop) | (fire & (word == word_last) & (place_next != count));
    wire [4:0]  load_at = place_next[4:0];
    wire [ATTR-1:0] attr_q = attr[load_at];
    always @(posedge pix) begin
        gray1 <= f_gray; gray2 <= gray1;
        came  <= gray_bin - base;
        if (start_) place_next <= 6'd0;
        if (end6 & (count != 6'd0) & !stop) begin
            go <= !go; f_count <= count; run <= 1'b1;
            base <= base + before_; before_ <= count; came <= 6'd0;     // all of the last order had come
        end
        if (fire) begin
            word <= word + 1'b1; dx <= dx + 3'd4;
            if (word == word_last & place_next == count) run <= 1'b0;
        end
        if (load) begin
            place <= place_next[4:0]; place_next <= place_next + 1'b1;
            {word, word_last, dx, looks, sx, flipx, argb, size, odd16} <= attr_q;
        end
        if (stop) run <= 1'b0;
    end

    // ================================================================ drawing: the way of 4 pixels
    // 1 their columns   2 the words that hold them   3 the pattern buffer's answer   4, 5 a word for each   6 its byte   7 the palette's answer
    // 8 colour and alpha   8, 9, 10 what is in the buffer already   9, 10 alpha x ALPHA   11 what the ones before let through of it   12 times the colour   13 the sum
    reg  [12:1] v = 0;
    reg         v13 = 0;
    reg  [4:0]  p1, p2, p3, p4, p5, p6, p7, p8, p9, p10, p11, p12;
    reg  [15:0] lk1, lk2, lk3, lk4, lk5, lk6, lk7, lk8;
    reg         argb1, argb2, argb3, argb4, argb5, argb6, argb7, flip1, odd1;
    reg  [8:0]  layer = 0;
    wire [5:0]  far = side(size) - 1'b1;
    wire [8:0]  span = wide(size, sx);
    wire [3:0]  on_it;
    wire [23:0] col;
    reg  [3:0]  ok1, ok2, ok3, ok4, ok5, ok6, ok7;
    reg  [23:0] col1, col2, col3, col4, col5;
    // the four words of a run that begins with low: bank m of 4 has the one with m in its last two bits
    wire [5:0]  low_col = flip1 ? col1[23:18] : col1[5:0];
    wire [5:0]  low     = argb1 ? low_col : {2'd0, low_col[5:2]};
    reg  [15:0] at2;                        // for each bank: {line, upper half of the 32 bytes}
    reg  [3:0]  up3;
    wire [255:0] pat_q;
    reg  [127:0] bank4, w5, w6, w7;
    reg  [31:0] num6;
    reg  [3:0]  none7;
    assign      pal_addr = num6;
    reg  [31:0] a8;
    reg  [95:0] c8, c9, c10, c11;
    reg  [67:0] a9;                         // 17 bits each
    reg  [35:0] a10;                        // 0 .. 256
    reg  [71:0] k11;                        // 18 bits each
    wire [151:0] old8;                      // {place, coverage, colour} x 4
    reg  [35:0] full10;                     // 256 - coverage
    reg  [151:0] old9, old10, old11, old12, new13;
    reg  [215:0] m12;                       // 18 bits x 3 x 4
    reg  [35:0] u12;
    reg  [19:0] own12;
    reg  [3:0]  hit11;
    reg  [4:0]  own11;
    reg  [31:0] ss_draw = 0, ss_shown = 0;
    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : lane
            // 1
            wire [9:0]  x_ = dx + g[1:0];
            wire [5:0]  c_ = sx[1] ? x_[7:2] : sx[0] ? x_[6:1] : x_[5:0];
            assign      on_it[g] = !x_[9] & ({1'b0, x_[8:0]} < {1'b0, span}) & ({1'b0, word, g[1:0]} < pw);
            assign      col[6*g +: 6] = flipx ? far - c_ : c_;
            // 2
            wire [3:0]  at_ = low[5:2] + (g[1:0] < low[1:0]);
            always @(posedge pix) at2[4*g +: 4] <= argb1 ? at_ : {2'd0, at_[1:0]} | {3'd0, odd1};
            // 3: two block RAMs, the lower and the upper 16 bytes
            reg  [31:0] ram0 [0:255] /* synthesis syn_ramstyle = "block_ram" */;
            reg  [31:0] ram1 [0:255] /* synthesis syn_ramstyle = "block_ram" */;
            reg  [31:0] q0, q1;
`ifdef FLO64_SIM
            integer r;                      // (0 times an undefined colour would be undefined)
            initial for (r = 0; r < 256; r = r + 1) begin ram0[r] = 32'h5A5A_A5A5; ram1[r] = 32'h5A5A_A5A5; end
`endif
            always @(posedge d_clk) if (p_we) begin ram0[p_wa] <= p_d[32*g +: 32]; ram1[p_wa] <= p_d[128 + 32*g +: 32]; end
            always @(posedge pix) begin q0 <= ram0[{p2, at2[4*g+1 +: 3]}]; q1 <= ram1[{p2, at2[4*g+1 +: 3]}]; end
            // 4 .. 6
            wire [1:0]  bank_ = argb4 ? col4[6*g +: 2] : col4[6*g+2 +: 2];
            wire [7:0]  byte_ = w5[32*g + 8*col5[6*g +: 2] +: 8];
            // 8 .. 13
            wire [31:0] src   = argb7 ? w7[32*g +: 32] : pal_q[32*g +: 32];
            wire [7:0]  a9_   = a9[17*g+8 +: 8];
            wire [8:0]  k_    = k11[18*g+8 +: 9];
            always @(posedge pix) begin
                bank4[32*g +: 32] <= up3[g] ? q1 : q0;
                w5[32*g +: 32]    <= bank4[32*bank_ +: 32];
                w6[32*g +: 32]    <= w5[32*g +: 32];
                num6[8*g +: 8]    <= byte_ + lk5[7:0];
                ok6[g]            <= ok5[g] & (argb5 | (byte_ != 8'd0));
                w7[32*g +: 32]    <= w6[32*g +: 32];
                a8[8*g +: 8]      <= ok7[g] ? src[31:24] : 8'd0;
                c8[24*g +: 24]    <= src[23:0];
                a9[17*g +: 17]    <= a8[8*g +: 8] * layer;
                a10[9*g +: 9]     <= a9_ + a9_[7];
                full10[9*g +: 9]  <= 9'd256 - old9[38*g+24 +: 9];
                k11[18*g +: 18]   <= full10[9*g +: 9] * a10[9*g +: 9];
                hit11[g]          <= v[10] & (a10[9*g +: 9] != 9'd0) & (old10[38*g+24 +: 9] != 9'd0);
                m12[54*g      +: 18] <= k_ * c11[24*g      +: 8];
                m12[54*g + 18 +: 18] <= k_ * c11[24*g + 8  +: 8];
                m12[54*g + 36 +: 18] <= k_ * c11[24*g + 16 +: 8];
                u12[9*g +: 9]     <= old11[38*g+24 +: 9] + k_;
                own12[5*g +: 5]   <= (old11[38*g+24 +: 9] != 9'd0) ? old11[38*g+33 +: 5] : p11;
                new13[38*g +: 38] <= {own12[5*g +: 5], u12[9*g +: 9], old12[38*g+16 +: 8] + m12[54*g+44 +: 8],
                                      old12[38*g+8 +: 8] + m12[54*g+26 +: 8], old12[38*g +: 8] + m12[54*g+8 +: 8]};
            end
        end
    endgenerate
    always @(posedge pix) begin
        {t6, t5, t4, t3, t2, t1} <= {t5, t4, t3, t2, t1, fire};
        v   <= {v[11:1], fire}; v13 <= v[12];
        {word13, word12, word11, word10, word9, word8, word7, word6, word5, word4, word3, word2, word1}
            <= {word12, word11, word10, word9, word8, word7, word6, word5, word4, word3, word2, word1, word};
        {p12, p11, p10, p9, p8, p7, p6, p5, p4, p3, p2, p1} <= {p11, p10, p9, p8, p7, p6, p5, p4, p3, p2, p1, place};
        {lk8, lk7, lk6, lk5, lk4, lk3, lk2, lk1} <= {lk7, lk6, lk5, lk4, lk3, lk2, lk1, looks};
        {argb7, argb6, argb5, argb4, argb3, argb2, argb1} <= {argb6, argb5, argb4, argb3, argb2, argb1, argb};
        {flip1, odd1} <= {flipx, odd16};
        layer <= lk7[15:8] + lk7[15];
        ok1 <= on_it; {ok5, ok4, ok3, ok2} <= {ok4, ok3, ok2, ok1}; ok7 <= ok6;
        {col5, col4, col3, col2, col1} <= {col4, col3, col2, col1, col};
        up3 <= {at2[12], at2[8], at2[4], at2[0]};
        {c11, c10, c9} <= {c10, c9, c8};
        old9 <= old8; old10 <= old9; old11 <= old10; old12 <= old11;
        // two sprites meet: the one that is there, and this one
        for (i = 0; i < 32; i = i + 1)
            if ((hit11[0] & (old11[33 +: 5] == i)) | (hit11[1] & (old11[71 +: 5] == i)) | (hit11[2] & (old11[109 +: 5] == i))
                | (hit11[3] & (old11[147 +: 5] == i)) | ((|hit11) & (p11 == i))) ss_draw[i] <= 1'b1;
        if (start_) begin ss_shown <= ss_draw; ss_draw <= 32'd0; end
        if (wipes)  ss_draw <= 32'd0;
    end

    // ================================================================ the line buffer, and its display
    // px 11 ticks later is the address, 12 the answer, 13 the pixel: in step with i_rgb. 12: the word is cleared behind it
    reg  [11:0] vis = 0, stp = 0, lst = 0, hlf = 0;
    reg  [10:0] px_ [0:11];
    reg         wiping = 0;
    reg  [8:0]  wipe_at = 0;
    wire [8:0]  show_at = px_[10][10:2];
    wire        clear   = vis[11] & lst[11] & (!vis[10] | (stp[11] & (px_[11][1:0] == 2'd3)));
    wire [151:0] q_0, q_1;
    spritebuffer b0 (.clk(pix), .we(wiping | (draw_half ? clear & !hlf[11] : v13)), .wa(wiping ? wipe_at : draw_half ? px_[11][10:2] : word13),
        .d((wiping | draw_half) ? 152'd0 : new13), .ra(draw_half ? show_at : word7), .q(q_0));
    spritebuffer b1 (.clk(pix), .we(wiping | (draw_half ? v13 : clear & hlf[11])),  .wa(wiping ? wipe_at : draw_half ? word13 : px_[11][10:2]),
        .d((wiping | !draw_half) ? 152'd0 : new13), .ra(draw_half ? word7 : show_at), .q(q_1));
    assign      old8 = draw_half ? q_1 : q_0;
    wire [151:0] shown = hlf[11] ? q_1 : q_0;
    reg  [37:0] entry;
    reg  [23:0] c_1;
    reg  [16:0] below_r, below_g, below_b;
    reg         vis_1, hs_1, vs_1;
    wire [8:0]  through = 9'd256 - entry[32:24];
    wire        touch = i_visible & i_solid & (entry[32:24] != 9'd0);
    reg  [31:0] sb = 0;
    always @(posedge pix) begin
        vis <= {vis[10:0], visible}; stp <= {stp[10:0], px_step}; lst <= {lst[10:0], last_rep}; hlf <= {hlf[10:0], half};
        px_[0] <= px[10:0]; for (i = 1; i < 12; i = i + 1) px_[i] <= px_[i-1];
        entry <= shown[38*px_[11][1:0] +: 38];
        c_1     <= entry[23:0];
        below_r <= through * i_rgb[23:16]; below_g <= through * i_rgb[15:8]; below_b <= through * i_rgb[7:0];
        rgb     <= {c_1[23:16] + below_r[15:8], c_1[15:8] + below_g[15:8], c_1[7:0] + below_b[15:8]};
        {o_visible, vis_1} <= {vis_1, i_visible}; {o_hsync, hs_1} <= {hs_1, i_hsync}; {o_vsync, vs_1} <= {vs_1, i_vsync};
        if (start_) sb <= 32'd0;
        else if (touch) sb[entry[37:33]] <= 1'b1;
        if (wipes) begin wiping <= 1'b1; wipe_at <= 9'd0; sb <= 32'd0; end
        else if (wiping) begin wipe_at <= wipe_at + 1'b1; if (wipe_at == 9'd511) wiping <= 1'b0; end
    end

    // ================================================================ the collisions: of the line that has been shown, then of the frame
    // The list's numbers are read just ahead of the scan that writes the next ones there
    reg  [31:0] walk_s = 0, walk_b = 0;
    reg  [5:0]  walk = 6'd32;
    reg         walk_half;
    reg  [6:0]  walk_n;
    reg  [1:0]  walk_is = 0;
    reg  [1:0]  mark [0:127] /* synthesis syn_ramstyle = "distributed_ram" */;
    initial for (i = 0; i < 128; i = i + 1) mark[i] = 0;
    reg         sending = 0, turn = 0;
    reg  [6:0]  send_n = 0;
    reg  [2:0]  ca = 0;
    wire        send_now = sending & !turn & (ca[2] == c_go);
    wire [6:0]  mark_at = sending ? send_n : walk_n;
    wire [1:0]  mark_q  = mark[mark_at];
    always @(posedge pix) if (sending ? send_now : (walk_is != 2'd0)) mark[mark_at] <= sending ? 2'd0 : mark_q | walk_is;
    always @(posedge pix) begin
        if (ended_) begin
            walk <= 6'd0; walk_s <= ss_shown; walk_b <= sb; walk_half <= !draw_half;
            if (over_shown) over <= !over;
            over_shown <= 1'b0;
        end else if (!walk[5]) begin
            walk <= walk + 1'b1; walk_s <= walk_s >> 1; walk_b <= walk_b >> 1;
        end
        if (start_) over_shown <= over_draw;
        walk_n  <= number[{walk_half, walk[4:0]}];
        walk_is <= {walk_s[0], walk_b[0]} & {2{!walk[5]}};
        ca   <= {ca[1:0], c_ack};
        turn <= 1'b0;
        if (send_now) begin
            c_item <= {send_n, mark_q};
            turn   <= (mark_q != 2'd0);
            send_n <= send_n + 1'b1;
            if (send_n == 7'd127) sending <= 1'b0;
        end
        if (turn) c_go <= !c_go;
        if (wipes) begin sending <= 1'b1; send_n <= 7'd0; end
    end
endmodule

// one half of the line buffer: 4 pixels a word
module spritebuffer (
    input  wire         clk,
    input  wire         we,
    input  wire [8:0]   wa,
    input  wire [151:0] d,
    input  wire [8:0]   ra,
    output reg  [151:0] q
);
    reg [151:0] ram [0:511] /* synthesis syn_ramstyle = "block_ram" */;
    always @(posedge clk) if (we) ram[wa] <= d;
    always @(posedge clk) q <= ram[ra];
endmodule
