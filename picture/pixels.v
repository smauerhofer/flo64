// pixels.v: from the samples of an MCU's blocks to its pixels (jpeg.md, "The pixels"): + 128, 1, 2, 4 or 8 times smaller, the colours.
//   In: the samples as transform.v gives them. With them: the part (0 luma, 1, 2 chroma), which block of the luma, whether it is the MCU's last,
//   whether the MCU is damaged (counts at the last: then no pixels), and the MCU's place, which goes with the pixels.
//   room: there is a place for the next block. Out: the pixels, line by line, one a tick; each waits for p_take.
//   The picture's kind (h2 .. shrink) may only change while idle, and no block is on its way.
module pixels #(parameter PLACE = 1) (
    input  wire             clk,
    input  wire             reset,
    input  wire             h2, v2,             // the luma has twice the columns, the rows
    input  wire             three, rgb,         // three parts; they are red, green, blue
    input  wire [1:0]       shrink,
    output wire             room,
    output wire             idle,               // no sample and no pixel is here
    input  wire             s_valid,
    input  wire [5:0]       s_at,
    input  wire signed [8:0] s,
    input  wire [1:0]       s_part,
    input  wire             s_bx, s_by, s_last, s_bad,
    input  wire [PLACE-1:0] s_place,
    output wire             p_valid,
    output wire [23:0]      p,                  // red, green, blue
    output wire [3:0]       p_x, p_y,
    output wire             p_last,
    output wire [PLACE-1:0] p_place,
    input  wire             p_take
);
    // ================================================================ smaller: the mean of 2 ^ rx times 2 ^ ry samples
    wire [1:0]  rx = (s_part != 0 & h2 & shrink != 0) ? shrink - 1'b1 : shrink;
    wire [1:0]  ry = (s_part != 0 & v2 & shrink != 0) ? shrink - 1'b1 : shrink;
    wire [2:0]  r  = rx + ry;
    wire [2:0]  mx = ~(3'b111 << rx), my = ~(3'b111 << ry); // the place's bits that go
    wire signed [9:0] shifted = s + 10'sd128;
    wire [7:0]  level = shifted[9] ? 8'd0 : shifted[8] ? 8'd255 : shifted[7:0];
    reg  [13:0] sums [0:7] /* synthesis syn_ramstyle = "distributed_ram" */;
    wire [2:0]  place_x = s_at[2:0] >> rx;
    wire        first = (s_at[2:0] & mx) == 0 & (s_at[5:3] & my) == 0;
    wire [13:0] sum = (first ? (14'd1 << r) >> 1 : sums[place_x]) + level;
    reg         w_we, w_last, w_bad;
    reg  [1:0]  w_part;
    reg  [3:0]  w_x, w_y;
    reg  [7:0]  w_d;
    reg  [PLACE-1:0] w_place;
    always @(posedge clk) begin
        if (s_valid) sums[place_x] <= sum;
        w_we   <= s_valid & (s_at[2:0] & mx) == mx & (s_at[5:3] & my) == my;
        w_part <= s_part;
        w_x    <= {s_bx, s_at[2:0]} >> rx;
        w_y    <= {s_by, s_at[5:3]} >> ry;
        w_d    <= sum >> r;
        w_last <= s_last & s_at == 6'd63;
        w_bad  <= s_bad;
        w_place <= s_place;
        if (reset) w_we <= 1'b0;
    end

    // ================================================================ two MCUs: one is filled, one drawn
    reg  [7:0]  luma [0:511];
    reg  [7:0]  blue [0:127] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [7:0]  red  [0:127] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [1:0]  full;
    reg         in, out;
    reg  [PLACE-1:0] places [0:1];
    wire        gone = p_valid & p_take & p_last;
    assign      room = !full[in];
    assign      idle = full == 0 & !w_we & !s_valid;
    always @(posedge clk) begin
        if (w_we & w_part == 0) luma[{in, w_y, w_x}] <= w_d;
        if (w_we & w_part == 1) blue[{in, w_y[2:0], w_x[2:0]}] <= w_d;
        if (w_we & w_part == 2) red [{in, w_y[2:0], w_x[2:0]}] <= w_d;
        if (w_we & w_last & !w_bad) begin full[in] <= 1'b1; places[in] <= w_place; in <= !in; end
        if (gone) begin full[out] <= 1'b0; out <= !out; end
        if (reset) begin full <= 2'b00; in <= 1'b0; out <= 1'b0; end
    end

    // ================================================================ the pixels, one after the other
    reg  [3:0]  x, y;
    reg         all;                                        // all are on their way
    wire [3:0]  x_end = (h2 ? 4'd15 : 4'd7) >> shrink, y_end = (v2 ? 4'd15 : 4'd7) >> shrink;
    wire [2:0]  cx = (h2 & shrink == 0) ? x[3:1] : x[2:0], cy = (v2 & shrink == 0) ? y[3:1] : y[2:0];
    reg         v1, v2_, v3, v4;
    reg  [8:0]  a1, a2, a3, a4;                             // last, y, x
    wire        go = !v4 | p_take;
    reg  [7:0]  y1, b1, r1, y2, y3;
    reg  signed [25:0] rr, gb, gr, bb;
    reg  signed [9:0]  r3, g3, b3;
    reg  [7:0]  r4, g4, b4;
    wire signed [8:0] cb = {1'b0, b1} - 9'sd128, cr = {1'b0, r1} - 9'sd128;
    wire signed [25:0] half = 26'sd32768;
    wire signed [25:0] r_whole = rr + half, g_whole = half - gb - gr, b_whole = bb + half;
    wire        draw = full[out] & !all;
    wire        end_ = x == x_end & y == y_end;
    function [7:0] hold(input signed [9:0] a); hold = a[9] ? 8'd0 : a[8] ? 8'd255 : a[7:0]; endfunction
    always @(posedge clk) begin
        if (go) begin
            if (draw) begin
                x <= x == x_end ? 4'd0 : x + 1'b1;
                if (x == x_end) y <= end_ ? 4'd0 : y + 1'b1;
                if (end_) all <= 1'b1;
            end
            // the samples
            v1 <= draw; a1 <= {end_, y, x};
            y1 <= luma[{out, y, x}]; b1 <= blue[{out, cy, cx}]; r1 <= red[{out, cy, cx}];
            // the products. Red, green and blue as they are: they go along in their places
            v2_ <= v1; a2 <= a1; y2 <= y1;
            rr <= !three ? 26'sd0 : rgb ? $signed({10'd0, r1, 8'd0}) : cr * 18'sd91881;
            gb <= !three ? 26'sd0 : rgb ? $signed({10'd0, b1, 8'd0}) : cb * 18'sd22554;
            gr <= (!three | rgb) ? 26'sd0 : cr * 18'sd46802;
            bb <= (!three | rgb) ? 26'sd0 : cb * 18'sd116130;
            // the sums
            v3 <= v2_; a3 <= a2;
            r3 <= {2'b00, y2} + r_whole[25:16];
            g3 <= {2'b00, y2} + g_whole[25:16];
            b3 <= {2'b00, y2} + b_whole[25:16];
            if (three & rgb) begin r3 <= {2'b00, y2}; g3 <= {2'b00, gb[15:8]}; b3 <= {2'b00, rr[15:8]}; end
            v4 <= v3; a4 <= a3; r4 <= hold(r3); g4 <= hold(g3); b4 <= hold(b3);
        end
        if (gone) all <= 1'b0;
        if (reset) begin x <= 4'd0; y <= 4'd0; all <= 1'b0; v1 <= 1'b0; v2_ <= 1'b0; v3 <= 1'b0; v4 <= 1'b0; end
    end
    assign p_valid = v4;
    assign p = {r4, g4, b4};
    assign {p_last, p_y, p_x} = a4;
    assign p_place = places[out];
endmodule
