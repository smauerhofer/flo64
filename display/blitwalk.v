// blitwalk.v: works out what a command of the blitter touches (blitter.md, "How it is built"): the rectangle, clipped, its rows, and in each
// row the groups of pixels that are drawn at once, in the order that is right when source and destination overlap. It asks
// the DDR3 for the lines, and tells blitdraw.v step by step what to do with them when they come.
//
//   A step (st_*): pop_s, pop_d: a line comes, of the source or the destination. exec: a group is drawn into bytes lo .. hi of the line
//   to; whole: that line is complete, and goes to the DDR3. fin: the command has ended.
//   Of the source blitdraw.v has the two lines that came last, new and old. sel_lo, sel_hi: which is the lower and the upper
//   part (1: new). shift: the group's first byte in there, sbit: its first bit (EXPAND).
//
//   Three ways give the groups, one a tick: rows of rectangles, LINE's pixels, and STRETCH's pixels. They stand in g_* until the
//   lines they need have been asked for.
module blitwalk (
    input  wire         clk,
    input  wire         kill,               // a reset, or ABORT
    // ---- the command: start = 1 for a tick; it stands until its last step
    input  wire         start,
    output reg          error,
    input  wire [3:0]   op,
    input  wire [1:0]   fmt,
    input  wire         clip,
    input  wire [31:0]  dbase, dstride, sbase, sstride,
    input  wire [15:0]  dx, dy, sx, sy, x2, y2, cx0, cy0, cx1, cy1,
    input  wire [11:0]  w, h, sw, sh,
    input  wire [7:0]   thick,
    // ---- the write-through region
    input  wire [29:12] wt_base, wt_mask,
    input  wire         wt_on,
    // ---- the lines asked for
    output wire         ask,
    output wire [29:5]  ask_addr,
    input  wire         ask_ok,             // there is room
    // ---- the steps
    output wire         st,
    input  wire         st_ok,
    output wire         pop_s, pop_d, exec, whole, fin, sel_lo, sel_hi,
    output wire [4:0]   shift, lo, hi,
    output wire [2:0]   sbit,
    output wire [1:0]   pos,
    output wire [29:5]  to
);
    localparam [3:0] FILL = 0, COPY = 1, COPYKEY = 2, BLEND = 3, FILLBLEND = 4, ROP = 5, EXPAND = 6, LINE = 7, FRAME = 8, STRETCH = 9;
    // ---- what kind of command: from registers that stand
    reg         has_s, has_d, blend, expand, stretch, frame, slant, turns, bad;
    reg  [1:0]  sfmt;                       // the source's pixels, 1 << sfmt bytes
    reg  [31:0] db, ds, sb, ss;             // the bases and strides, at whole pixels

    localparam [4:0] IDLE = 0, KIND = 1, RECT = 2, CLIP = 3, CUT = 4, SOURCE = 5, DIV0 = 6, DIV1 = 7, DIV2 = 8, DIV = 9, MUL = 10, ROW0 = 11, ROW1 = 12, ROW = 13,
                     PIX0 = 14, PIX = 15, LINE0 = 16, LINE1 = 17, LINE2 = 18, ENDS = 19;
    reg  [4:0]  state = IDLE;
    reg  [3:0]  k;                          // MUL's ticks
    reg  [1:0]  part;                       // FRAME: top, bottom, left, right

    // ================================================================ the rectangle, both ends included
    wire signed [17:0] dx_ = {{2{dx[15]}}, dx}, dy_ = {{2{dy[15]}}, dy}, x2_ = {{2{x2[15]}}, x2}, y2_ = {{2{y2[15]}}, y2};
    wire signed [17:0] cx0_ = {{2{cx0[15]}}, cx0}, cy0_ = {{2{cy0[15]}}, cy0}, cx1_ = {{2{cx1[15]}}, cx1}, cy1_ = {{2{cy1[15]}}, cy1};
    reg  signed [17:0] ex, ey;              // DST_X + W - 1, DST_Y + H - 1
    reg  signed [17:0] x0, x1, y0, y1;
    reg                thin;                // FRAME: there is something inside
    reg  [16:0]        ox, oy;              // how much is cut off at the left and above
    reg  [16:0]        cols, rows;          // how many, - 1
    reg  signed [17:0] px, py;              // the source's first pixel
    wire [17:0]        t_1 = {10'd0, thick} - 18'd1;

    // ================================================================ one multiplier, one divider
    reg  signed [17:0] ma;
    reg  signed [31:0] mb;
    reg         [31:0] p;
    wire signed [49:0] m = ma * mb;
    always @(posedge clk) p <= m[31:0];
    // the divider: 26 bits by 13, a bit a tick. STRETCH: which source pixel is at the destination's pixel i: (2 i + 1) SW / 2 W
    reg  [1:0]  which;                      // 0, 1: X's step, X's start; 2, 3: Y's
    reg  [25:0] num;
    reg  [12:0] den, rem;
    reg  [4:0]  todo;
    wire [13:0] rem_1 = {rem, num[25]}, rem_2 = rem_1 - {1'b0, den};
    reg  [11:0] qx, qy;                     // the steps: so many source pixels, and
    reg  [12:0] fx, fy, rx0, rx, ry;        // so much more; what has come together
    wire [12:0] w2 = {w, 1'b0}, h2 = {h, 1'b0};
    wire [13:0] rx_1 = rx + fx, rx_2 = rx_1 - {1'b0, w2}, ry_1 = ry + fy, ry_2 = ry_1 - {1'b0, h2};

    // ================================================================ a row
    reg  [31:0] da, sa;                     // the row's first pixel, in the destination and in the source
    reg  [2:0]  sbit0;
    reg  [31:0] dspan, sspan, ss_1;         // MUL: from the first row to the last; STRETCH: sspan is a step of the source, ss_1 one row more
    reg         back;                       // from the last row up, each from the right
    reg  [20:0] dlen;                       // the row's bytes - 1, the source's bits - 1
    reg  [21:0] slen;
    reg  [31:0] dend;
    reg  [34:0] send_;
    reg  [31:5] below, above;               // the lines beside the row's source: not wanted
    reg  [31:0] g;                          // the group's first byte
    reg  [34:0] win;                        // the source's bit for it
    reg  [31:0] dp, sp;                     // STRETCH, LINE: the pixel
    reg  [16:0] left;
    reg  [16:0] left_rows;
    wire [4:0]  gmask = !blend ? 5'd31 : fmt[1] ? 5'd15 : 5'd7;             // a group's bytes - 1
    wire [8:0]  wbits = expand ? (9'd32 >> fmt) : blend ? 9'd128 : 9'd256;  // the source's bits for a group
    wire [4:0]  off   = da[4:0] & gmask;                                    // how far inside its group the row begins
    wire [8:0]  off_s = expand ? {4'd0, off >> fmt} : (blend & !fmt[1]) ? {off, 4'd0} : {1'b0, off, 3'd0};
    wire [4:0]  off_e = dend[4:0] & gmask;
    wire [34:0] win_e = win + wbits - 1'b1;
    wire        g_first = ((g ^ da) & {27'h7FFFFFF, ~gmask}) == 32'd0;
    wire        g_last  = ((g ^ dend) & {27'h7FFFFFF, ~gmask}) == 32'd0;
    wire        l_first = g_first | (g[4:0] == 5'd0);                       // the first, the last of its line
    wire        l_last  = g_last  | ((g[4:0] | gmask) == 5'd31);
    wire        row_end = back ? g_first : g_last;
    wire [31:0] bpp    = 32'd1 << fmt;

    // ---- LINE (Bresenham)
    reg  signed [17:0] lx, ly;
    reg  [16:0] ldx, ldy;
    reg         neg_x, neg_y;
    reg  signed [18:0] err;
    reg  signed [18:0] e_x, e_y, e_xy;      // what a step in x, in y, in both adds to err
    reg  [31:0] a_x, a_y, a_xy;             // and to the address
    wire signed [19:0] err2 = {err, 1'b0};
    wire        go_x = (err2 > $signed({e_x[18], e_x})), go_y = (err2 < $signed({e_y[18], e_y}));
    wire        inside_ = !clip | ((lx >= cx0_) & (lx <= cx1_) & (ly >= cy0_) & (ly <= cy1_));
    reg         held;                       // a pixel that waits for the next one, to know if its line is complete
    reg  [31:0] h_at;

    // ================================================================ the group that is ready
    reg         gv = 0;
    reg  [31:5] g_to, g_lo, g_hi;
    reg  [4:0]  g_a, g_b;                   // the bytes from, to
    reg         g_whole, g_need_d, g_need_lo, g_need_hi;
    reg  [7:0]  g_shift;
    reg  [1:0]  g_pos;
    // ---- the source's lines that blitdraw.v will have
    reg         nv, ov, d_here;
    reg  [31:5] n_at, o_at;
    function in_region(input [31:5] a, input [29:12] b, input [29:12] m);
        in_region = (a[31:30] == 2'd0) & (((a[29:12] ^ b) & m) == 18'd0);
    endfunction
    wire        n_lo = nv & (n_at == g_lo), n_hi = nv & (n_at == g_hi);
    wire        no_lo = g_need_lo & !n_lo & !(ov & (o_at == g_lo));
    wire        no_hi = g_need_hi & !n_hi & !(ov & (o_at == g_hi));
    wire        wrong = !wt_on | !in_region(g_to, wt_base, wt_mask) | (g_need_lo & !in_region(g_lo, wt_base, wt_mask))
                        | (g_need_hi & !in_region(g_hi, wt_base, wt_mask));
    wire        no_d  = g_need_d & !d_here;
    wire        want  = no_d | no_lo | no_hi;
    wire        end_  = (state == ENDS) & !gv;
    wire        go    = gv & !wrong & st_ok & (!want | ask_ok) & !kill;
    assign      ask      = go & want;
    assign      ask_addr = no_d ? g_to[29:5] : no_lo ? g_lo[29:5] : g_hi[29:5];
    assign      st       = go | (end_ & st_ok & !kill);
    assign      fin      = !gv;
    assign      pop_d    = gv & no_d;
    assign      pop_s    = gv & !no_d & (no_lo | no_hi);
    // a line comes and pushes out old, where the other half is: that one must come again first
    wire        lost  = no_lo ? (g_need_hi & !n_hi) : (no_hi & g_need_lo & !n_lo);
    assign      exec     = gv & !no_d & !lost;
    assign      sel_lo   = pop_s ? no_lo : n_lo;
    assign      sel_hi   = !g_need_hi ? sel_lo : pop_s ? no_hi : n_hi;
    assign      whole    = g_whole;
    assign      {shift, sbit} = g_shift;
    assign      {lo, hi, pos, to} = {g_a, g_b, g_pos, g_to[29:5]};
    wire        g_free   = !gv | (go & exec);

    always @(posedge clk) begin
        error <= 1'b0;
        // ---- the group goes
        if (go) begin
            if (no_d) d_here <= 1'b1;
            if (exec) begin gv <= 1'b0; if (g_whole) d_here <= 1'b0; end
            if (pop_s) begin nv <= 1'b1; n_at <= no_lo ? g_lo : g_hi; ov <= nv; o_at <= n_at; end
        end
        case (state)
            IDLE:   begin
                        part <= 2'd0; nv <= 1'b0; ov <= 1'b0; d_here <= 1'b0; held <= 1'b0; gv <= 1'b0;
                        has_s   <= (op == COPY) | (op == COPYKEY) | (op == BLEND) | (op == ROP) | (op == EXPAND) | (op == STRETCH);
                        has_d   <= (op == BLEND) | (op == FILLBLEND) | (op == ROP);
                        blend   <= (op == BLEND) | (op == FILLBLEND);
                        expand  <= (op == EXPAND);
                        stretch <= (op == STRETCH);
                        frame   <= (op == FRAME);
                        slant   <= (op == LINE) & (dx != x2) & (dy != y2);
                        turns   <= (op == COPY) | (op == COPYKEY) | (op == ROP) | ((op == BLEND) & fmt[1]);
                        bad     <= (op > STRETCH) | (fmt == 2'd3) | (((op == BLEND) | (op == FILLBLEND)) & (fmt == 2'd0));
                        sfmt    <= (op == BLEND) ? 2'd2 : fmt;
                        db <= dbase   & ~{30'd0, fmt[1], |fmt};
                        ds <= dstride & ~{30'd0, fmt[1], |fmt};
                        sb <= sbase   & ~((op == EXPAND) ? 32'd0 : (op == BLEND) ? 32'd3 : {30'd0, fmt[1], |fmt});
                        ss <= sstride & ~((op == EXPAND) ? 32'd0 : (op == BLEND) ? 32'd3 : {30'd0, fmt[1], |fmt});
                        ex <= dx_ + $signed({6'd0, w}) - 18'sd1;
                        ey <= dy_ + $signed({6'd0, h}) - 18'sd1;
                        thin <= ({1'b0, thick, 1'b0} < w) & ({1'b0, thick, 1'b0} < h);
                        if (start) state <= KIND;
                    end
            KIND:   begin
                        state <= slant ? LINE0 : RECT;
                        if (bad) begin error <= 1'b1; state <= ENDS; end
                        else if (((op != LINE) & ((w == 12'd0) | (h == 12'd0))) | (frame & (thick == 8'd0)) | (stretch & ((sw == 12'd0) | (sh == 12'd0)))) state <= ENDS;
                    end
            // ================================================ the rectangle: FRAME has four, or one if nothing is inside
            RECT:   begin
                        x0 <= dx_; x1 <= ex; y0 <= dy_; y1 <= ey;
                        if (op == LINE) begin
                            x0 <= (dx_ < x2_) ? dx_ : x2_; x1 <= (dx_ < x2_) ? x2_ : dx_;
                            y0 <= (dy_ < y2_) ? dy_ : y2_; y1 <= (dy_ < y2_) ? y2_ : dy_;
                        end else if (frame & thin) begin
                            if (part == 2'd0) y1 <= dy_ + t_1;
                            if (part == 2'd1) y0 <= ey - t_1;
                            if (part[1]) begin y0 <= dy_ + {10'd0, thick}; y1 <= ey - {10'd0, thick}; end
                            if (part == 2'd2) x1 <= dx_ + t_1;
                            if (part == 2'd3) x0 <= ex - t_1;
                        end
                        state <= CLIP;
                    end
            CLIP:   begin
                        if (clip) begin
                            if (x0 < cx0_) x0 <= cx0_;
                            if (y0 < cy0_) y0 <= cy0_;
                            if (x1 > cx1_) x1 <= cx1_;
                            if (y1 > cy1_) y1 <= cy1_;
                        end
                        state <= CUT;
                    end
            CUT:    begin
                        ox <= x0 - dx_; oy <= y0 - dy_; cols <= x1 - x0; rows <= y1 - y0;
                        k <= 4'd0;
                        state <= SOURCE;
                        if ((x0 > x1) | (y0 > y1)) begin
                            part <= part + 1'b1;
                            state <= (frame & thin & (part != 2'd3)) ? RECT : ENDS;
                        end
                    end
            SOURCE: begin
                        px <= $signed({{2{sx[15]}}, sx}) + $signed({1'b0, ox});
                        py <= $signed({{2{sy[15]}}, sy}) + $signed({1'b0, oy});
                        which <= 2'd0;
                        state <= stretch ? DIV0 : MUL;
                    end
            // ================================================ STRETCH: where it begins in the source, and the steps
            DIV0:   begin
                        ma <= which[1] ? {oy, 1'b1} : {ox, 1'b1};
                        mb <= which[1] ? {20'd0, sh} : {20'd0, sw};
                        state <= DIV1;
                    end
            DIV1:   state <= DIV2;
            DIV2:   begin
                        num <= which[0] ? p[25:0] : which[1] ? {13'd0, sh, 1'b0} : {13'd0, sw, 1'b0};
                        den <= which[1] ? h2 : w2;
                        rem <= 13'd0; todo <= 5'd25;
                        state <= DIV;
                    end
            DIV:    begin
                        num  <= {num[24:0], !rem_2[13]};
                        rem  <= rem_2[13] ? rem_1[12:0] : rem_2[12:0];
                        todo <= todo - 1'b1;
                        if (todo == 5'd31) begin        // (num, rem: ready)
                            case (which)
                                2'd0: begin qx <= num[11:0]; fx <= rem; end
                                2'd1: begin px <= $signed({{2{sx[15]}}, sx}) + $signed({6'd0, num[11:0]}); rx0 <= rem; end
                                2'd2: begin qy <= num[11:0]; fy <= rem; end
                                default: begin py <= $signed({{2{sy[15]}}, sy}) + $signed({6'd0, num[11:0]}); ry <= rem; end
                            endcase
                            which <= which + 1'b1;
                            state <= (which == 2'd3) ? MUL : DIV0;
                        end
                    end
            // ================================================ the addresses. p is there two ticks after ma and mb
            MUL:    begin
                        k <= k + 1'b1;
                        case (k)
                            4'd0: begin ma <= y0; mb <= ds; end
                            4'd1: begin ma <= py; mb <= ss; end
                            4'd2: begin ma <= {1'b0, rows}; mb <= ds; da <= db + p; end
                            4'd3: begin ma <= stretch ? {6'd0, qy} : {1'b0, rows}; mb <= ss; sa <= sb + p; end
                            4'd4: begin dspan <= p; da <= da + ({{14{x0[17]}}, x0} << fmt); sa <= sa + (expand ? {{17{px[17]}}, px[17:3]} : ({{14{px[17]}}, px} << sfmt));
                                        sbit0 <= expand ? px[2:0] : 3'd0; end
                            4'd5: begin sspan <= p; back <= turns & (sa < da);
                                        dlen <= ({4'd0, cols} + 1'b1 << fmt) - 1'b1;
                                        slen <= expand ? {5'd0, cols} : ({5'd0, cols} + 1'b1 << ({1'b0, sfmt} + 3'd3)) - 1'b1; end
                            4'd6: begin
                                        ss_1 <= sspan + ss;
                                        if (back) begin da <= da + dspan; sa <= sa + sspan; ds <= -ds; ss <= -ss; end
                                        left_rows <= rows;
                                        state <= slant ? LINE1 : stretch ? PIX0 : ROW0;
                                  end
                            default: ;
                        endcase
                    end
            // ================================================ rows, by groups
            ROW0:   begin
                        dend  <= da + dlen;
                        send_ <= {sa, sbit0} + slen;
                        state <= ROW1;
                    end
            ROW1:   begin
                        below <= sa[31:5] - 1'b1; above <= send_[34:8] + 1'b1;
                        g     <= back ? {dend[31:5], dend[4:0] & ~gmask} : {da[31:5], da[4:0] & ~gmask};
                        win   <= back ? send_ - {off_e, 3'b111} : {sa, sbit0} - off_s;
                        state <= ROW;
                    end
            ROW:    if (g_free) begin
                        gv <= 1'b1;
                        g_to <= g[31:5]; g_pos <= g[4:3];
                        g_a <= g_first ? da[4:0] : g[4:0];
                        g_b <= g_last ? dend[4:0] : (g[4:0] | gmask);
                        g_whole   <= back ? l_first : l_last;
                        g_need_d  <= has_d;
                        g_lo <= win[34:8]; g_hi <= win_e[34:8]; g_shift <= win[7:0];
                        g_need_lo <= has_s & (win[34:8] != below);
                        g_need_hi <= has_s & (win_e[34:8] != above) & (win_e[34:8] != win[34:8]);
                        g   <= back ? g - gmask - 1'b1 : g + gmask + 1'b1;
                        win <= back ? win - wbits : win + wbits;
                        if (row_end) begin
                            da <= da + ds; sa <= sa + ss;
                            left_rows <= left_rows - 1'b1;
                            state <= ROW0;
                            if (left_rows == 17'd0) begin
                                part  <= part + 1'b1;
                                state <= (frame & thin & (part != 2'd3)) ? RECT : ENDS;
                            end
                        end
                    end
            // ================================================ STRETCH: pixel by pixel
            PIX0:   begin
                        dp <= da; sp <= sa; rx <= rx0; left <= cols;
                        state <= PIX;
                    end
            PIX:    if (g_free) begin
                        gv <= 1'b1;
                        g_to <= dp[31:5]; g_a <= dp[4:0]; g_b <= dp[4:0] + bpp[4:0] - 1'b1;
                        g_whole <= (left == 17'd0) | (({dp[4:0]} | (bpp[4:0] - 1'b1)) == 5'd31);
                        g_need_d <= 1'b0; g_need_lo <= 1'b1; g_need_hi <= 1'b0;
                        g_lo <= sp[31:5]; g_hi <= sp[31:5]; g_shift <= {sp[4:0] - dp[4:0], 3'd0};
                        dp <= dp + bpp;
                        rx <= rx_2[13] ? rx_1[12:0] : rx_2[12:0];
                        sp <= sp + ({20'd0, qx} + !rx_2[13] << fmt);
                        left <= left - 1'b1;
                        if (left == 17'd0) begin
                            da <= da + ds;
                            ry <= ry_2[13] ? ry_1[12:0] : ry_2[12:0];
                            sa <= sa + (ry_2[13] ? sspan : ss_1);
                            left_rows <= left_rows - 1'b1;
                            state <= (left_rows == 17'd0) ? ENDS : PIX0;
                        end
                    end
            // ================================================ LINE, neither flat nor upright
            LINE0:  begin
                        neg_x <= (x2_ < dx_); neg_y <= (y2_ < dy_);
                        ldx <= (x2_ < dx_) ? dx_ - x2_ : x2_ - dx_;
                        ldy <= (y2_ < dy_) ? dy_ - y2_ : y2_ - dy_;
                        x0 <= dx_; y0 <= dy_; k <= 4'd0;
                        state <= MUL;
                    end
            LINE1:  begin
                        dp <= da; lx <= x0; ly <= y0;
                        err <= $signed({2'd0, ldx}) - $signed({2'd0, ldy});
                        e_x <= -$signed({2'd0, ldy}); e_y <= {2'd0, ldx}; e_xy <= $signed({2'd0, ldx}) - $signed({2'd0, ldy});
                        a_x <= neg_x ? -bpp : bpp; a_y <= neg_y ? -ds : ds;
                        a_xy <= (neg_x ? -bpp : bpp) + (neg_y ? -ds : ds);
                        left <= (ldx > ldy) ? ldx : ldy;
                        state <= LINE2;
                    end
            LINE2:  if (g_free) begin
                        g_to <= h_at[31:5]; g_a <= h_at[4:0]; g_b <= h_at[4:0] + bpp[4:0] - 1'b1;
                        g_need_d <= 1'b0; g_need_lo <= 1'b0; g_need_hi <= 1'b0;
                        if (left[16] & (&left)) begin               // behind the last pixel (a line has at most 65,536)
                            gv <= held; g_whole <= 1'b1; held <= 1'b0;
                            state <= ENDS;
                        end else begin
                            if (inside_) begin
                                gv <= held; g_whole <= (dp[31:5] != h_at[31:5]);
                                held <= 1'b1; h_at <= dp;
                            end
                            err <= err + ((go_x & go_y) ? e_xy : go_x ? e_x : e_y);
                            dp  <= dp  + ((go_x & go_y) ? a_xy : go_x ? a_x : a_y);
                            if (go_x) lx <= neg_x ? lx - 18'sd1 : lx + 18'sd1;
                            if (go_y) ly <= neg_y ? ly - 18'sd1 : ly + 18'sd1;
                            left <= left - 1'b1;
                        end
                    end
            default: if (st & fin) state <= IDLE;                                     // ENDS
        endcase
        // ---- a line outside the region: the command stops there
        if (gv & wrong) begin gv <= 1'b0; error <= 1'b1; held <= 1'b0; state <= ENDS; end
        if (kill) begin state <= IDLE; gv <= 1'b0; error <= 1'b0; end
    end
endmodule
