// text.v: the text layer (video.md, "The text layer"), on the pixel clock: which row of cells comes next, its fetch, and the way from the
// cells through the fonts to the colours. One pixel a tick, 8 ticks behind the raster. It also counts the picture's lines and pixels (SCALE),
// and says which line the graphics (gfx.v) are to fetch, and which one the sprites (sprites.v) are to draw.
//
//   While row n is shown out of one half of the line buffer, row n + 1 is read from the DDR3 into the other. Row 0 is read in the blank.
//   In the buffer a row begins with the line of 32 bytes that holds its first cell. Where the virtual area wraps round, a new line begins.
module text (
    input  wire         pix,
    input  wire         reset,
    // ---- the registers: a register a tick
    input  wire         w,
    input  wire [5:0]   w_reg,              // its offset / 4
    input  wire [31:0]  w_data,
    output reg          hidden,             // TXT_BLINK bit 8
    output reg          late,               // turns over when a row was not there in time
    // ---- the raster
    input  wire [11:0]  x,
    input  wire         visible, hsync, vsync,
    input  wire         y_visible, y_last,
    input  wire [11:0]  width,
    // ---- for the graphics
    output reg  [11:0]  px, py,             // the pixel of the picture
    output wire         px_step,
    output reg          enter,
    input  wire [11:0]  g_left,             // their viewport's columns
    input  wire [12:0]  g_right,
    input  wire [1:0]   any,                // a cell of the row in this half of the buffer has the flag GFX
    output reg          g_want,             // line g_line is to be fetched; g_seen: something of it can be seen
    output reg  [11:0]  g_line,
    output reg          g_seen,
    // ---- for the sprites, in the first ticks of the blank
    output wire         last_rep,           // the last output line of py
    output reg          s_ended,            // a visible line is over
    output reg          s_starts,           // line s_line is to be drawn, and the one drawn before is shown now
    output reg  [11:0]  s_line,
    output reg          s_wipes,            // in the blank: nothing is on its way any more
    // ---- the fetch (videofetch.v)
    output reg          go,
    output reg  [29:5]  f_addr,
    output reg  [6:0]   f_lines,
    output reg  [6:0]   f_place,
    input  wire         done,               // from the other clock
    // ---- the block RAMs, answers a tick later
    output wire [6:0]   b_addr,
    input  wire [255:0] b_q,
    output reg  [12:0]  font_addr,          // words of four rows
    input  wire [31:0]  font_q,
    output reg  [7:0]   pal_addr,
    // ---- a pixel, in step with the palette's answer
    output reg  [23:0]  back,               // BACK
    output reg          o_in, o_gfx, o_front, o_ink,
    output wire         o_visible, o_hsync, o_vsync
);
    // ================================================================ the registers
    initial begin back = 0; px = 0; py = 0; enter = 0; g_want = 0; end
    reg  [1:0]  scale = 0;
    reg         on = 0, tall = 0;
    reg  [29:5] base;
    reg  [20:5] stride;
    reg  [15:0] vw = 0, vh = 0, sx = 0, sy = 0;
    reg  [11:0] vx = 0, vy = 0, w_ = 0, h_ = 0;
    reg  [7:0]  top = 0, rows = 0, offset = 0, rate = 0;
    reg  [12:0] x_end = 0, y_end = 0;
    always @(posedge pix) begin
        if (w)
            case (w_reg)
                6'd1:  scale        <= w_data[5:4];
                6'd5:  back         <= w_data[23:0];
                6'd16: {tall, on}   <= w_data[1:0];
                6'd17: base         <= w_data[29:5];
                6'd18: stride       <= w_data[20:5];
                6'd19: {vh, vw}     <= w_data;
                6'd20: {sy, sx}     <= w_data;
                6'd21: {vy, vx}     <= {w_data[27:16], w_data[11:0]};
                6'd22: {h_, w_}     <= {w_data[27:16], w_data[11:0]};
                6'd23: {offset, rows, top} <= w_data[23:0];
                6'd24: rate         <= w_data[7:0];
                default: ;
            endcase
        x_end <= vx + w_;
        y_end <= vy + h_;
    end

    // ================================================================ the lines of the picture
    // eol: the first tick of the blank. All that belongs to a line changes then, for the next one
    reg         eol = 0, line_on = 0, last_on = 0, started = 0, half = 0, next_line = 0;
    reg  [1:0]  py_rep = 0;
    reg  [2:0]  vlines = 0;                 // lines of the blank, up to 7
    reg  [3:0]  fine = 0;                   // the line within the cell
    reg  [8:0]  s = 0;                      // the row of the screen
    wire [3:0]  fine0 = tall ? sy[3:0] : {1'b0, sy[2:0]};
    wire        fine_end = (fine[2:0] == 3'd7) & (fine[3] | !tall);
    reg         want = 0, want_half = 0;    // a row to be fetched
    reg         owed = 0, owed_half = 0;    // it is fetched when the next line begins: what the copper writes in the blank before it counts
    reg  [8:0]  owed_s = 0;
    reg  [8:0]  want_s = 0;
    reg         busy = 0;
    localparam IDLE = 0, WINDOW = 1, ROUND = 2, WRAP = 3, MULTIPLY = 4, ADD = 5, PART = 6, SEND = 7, WAITING = 8;
    reg  [3:0]  step = IDLE;
    wire        accept = (step == IDLE) & want;
    initial begin hidden = 0; late = 0; go = 0; end
    reg  [7:0]  blink = 0;
    always @(posedge pix) begin
        eol       <= (x == width - 12'd1) & !reset;
        next_line <= 1'b0;
        enter     <= eol;
        if (accept) want <= 1'b0;
        if (eol) begin
            if (!y_visible) begin
                py <= 12'd0; py_rep <= 2'd0; started <= 1'b0; owed <= 1'b0;
                fine <= fine0; s <= 9'd0; half <= 1'b0;
                if (vlines != 3'd7) vlines <= vlines + 1'b1;
                if (vlines == 3'd0) begin                       // a new frame: BLINK and FLASH
                    if (rate == 8'd0)              begin hidden <= 1'b0;    blink <= 8'd0; end
                    else if (blink >= rate - 8'd1) begin hidden <= !hidden; blink <= 8'd0; end
                    else blink <= blink + 1'b1;
                end
                if (vlines == 3'd2) begin want <= on; want_s <= 9'd0; want_half <= 1'b0; end
            end else begin
                vlines <= 3'd0;
                py_rep <= (py_rep == scale) ? 2'd0 : py_rep + 1'b1;
                if (py_rep == scale) begin py <= py + 1'b1; next_line <= line_on; end
            end
        end
        line_on <= on & (py >= vy) & ({1'b0, py} < y_end);
        last_on <= visible & line_on;
        if (next_line) begin                                    // a line of the text is done
            fine <= (fine[2:0] == 3'd7) ? {!fine[3] & tall, 3'd0} : fine + 1'b1;
            if (fine_end) begin
                s <= s + 1'b1; half <= !half;
                owed <= 1'b1; owed_s <= s + 9'd2; owed_half <= half;
            end
        end
        if (owed & visible) begin
            owed <= 1'b0; want <= 1'b1; want_s <= owed_s; want_half <= owed_half;
            if (want | busy) late <= !late;
        end
        if (last_on & !started) begin                           // the first line of the text begins
            started <= 1'b1;
            want <= 1'b1; want_s <= 9'd1; want_half <= 1'b1;
            if (want | busy) late <= !late;
        end
        if (reset) begin want <= 1'b0; vlines <= 3'd0; end
    end

    // ================================================================ the graphics' next line
    // While a line of the picture begins, the next one is fetched; line 0 in the blank, when the text's row 0 is there. If plain text is over all of it,
    // it cannot be seen
    reg         f_half;
    reg         vis_was = 0, g1 = 0, g2 = 0, g3 = 0, n_half = 0, covered = 0, flagged = 0;
    always @(posedge pix) begin
        vis_was <= visible;
        g1      <= 1'b0;
        if (visible & !vis_was & (py_rep == 2'd0)) begin
            g1 <= 1'b1; g_line <= py + 1'b1; n_half <= half ^ (line_on & fine_end);
        end
        if (eol & !y_visible & (vlines == 3'd6)) begin
            g1 <= 1'b1; g_line <= 12'd0;     n_half <= 1'b0;
        end
        g2      <= g1;
        g3      <= g2;                                          // (a fetch that this line begins is in want by now)
        covered <= on & (g_line >= vy) & ({1'b0, g_line} < y_end) & (vx <= g_left) & (x_end >= g_right);
        flagged <= any[n_half] | (want & (want_half == n_half)) | (busy & (f_half == n_half));      // not here yet: perhaps
        g_want  <= g3 & !reset;
        g_seen  <= !covered | flagged;
    end

    // ================================================================ the sprites' next line
    // It is drawn while the one before it is shown; line 0 in the blank, line 1 during line 0
    initial begin s_ended = 0; s_starts = 0; s_wipes = 0; end
    assign      last_rep = (py_rep == scale);
    always @(posedge pix) begin
        s_ended  <= eol & y_visible & !reset;
        s_starts <= eol & !reset & (y_visible ? last_rep : (vlines == 3'd6) | y_last);
        s_line   <= y_visible ? py + 2'd2 : {11'd0, y_last};
        s_wipes  <= eol & !y_visible & !reset & (vlines == 3'd2);
    end

    // ================================================================ fetching a row
    // One step a tick; what "goes round" is taken away as often as it takes: a line has more than 600 ticks
    reg  [16:0] v;                          // the row: of the band, of the screen, of the virtual area
    reg  [15:0] c;                          // the column
    reg  [2:0]  c0;                         // the first cell's place in its line of 32 bytes
    reg  [15:0] c_first = 0, vw_f = 0;      // of the row fetched; _s: of the row shown (the copper may change them from row to row)
    reg  [2:0]  sub_f0 = 0, sub_s = 0;
    reg  [15:0] c_s = 0, vw_s = 0;
    reg         enter2 = 0;
    reg  [31:0] product;
    reg  [29:5] row_addr;
    reg  [9:0]  need;                       // cells still to come
    reg  [6:0]  place;
    reg  [2:0]  d = 0;
    wire [16:0] v_left = v - {1'b0, vh};
    wire [15:0] c_left = c - vw;
    wire [15:0] to_end = vw - c;
    reg  [9:0]  part;
    wire [10:0] part_lines = ({1'b0, part} + c[2:0] + 11'd7) >> 3;
    reg  [8:0]  f_s;
    wire [8:0]  in_band = f_s - {1'b0, top};
    always @(posedge pix) begin
        d <= {d[1:0], done};
        case (step)
            IDLE: if (want) begin
                busy <= 1'b1; f_s <= want_s; f_half <= want_half; step <= WINDOW;
            end
            WINDOW: begin
                v    <= (rows != 0 & f_s >= top & in_band < rows) ? {8'd0, in_band} + offset : {8'd0, f_s};
                c    <= sx >> 3;
                step <= (rows != 0 & f_s >= top & in_band < rows) ? ROUND : WRAP;
                place <= 7'd0;
                need <= ({1'b0, w_} + sx[2:0] + 13'd7) >> 3;
                part <= 10'd0;                                  // (here: the start line is not added yet)
            end
            ROUND: if (v >= rows) v <= v - rows; else begin v <= v + top; step <= WRAP; end
            WRAP: begin
                // the first tick adds the lines scrolled away, then both go round
                if (part == 10'd0) begin v <= v + (tall ? sy[15:4] : sy[15:3]); part <= 10'd1; end
                else begin
                    if (v >= vh) v <= v_left;
                    if (c >= vw) c <= c_left;
                    if (v < vh & c < vw) step <= MULTIPLY;
                end
                if (vw == 0 | vh == 0 | need == 0) begin busy <= 1'b0; step <= IDLE; end
            end
            MULTIPLY: begin c_first <= c; sub_f0 <= sx[2:0]; vw_f <= vw; product <= v[15:0] * stride; step <= ADD; end
            ADD: begin row_addr <= base + product[24:0]; step <= PART; end
            PART: begin part <= (to_end < {6'd0, need}) ? to_end[9:0] : need; step <= SEND; end
            SEND: begin
                f_addr  <= row_addr + c[15:3];
                f_place <= {f_half, place[5:0]};
                f_lines <= (place + part_lines > 11'd64) ? 7'd64 - place : part_lines[6:0];
                need    <= (place + part_lines >= 11'd64) ? 10'd0 : need - part;
                place   <= place + part_lines[6:0];
                c       <= 16'd0;
                go      <= !go;
                step    <= WAITING;
            end
            WAITING: if (d[2] == go) begin
                step <= (need == 10'd0) ? IDLE : PART;
                if (need == 10'd0) busy <= 1'b0;
            end
            default: step <= IDLE;
        endcase
    end

    // ================================================================ the way of a pixel
    // 0: px, the pixel of the picture     1: the cell's place, from counters    2: the buffer's answer   3: the cell   f: the fonts' address (they are far away)
    // 4: their answer   5: the row of the character   6: the colour's number   7: the palette's answer
    reg  [1:0]  px_rep = 0;
    reg         in1 = 0, step1 = 0;
    reg  [2:0]  sub1 = 0;
    reg  [8:0]  pos1 = 0;                   // the cell's place in the row's half of the buffer
    reg  [15:0] col1 = 0;
    reg  [2:0]  sub2, sub3, sub4, sub5, bank2;
    reg         in2, in3, in4, in5, in6;
    reg         gfx6, front6, ink6;
    reg  [31:0] cell3, cell4, cell5;
    reg  [7:0]  bits5;
    reg  [3:0]  fine1, fine2, fine3;      // the line within the cell goes with its pixels
    reg  [1:0]  fine4;                      // which byte of the font's word
    assign      b_addr    = {half, pos1[8:3]};
    reg  [2:0]  sub_f;
    reg         in_f;
    reg  [31:0] cell_f;
    reg  [3:0]  fine_f;
    wire        shape = bits5[~sub5] & !(cell5[15] & hidden);
    wire        ink   = shape ^ (cell5[14] & !hidden);
    assign      px_step = (px_rep == scale);
    always @(posedge pix) begin
        if (visible) begin
            px_rep <= (px_rep == scale) ? 2'd0 : px_rep + 1'b1;
            if (px_rep == scale) px <= px + 1'b1;
        end else begin px <= 12'd0; px_rep <= 2'd0; end
        in1   <= visible & line_on & (px >= vx) & ({1'b0, px} < x_end);
        step1 <= (px_rep == scale);
        enter2 <= enter;
        if (enter & (!started | (next_line & fine_end))) begin sub_s <= sub_f0; c_s <= c_first; vw_s <= vw_f; end    // a new row
        if (enter2) begin sub1 <= sub_s; col1 <= c_s; pos1 <= {6'd0, c_s[2:0]}; end
        else if (in1 & step1) begin
            sub1 <= sub1 + 1'b1;
            if (sub1 == 3'd7) begin
                if (col1 == vw_s - 16'd1) begin col1 <= 16'd0; pos1 <= {pos1[8:3] + 1'b1, 3'd0}; end
                else                    begin col1 <= col1 + 1'b1; pos1 <= pos1 + 1'b1; end
            end
        end
        {sub2, bank2, in2} <= {sub1, pos1[2:0], in1};
        {fine1, fine2, fine3, fine_f} <= {fine, fine1, fine2, fine3};
        fine4 <= cell_f[11] ? fine_f[2:1] : fine_f[1:0];        // fonts 8 .. 15: fonts 0 .. 7, each row twice
        cell3 <= b_q[32*bank2 +: 32]; {sub3, in3} <= {sub2, in2};
        font_addr <= {cell3[10:0], cell3[11] ? {1'b0, fine3[3]} : fine3[3:2]};
        cell_f <= cell3;              {sub_f, in_f} <= {sub3, in3};
        cell4 <= cell_f;              {sub4, in4} <= {sub_f, in_f};
        bits5 <= font_q[8*fine4 +: 8]; cell5 <= cell4; {sub5, in5} <= {sub4, in4};
        pal_addr <= ink ? cell5[31:24] : cell5[23:16]; in6 <= in5;
        {gfx6, front6, ink6} <= {cell5[13:12], shape};
        {o_in, o_gfx, o_front, o_ink} <= {in6, gfx6, front6, ink6};
    end
    reg  [23:0] sync = 0;
    always @(posedge pix) sync <= {sync[20:0], visible, hsync, vsync};
    assign {o_visible, o_hsync, o_vsync} = sync[23:21];
endmodule
