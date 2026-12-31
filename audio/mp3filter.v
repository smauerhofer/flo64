// mp3filter.v: the filters of the MP3 decoder (mp3.md): 576 frequency values of a channel into 576 samples.
//   As mp3model.c, bit for bit: the plain formulas, one multiplication a tick.
//
//   go: 0 the channel, 2..1 the window (long, start, short, stop), 3 mixed; the steps: 4 alias reduction, 5 IMDCT and overlap, 6 filter bank
//
//   A state counts through its products; each of them goes down a pipe:
//     p1 the addresses, the angle    p2 the values are read, the angle in a quarter of the circle    p3 the two factors
//     p4, p5 the product    p6 the sum    p7 rounded    p8 held at 32 bits, written
//   Only an output of the IMDCT goes on: p9 plus the overlap, p10 held, p11 its sign, written. Between two states the pipe runs empty.
module mp3filter (
    input  wire        clk,
    input  wire        reset,
    input  wire        clear,               // forget the overlap and the filter bank's past: 2,048 ticks
    input  wire        start,               // only if !busy
    input  wire [6:0]  go,
    output wire        busy,
    // the values: 10 the channel, 9..0 the number. Only if !busy; read a tick later
    input  wire        x_we,
    input  wire [10:0] x_at,
    input  wire [31:0] x_d,
    output wire [31:0] x_q,
    // the samples, in their order
    output reg         pcm_we,
    output reg  [9:0]  pcm_at,
    output reg  [15:0] pcm
);
    localparam [2:0] IDLE = 0, CLEAR = 1, ALIAS = 2, SUM = 3, WIN = 4, MAT = 5, OUT = 6;
    localparam [2:0] TO_X = 0, TO_Y = 1, TO_LOW = 2, TO_HIGH = 3, TO_PAST = 4, TO_PCM = 5;
    reg  [2:0]  st;
    reg         runs;                       // products are given out; else the pipe runs empty
    reg  [3:0]  rest;
    reg         ch, mixed;
    reg  [1:0]  type_;
    reg         do_bank, do_imdct;
    reg         from_sum, from_mat;         // SUM, MAT: about to begin
    reg  [3:0]  slot0, slot1;               // the filter bank's newest 32 values
    wire [3:0]  slot = ch ? slot1 : slot0;
    assign      busy = (st != IDLE);

    // ================================================================ the counters
    reg  [4:0]  b;                          // a band (ALIAS: the border above it)
    reg  [9:0]  at;                         // 18 * b
    reg  [4:0]  t;                          // the filter bank: the time, 0 .. 17
    reg  [5:0]  n;                          // the output that is worked out
    reg  [4:0]  k;                          // its product
    reg  [9:0]  xk;                         // the value's place
    reg  [7:0]  angle, step;                // of the cosine: angle, angle + step ..
    wire        short = (type_ == 2'd2) & !(mixed & (b < 5'd2));
    wire [1:0]  shape = (mixed & (b < 5'd2)) ? 2'd0 : type_;
    wire [7:0]  whole = (st == MAT) ? 8'd128 : 8'd144;
    wire [8:0]  onward = {1'b0, angle} + step;
    wire [4:0]  k_last = (st == ALIAS) ? 5'd3 : (st == SUM) ? (short ? 5'd5 : 5'd17) : (st == WIN) ? 5'd1 : (st == MAT) ? 5'd31 : 5'd15;
    wire [5:0]  n_last = (st == ALIAS) ? 6'd7 : (st == SUM) ? 6'd17 : (st == WIN) ? 6'd35 : 6'd31;
    wire        last_k = (k == k_last);
    wire        last_n = (n == n_last);
    // the first angle of output m of the IMDCT, of the filter bank
    reg  [2:0]  six;                        // n mod 6
    reg  [1:0]  win;                        // n / 6
    wire [5:0]  n1    = last_n ? 6'd0 : n + 1'b1;
    wire [2:0]  six1  = (last_n | (six == 3'd5)) ? 3'd0 : six + 1'b1;
    wire [1:0]  win1  = last_n ? 2'd0 : (six == 3'd5) ? win + 1'b1 : win;
    function [7:0] first_angle(input s, input [5:0] m, input [2:0] i);
        reg [7:0] j;
        begin
            j = s ? ((i < 3'd3) ? {5'd0, i} : {5'd0, i} + 8'd3) : ((m < 6'd9) ? {2'd0, m} : {2'd0, m} + 8'd9);
            j = {j[6:0], 1'b0} + (s ? 8'd7 : 8'd19);
            first_angle = s ? {j[6:0], 1'b0} + j : j;
        end
    endfunction
    wire [7:0]  angle1 = (st == MAT) ? {2'd0, n1} : first_angle(short, n1, six1);

    always @(posedge clk) begin
        if (runs) begin
            k     <= last_k ? 5'd0 : k + 1'b1;
            angle <= (onward >= {1'b0, whole}) ? onward - whole : onward[7:0];
            xk    <= xk + ((st == MAT) ? 10'd18 : short ? 10'd3 : 10'd1);
            if (last_k) begin
                n <= n1; six <= six1; win <= win1;
                angle <= angle1; step <= {angle1[6:0], 1'b0};
                xk    <= (st == MAT) ? {5'd0, t} : short ? at + win1 : at;
                if (last_n) begin
                    if ((st == ALIAS) & (b != (type_ == 2'd2 ? 5'd1 : 5'd31))) begin b <= b + 1'b1; at <= at + 10'd18; end
                    else begin runs <= 1'b0; rest <= 4'd14; end
                end
            end
        end else if (rest != 4'd0) rest <= rest - 1'b1;
        else
            case (st)
                IDLE: begin
                    {k, n, six, win, t} <= 0;
                    if (clear) begin st <= CLEAR; at <= 10'd0; b <= 5'd0; end
                    else if (start) begin
                        {do_bank, do_imdct} <= go[6:5]; {mixed, type_, ch} <= go[3:0];
                        b <= 5'd1; at <= 10'd18;
                        st <= ALIAS; runs <= go[4] & !((go[2:1] == 2'd2) & !go[3]); rest <= 4'd1;
                    end
                end
                CLEAR: begin                    // {b[0], at} goes through both memories
                    {b[0], at} <= {b[0], at} + 1'b1;
                    if (&{b[0], at}) begin st <= IDLE; slot0 <= 4'd0; slot1 <= 4'd0; end
                end
                ALIAS: begin
                    b <= 5'd0; at <= 10'd0;
                    if (do_imdct) begin st <= SUM; rest <= 4'd1; end
                    else if (do_bank) begin st <= MAT; rest <= 4'd1; end else st <= IDLE;
                    if (do_imdct) from_sum <= 1'b1; else from_mat <= do_bank;
                end
                SUM: if (from_sum) begin        // begins (short is known by now)
                        from_sum <= 1'b0; runs <= 1'b1; xk <= at;
                        angle <= first_angle(short, 6'd0, 3'd0); step <= {first_angle(short, 6'd0, 3'd0), 1'b0};
                    end else begin st <= WIN; runs <= 1'b1; end
                WIN: if (b != 5'd31) begin b <= b + 1'b1; at <= at + 10'd18; st <= SUM; from_sum <= 1'b1; end
                     else if (do_bank) begin st <= MAT; from_mat <= 1'b1; end
                     else st <= IDLE;
                MAT: if (from_mat) begin
                        from_mat <= 1'b0; runs <= 1'b1; xk <= {5'd0, t}; angle <= 8'd0; step <= 8'd0;
                        if (ch) slot1 <= slot1 - 1'b1; else slot0 <= slot0 - 1'b1;
                    end else begin st <= OUT; runs <= 1'b1; end
                OUT: if (t != 5'd17) begin t <= t + 1'b1; st <= MAT; from_mat <= 1'b1; end
                     else st <= IDLE;
                default: st <= IDLE;
            endcase
        if (reset) begin st <= CLEAR; runs <= 1'b0; rest <= 4'd0; {b, at} <= 15'd0; from_sum <= 1'b0; from_mat <= 1'b0; end
    end

    // ================================================================ p1: which values, which factor, where to
    reg         v1, first1, last1, neg1, z1;
    reg  [2:0]  st1, to1;
    reg  [9:0]  xa1, wa1;
    reg  [4:0]  ya1;
    reg  [8:0]  pa1, d1;
    reg  [7:0]  j1;
    reg  [3:0]  al1;
    // WIN: output n of the band; for short blocks its two windows, k = 0 the later one: a = n - 6 - 6 w, 0 .. 11
    wire [2:0]  w0   = (n < 6'd6) ? 3'd7 : (n < 6'd12) ? 3'd0 : (n < 6'd18) ? 3'd1 : (n < 6'd24) ? 3'd2 : (n < 6'd30) ? 3'd3 : 3'd4;
    wire [2:0]  w    = w0 - k[0];                                   // 0, 1, 2; else none
    wire [3:0]  a    = k[0] ? {1'b0, six} + 4'd6 : {1'b0, six};
    wire [4:0]  w6   = {w[1:0], 2'b00} + {1'b0, w[1:0], 1'b0};
    wire [5:0]  mirr = (shape == 2'd3) ? 6'd35 - n : n;             // stop is start backwards
    wire [7:0]  turn = {1'b0, mirr, 1'b0} + 8'd109;                 // sin(x) = cos(x - 90 degrees)
    wire [7:0]  turn6 = {2'b00, (short ? {2'b00, a} : mirr - 6'd18)} * 8'd6 + 8'd111;
    // OUT: output n, product k: V's number, D's number
    wire [6:0]  a_v  = 7'd16 + n[4:0] + {1'b0, k[0], 5'd0};         // 16 .. 78
    wire [8:0]  a_d  = {k[3:0], n[4:0]};
    always @(posedge clk) begin
        v1 <= runs & !reset; st1 <= st; first1 <= (st == ALIAS) ? !k[0] : (k == 5'd0); last1 <= (st == ALIAS) ? k[0] : last_k; neg1 <= 1'b0; z1 <= 1'b0; j1 <= angle;
        xa1 <= xk; wa1 <= at + n; ya1 <= n[4:0]; to1 <= TO_X; al1 <= {k[0], n[2:0]};
        pa1 <= 9'd0; d1 <= a_d[8] ? 9'd0 - a_d : a_d;
        case (st)
            ALIAS: begin                    // below * cs + above * ca; above * cs - below * ca. The two stand 1 + 2 n apart
                xa1  <= (k[0] ^ k[1]) ? at + n : at - 10'd1 - n;
                wa1  <= k[1] ? at + n : at - 10'd1 - n;
                neg1 <= (k[1:0] == 2'd3);
            end
            SUM: begin to1 <= TO_Y; wa1 <= n; end
            WIN: begin
                to1 <= (n < 6'd18) ? TO_LOW : TO_HIGH;
                wa1 <= (n < 6'd18) ? at + n : at + n - 10'd18;
                if (short) begin
                    z1 <= (w > 3'd2);
                    ya1 <= (a < 4'd3) ? w6 + a : (a < 4'd6) ? w6 + 5'd5 - a : (a < 4'd9) ? w6 + a - 5'd3 : w6 + 5'd14 - a;
                    neg1 <= (a >= 4'd3) & (a < 4'd6);
                    j1 <= (turn6 >= 8'd144) ? turn6 - 8'd144 : turn6;
                end else begin
                    z1 <= k[0];
                    ya1 <= (n < 6'd9) ? n[4:0] : (n < 6'd18) ? 5'd17 - n[4:0] : (n < 6'd27) ? n - 6'd9 : 6'd44 - n;
                    neg1 <= (n >= 6'd9) & (n < 6'd18);
                    if ((shape == 2'd0) | (mirr < 6'd18)) j1 <= (turn >= 8'd144) ? turn - 8'd144 : turn;
                    else j1 <= (mirr < 6'd24) ? 8'd0 : (mirr < 6'd30) ? ((turn6 >= 8'd144) ? turn6 - 8'd144 : turn6) : 8'd36;   // 1; a sine; 0
                end
            end
            MAT: begin to1 <= TO_PAST; wa1 <= n; end
            OUT: begin
                to1  <= TO_PCM;
                wa1  <= {t, n[4:0]};
                pa1  <= {slot + k[3:0], (a_v > 7'd64) ? a_v[4:0] : (a_v > 7'd32) ? 5'd0 - a_v[4:0] : a_v[4:0]};
                neg1 <= (a_v > 7'd32) ^ a_d[6];
                z1   <= (a_v == 7'd32);
            end
            default: ;
        endcase
    end

    // ================================================================ the memories
    reg  [31:0] x_ram [0:2047] /* synthesis syn_ramstyle = "block_ram" */;
    reg  [31:0] o_ram [0:2047] /* synthesis syn_ramstyle = "block_ram" */;
    reg  [31:0] v_ram [0:1023] /* synthesis syn_ramstyle = "block_ram" */;
    reg  [31:0] y_ram [0:31]   /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [25:0] cos_rom [0:127];
    reg  [25:0] alias_rom [0:15];
    reg  [17:0] d_rom [0:511] /* synthesis syn_romstyle = "block_rom" */;
    initial begin
        $readmemh("build/mp3_cos.hex", cos_rom);
        $readmemh("build/mp3_alias.hex", alias_rom);
        $readmemh("build/mp3_window.hex", d_rom);
    end
    reg         xw, ow, vw, yw;
    reg  [10:0] xwa, owa;
    reg  [9:0]  vwa;
    reg  [4:0]  ywa;
    reg  [31:0] xwd, owd, vwd, ywd, xq, oq, vq, yq;
    wire [10:0] xra = busy ? {ch, xa1} : x_at;
    reg  [10:0] ora;
    always @(posedge clk) begin
        if (xw) x_ram[xwa] <= xwd;
        xq <= x_ram[xra];
        if (ow) o_ram[owa] <= owd;
        oq <= o_ram[ora];
        if (vw) v_ram[vwa] <= vwd;
        vq <= v_ram[{ch, pa1}];
        if (yw) y_ram[ywa] <= ywd;
        yq <= y_ram[ya1];
    end
    assign      x_q = xq;

    // ================================================================ p2, p3: the factors
    reg         v2, first2, last2, neg2, z2, v3, first3, last3;
    reg  [2:0]  st2, to2, to3;
    reg  [9:0]  wa2, wa3;
    reg  [6:0]  j2;
    reg  [3:0]  al2;
    reg  [17:0] d2;
    reg  signed [31:0] fa;
    reg  signed [26:0] fb;
    wire        c64  = (st1 == MAT);
    wire [7:0]  fold = c64 ? ((j1 > 8'd64) ? 8'd128 - j1 : j1) : ((j1 > 8'd72) ? 8'd144 - j1 : j1);        // the lower half circle is the upper one
    wire        left = c64 ? (fold > 8'd32) : (fold > 8'd36);
    wire [7:0]  quart = !left ? fold : c64 ? 8'd64 - fold : 8'd72 - fold;
    wire signed [26:0] factor = (st2 == OUT) ? {{9{d2[17]}}, d2} : (st2 == ALIAS) ? {1'b0, alias_rom[al2]} : {1'b0, cos_rom[j2]};
    always @(posedge clk) begin
        {v2, first2, last2, z2, st2, to2, wa2, al2} <= {v1 & !reset, first1, last1, z1, st1, to1, wa1, al1};
        neg2 <= neg1 ^ (left & (st1 != ALIAS) & (st1 != OUT));
        j2   <= {c64, quart[5:0]};
        d2   <= d_rom[d1];
        {v3, first3, last3, to3, wa3} <= {v2 & !reset, first2, last2, to2, wa2};
        fa   <= z2 ? 32'd0 : (st2 == WIN) ? yq : (st2 == OUT) ? vq : xq;
        fb   <= neg2 ? -factor : factor;
    end

    // ================================================================ p4 .. p8: the products added, rounded, held
    reg         v4, first4, last4, v5, first5, last5, v6, v7, v8;
    reg  [2:0]  to4, to5, to6, to7, to8;
    reg  [9:0]  wa4, wa5, wa6, wa7, wa8;
    reg  signed [58:0] p4, p5;
    reg  signed [63:0] sum;
    reg  signed [40:0] r7;                  // the sum / 2^24, or the samples' / 2^27
    reg  signed [31:0] r8;
    wire signed [63:0] near_ = sum + ((to6 == TO_PCM) ? 64'sd67108864 : 64'sd8388608);
    function [31:0] hold(input signed [40:0] v);
        hold = (&v[40:31] | ~|v[40:31]) ? v[31:0] : {v[40], {31{!v[40]}}};
    endfunction
    always @(posedge clk) begin
        {v4, first4, last4, to4, wa4} <= {v3 & !reset, first3, last3, to3, wa3};
        {v5, first5, last5, to5, wa5} <= {v4 & !reset, first4, last4, to4, wa4};
        {v6, to6, wa6} <= {v5 & last5 & !reset, to5, wa5};
        {v7, to7, wa7} <= {v6 & !reset, to6, wa6};
        {v8, to8, wa8} <= {v7 & !reset, to7, wa7};
        p4  <= fa * fb;
        p5  <= p4;
        if (v5) sum <= (first5 ? 64'sd0 : sum) + p5;
        r7  <= (to6 == TO_PCM) ? {{4{near_[63]}}, near_[63:27]} : {near_[63], near_[63:24]};
        r8  <= hold(r7);
        ora <= {ch, wa6};                   // the overlap is there with r8
        pcm_we <= v7 & (to7 == TO_PCM);
        pcm_at <= wa7;
        pcm    <= (&r7[40:15] | ~|r7[40:15]) ? r7[15:0] : {r7[40], {15{!r7[40]}}};
    end

    // ================================================================ p8 .. p11: into the memories
    reg         v9, v10;
    reg  [9:0]  wa9, wa10;
    reg  signed [32:0] r9;
    reg  signed [31:0] r10;
    wire        turned = b[0] & (wa10[0] ^ at[0]);          // every second sample of every second band
    wire [31:0] minus  = (r10 == 32'sh8000_0000) ? 32'h7FFF_FFFF : -r10;
    always @(posedge clk) begin
        v9   <= v8 & (to8 == TO_LOW) & !reset; wa9 <= wa8;
        r9   <= r8 + $signed(oq);
        v10  <= v9 & !reset; wa10 <= wa9;
        r10  <= (r9[32] == r9[31]) ? r9[31:0] : {r9[32], {31{!r9[32]}}};

        xw   <= busy ? v10 | (v8 & (to8 == TO_X)) : x_we;
        xwa  <= busy ? {ch, v10 ? wa10 : wa8} : x_at;
        xwd  <= !busy ? x_d : !v10 ? r8 : turned ? minus : r10;
        yw   <= v8 & (to8 == TO_Y);
        ywa  <= wa8[4:0];
        ywd  <= r8;
        ow   <= (st == CLEAR) | (v8 & (to8 == TO_HIGH));
        owa  <= (st == CLEAR) ? {b[0], at} : {ch, wa8};
        owd  <= (st == CLEAR) ? 32'd0 : r8;
        vw   <= (st == CLEAR) | (v8 & (to8 == TO_PAST));
        vwa  <= (st == CLEAR) ? at : {ch, slot, wa8[4:0]};
        vwd  <= (st == CLEAR) ? 32'd0 : r8;
    end
endmodule
