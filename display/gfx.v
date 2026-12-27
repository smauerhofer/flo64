// gfx.v: the graphics layer (video.md, "The graphics layer"), on the pixel clock: the fetch of a line, and the way from its bits to a colour
// with alpha. One pixel a tick, 7 ticks behind the raster, one more in video.v, as text.v.
//
//   While line n of the picture is shown out of one half of the line buffer, line n + 1 is read from the DDR3 into the other. Every line is
//   worked out anew from the registers. In the buffer a line begins with the 32 bytes that hold its first pixel; where the virtual area wraps
//   round, new 32 bytes begin.
module gfx (
    input  wire         pix,
    input  wire         reset,
    // ---- the registers: a register a tick
    input  wire         w,
    input  wire [5:0]   w_reg,              // its offset / 4
    input  wire [31:0]  w_data,
    output reg          late,               // turns over when a line was not there in time
    output wire [11:0]  left,               // the viewport's columns, for text.v's want_seen
    output wire [12:0]  right,
    // ---- the picture's lines and pixels, from text.v
    input  wire         want_in,            // a line is to be fetched: want_line
    input  wire [11:0]  want_line,
    input  wire         want_seen,          // it can be seen (not all of it is behind plain text)
    input  wire         enter,              // a line of the output is over
    input  wire         starts,             // in the same tick: and the next one belongs to a new line of the picture
    input  wire         visible,
    input  wire [11:0]  px, py,
    input  wire         px_step,            // the last output pixel of px
    // ---- the fetch (videofetch.v)
    output reg          go,
    output reg  [29:5]  f_addr,
    output reg  [8:0]   f_lines,
    output reg  [8:0]   f_place,
    input  wire         done,               // from the other clock
    // ---- the block RAMs, answers a tick later
    output wire [8:0]   b_addr,
    input  wire [255:0] b_q,
    output reg  [7:0]   pal_addr,
    input  wire [31:0]  pal_q,
    // ---- a pixel, 7 ticks behind
    output reg          o_in,               // in the viewport
    output wire [31:0]  o_argb,
    output reg  [7:0]   alpha               // the layer's
);
    // ================================================================ the registers
    reg         on = 0;
    reg  [2:0]  fmt = 0;                    // 1 << fmt bits a pixel
    reg  [7:0]  pal_ofs = 0;
    reg  [29:5] base;
    reg  [20:5] stride;
    reg  [15:0] vw = 0, vh = 0, sx = 0, sy = 0, key = 0;
    reg  [11:0] vx = 0, vy = 0, w_ = 0, h_ = 0;
    reg  [12:0] x_end = 0, y_end = 0;
    assign      left = vx, right = x_end;
    initial begin late = 0; go = 0; alpha = 0; end
    always @(posedge pix) begin
        if (w)
            case (w_reg)
                6'd32: begin on <= w_data[0]; fmt <= (w_data[3:1] > 3'd5) ? 3'd5 : w_data[3:1]; alpha <= w_data[15:8]; pal_ofs <= w_data[23:16]; end
                6'd33: base       <= w_data[29:5];
                6'd34: stride     <= w_data[20:5];
                6'd35: {vh, vw}   <= w_data;
                6'd36: {sy, sx}   <= w_data;
                6'd37: {vy, vx}   <= {w_data[27:16], w_data[11:0]};
                6'd38: {h_, w_}   <= {w_data[27:16], w_data[11:0]};
                6'd39: key        <= w_data[15:0];
                default: ;
            endcase
        x_end <= vx + w_;
        y_end <= vy + h_;
    end

    // ================================================================ fetching a line
    localparam IDLE = 0, WRAP = 1, MULTIPLY = 2, ADD = 3, PART = 4, COUNT = 5, SEND = 6, WAITING = 7;
    reg  [2:0]  step = IDLE;
    reg         want = 0;
    reg  [11:0] line;
    // what the copper may change from line to line goes with the line: _f as it is fetched, _s as it is shown
    reg         on_f = 0, on_s = 0;
    reg  [2:0]  fmt_f = 0, fmt_s = 0;
    reg  [15:0] vw_f = 0, vw_s = 0, c_s = 0;
    reg         f_half;
    reg  [16:0] v;                          // the line of the virtual area
    reg  [15:0] c;                          // the pixel in it
    reg  [15:0] c_first = 0;
    reg  [31:0] product;
    reg  [29:5] line_addr;
    reg  [12:0] need, part;                 // pixels still to come, and of them up to the edge
    reg  [8:0]  place;                      // up to 256
    reg  [2:0]  d = 0;
    wire [20:0] c_bits = {5'd0, c} << fmt;
    reg  [17:0] end_bits;                   // of this part, from the start of its first 32 bytes
    wire [15:0] to_end = vw - c;
    wire [9:0]  part_lines = end_bits[17:8];
    wire [9:0]  after = place + part_lines;
    always @(posedge pix) begin
        d <= {d[1:0], done};
        case (step)
            IDLE: if (want) begin
                want   <= 1'b0;
                f_half <= line[0];
                v      <= (line - vy) + {1'b0, sy};
                c      <= sx;
                place  <= 9'd0;
                need   <= {1'b0, w_};
                if (on & (line >= vy) & ({1'b0, line} < y_end) & (vw != 0) & (vh != 0) & (w_ != 0)) step <= WRAP;
            end
            WRAP: begin                                         // both go round
                if (v >= vh) v <= v - vh;
                if (c >= vw) c <= c - vw;
                if (v < vh & c < vw) step <= MULTIPLY;
            end
            MULTIPLY: begin c_first <= c; product <= v[15:0] * stride; step <= ADD; end
            ADD:      begin line_addr <= base + product[24:0]; step <= PART; end
            PART:     begin part <= (to_end < {3'd0, need}) ? to_end[12:0] : need; step <= COUNT; end
            COUNT:    begin end_bits <= ({5'd0, part} << fmt) + c_bits[7:0] + 18'd255; step <= SEND; end
            SEND: begin
                f_addr  <= line_addr + c_bits[20:8];
                f_place <= {f_half, place[7:0]};
                f_lines <= (after > 10'd256) ? 9'd256 - place : part_lines[8:0];
                need    <= (after >= 10'd256) ? 13'd0 : need - part;
                place   <= after[8:0];
                c       <= 16'd0;
                go      <= !go;
                step    <= WAITING;
            end
            WAITING: if (d[2] == go) step <= (need == 13'd0) ? IDLE : PART;
        endcase
        if (want_in) begin
            on_f <= on; fmt_f <= fmt; vw_f <= vw;
            want <= want_seen;
            line <= want_line;
            if (want | (step != IDLE)) late <= !late;           // the one before is about to be shown
        end
        if (reset) want <= 1'b0;
    end

    // ================================================================ the way of a pixel
    // 1: its place, from counters    2: the buffer's answer   3: a word   4: the pixel's bits   5, 6: the colour's number   7: the palette's answer
    reg  [8:0]  ent = 0, news = 0;
    reg         enter2 = 0, line_on = 0, in1 = 0, step1 = 0;
    reg  [7:0]  bit1 = 0;                   // the pixel's first bit in the 32 bytes
    reg  [7:0]  pos1 = 0;                   // the 32 bytes in the line's half of the buffer
    reg  [15:0] c1 = 0;
    wire [8:0]  next1 = bit1 + (9'd1 << fmt_s);
    reg  [7:0]  bit2;
    reg  [4:0]  bit3;
    reg         in2, in3, in4, in5, in6;
    reg  [31:0] word3, word4, argb5, argb6, argb7;
    reg  [7:0]  number4, number5;           // (not n4: Gowin has such names for its own wires, and stops)
    wire [7:0]  byte3 = word3[8*bit3[4:3] +: 8];
    reg  [15:0] half4;
    wire [15:0] half3 = bit3[4] ? word3[31:16] : word3[15:0];
    assign      b_addr = {py[0], pos1};
    assign      o_argb = fmt_s[2] ? argb7 : pal_q;
    always @(posedge pix) begin
        line_on <= on_s & (py >= vy) & ({1'b0, py} < y_end);
        in1     <= visible & line_on & (px >= vx) & ({1'b0, px} < x_end);
        step1   <= px_step;
        {enter2, ent} <= {ent, enter};                          // (the last pixels are still on their way, with FMT)
        news    <= {news[7:0], enter & starts};
        if (news[8]) begin c_s <= c_first; on_s <= on_f; fmt_s <= fmt_f; vw_s <= vw_f; end
        if (enter2) begin c1 <= c_s; bit1 <= c_s[7:0] << fmt_s; pos1 <= 8'd0; end
        else if (in1 & step1) begin
            if (c1 == vw_s - 16'd1) begin c1 <= 16'd0; bit1 <= 8'd0; pos1 <= pos1 + 1'b1; end
            else begin c1 <= c1 + 1'b1; bit1 <= next1[7:0]; pos1 <= pos1 + next1[8]; end
        end
        bit2  <= bit1;                          in2 <= in1;
        word3 <= b_q[32*bit2[7:5] +: 32];       in3 <= in2;     bit3 <= bit2[4:0];
        case (fmt_s)
            3'd0:    number4 <= {7'd0, byte3[~bit3[2:0]]};
            3'd1:    number4 <= {6'd0, byte3[{~bit3[2:1], 1'b0} +: 2]};
            3'd2:    number4 <= {4'd0, bit3[2] ? byte3[3:0] : byte3[7:4]};
            default: number4 <= byte3;
        endcase
        half4 <= half3; word4 <= word3;         in4 <= in3;
        number5    <= (fmt_s < 3'd3) ? number4 + pal_ofs : number4;
        argb5 <= fmt_s[0] ? word4 : {{8{half4 != key}}, half4[15:11], half4[15:13], half4[10:5], half4[10:9], half4[4:0], half4[4:2]};
        in5   <= in4;
        pal_addr <= number5;       argb6 <= argb5;   in6  <= in5;
        argb7    <= argb6;                      o_in <= in6;
    end
endmodule
