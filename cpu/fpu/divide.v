// divide.v: the divider of the flo64 processor: FDIV, FSQRT and the whole numbers' DIV, MOD
// and relatives (../isa.md), one at a time, 2 bits of the result a tick.
//
//   start = 1 for a tick: op, a, b, rd, trial are taken. op as in fpu.v: 0 FSQRT, 19 FDIV,
//   32 + n a whole division (n = its number: bit 3 both, bits 2..1 unsigned, towards 0, down; bit 0 the
//   remainder). Special numbers (0, infinity, NaN, b = 0) never come here: fpu.v has seen them.
//
//   A float's result (f_*) goes through the stages of fpu.v for its rounding: the mantissa f_m with its
//   top bit worth 2^(f_e - 1023), f_st = 1: there is more below it. A whole result (i_*) is written as it is;
//   DIVMOD's two one after the other, S first.
//
// ---------------------------------------------------------------- the ticks
//   PREP    the amounts without their signs, the mantissas
//   COUNT, SHIFT   the leading zeros of X; FDIV: then those of Y (X and Y change places each time).
//           For whole numbers an even count of them is skipped
//   INIT
//   RUN     28 ticks for a float: 56 bits; for a whole number (64 - the zeros) / 2
//   FIX, SIGN      whole numbers: DIVD, MODD one further down if need be; the signs
//   DONE    until the result is taken
//
//   One step of a division:   R = {R, next bit of A};    if R >= D: R = R - D, a 1 for Q, else a 0
//   one of a square root:     R = {R, next 2 of A};      if R >= {Q, 01}: the same with {Q, 01}

module divide (
    input  wire        clk,
    input  wire        reset,
    input  wire        start,
    input  wire [5:0]  op,
    input  wire [63:0] a,
    input  wire [63:0] b,
    input  wire [5:0]  rd,
    input  wire        trial,
    output wire        busy,

    output wire        f_ready,
    input  wire        f_take,
    output wire [63:0] f_m,
    output reg  [12:0] f_e,
    output reg         f_s,
    output wire        f_st,
    output reg  [5:0]  o_rd,
    output reg         o_trial,

    output wire        i_ready,
    input  wire        i_take,
    output wire [5:0]  i_sel,
    output wire [63:0] i_data,
    output wire        i_more          // another one comes (DIVMOD)
);
    localparam [3:0] IDLE = 0, PREP = 1, COUNT = 2, SHIFT = 3, INIT = 4, RUN = 5, FIX = 6, SIGN = 7, DONE = 8;
    reg  [3:0]  state;
    reg         whole, root, both, rem, sgn, down, sa, sb, second;
    reg  [63:0] x, y, sr, q;
    reg  [65:0] r;
    reg  [12:0] ex, ey;
    reg  [6:0]  lz;
    reg  [5:0]  n;
    assign busy = (state != IDLE);

    wire [6:0]  zeros;
    lead64 lead (.v(x), .n(zeros));

    // two steps in a tick
    wire [65:0] r1, r2;
    wire        q1, q2;
    step one (.root(root), .r(r),  .in(sr[63:62]), .d(y), .q(q),            .r_next(r1), .bit_(q1));
    step two (.root(root), .r(r1), .in(root ? sr[61:60] : sr[62:61]), .d(y), .q({q[62:0], q1}), .r_next(r2), .bit_(q2));

    wire [12:0] half = {ex[12], ex[12:1]};                        // of ex - 1023, made below

    // r apart from the rest, as the way through the two steps is long
    reg  [65:0] rest;
    always @*
        case (state)
        INIT:    rest = (whole | root) ? 66'd0 : {14'd0, x[63:12]};
        FIX:     rest = (down & (sa ^ sb) & (r[63:0] != 64'd0)) ? {r[65:64], y - r[63:0]} : r;
        SIGN:    rest = second ? {r[65:64], 64'd0 - r[63:0]} : r;
        default: rest = r;
        endcase
    wire [65:0] r_else /* synthesis syn_keep = 1 */ = rest;
    always @(posedge clk) r <= (state == RUN) ? r2 : r_else;

    always @(posedge clk)
        if (reset) state <= IDLE;
        else case (state)
        IDLE: begin                                                 // (start is late: all else is taken without it)
            if (start) state <= PREP;
            x <= a; y <= b; o_rd <= rd; o_trial <= trial;
            whole <= op[5]; root <= !op[5] & !op[4]; both <= op[5] & op[3]; rem <= op[0];
            sgn <= op[1] | op[2]; down <= op[2]; second <= 1'b0;
        end
        PREP: begin
            sa <= x[63] & (sgn | !whole); sb <= y[63] & (sgn | !whole);
            ex <= {2'b00, x[62:53], x[52] | (x[62:52] == 0)};
            ey <= {2'b00, y[62:53], y[52] | (y[62:52] == 0)};
            if (whole) begin
                x <= (x[63] & sgn) ? 64'd0 - x : x;
                y <= (y[63] & sgn) ? 64'd0 - y : y;
            end else begin
                x <= {x[62:52] != 0, x[51:0], 11'd0};
                y <= {y[62:52] != 0, y[51:0], 11'd0};
            end
            state <= COUNT;
        end
        COUNT: begin lz <= whole ? {zeros[6:1], 1'b0} : zeros; state <= SHIFT; end
        SHIFT:
            if (whole | root) begin
                x <= x << lz; ex <= ex - {6'd0, lz}; state <= INIT;
            end else begin
                x <= y; y <= x << lz; ex <= ey; ey <= ex - {6'd0, lz};
                second <= 1'b1; state <= second ? INIT : COUNT;
            end
        INIT: begin
            q <= 64'd0;
            f_s <= !root & (sa ^ sb);
            if (whole) begin
                sr <= x; n <= 6'd32 - lz[6:1];
                state <= lz[6] ? FIX : RUN;
            end else begin
                n <= 6'd28; state <= RUN;
                if (root) begin
                    sr <= ex[0] ? {1'b0, x[63:1]} : x;             // 1023 is odd: ex even, an odd power of 2
                    ex <= ex - 13'd1023;
                end else begin
                    sr <= {x[11], 63'd0}; y <= {11'd0, y[63:11]};
                    ex <= ex - ey;
                end
            end
        end
        RUN: begin
            q <= {q[61:0], q1, q2}; sr <= root ? sr << 4 : sr << 2; n <= n - 6'd1;
            f_e <= (root ? half : ex) + 13'd1023;
            if (n == 6'd1) state <= whole ? FIX : DONE;
        end
        FIX: begin
            if (down & (sa ^ sb) & (r[63:0] != 64'd0)) begin
                q <= q + 64'd1; second <= sb;
            end else second <= sa;                                  // the remainder's sign
            state <= SIGN;
        end
        SIGN: begin
            if (sa ^ sb) q <= 64'd0 - q;
            state <= DONE;
        end
        default: begin
            if (whole & i_take & both) both <= 1'b0;
            else if (whole ? i_take : f_take) state <= IDLE;
        end
        endcase

    assign f_ready = (state == DONE) & !whole;
    assign f_m     = {q[55:0], 8'd0};
    assign f_st    = (r != 66'd0);
    assign i_ready = (state == DONE) & whole;
    assign i_more  = both;
    assign i_sel   = both ? 6'h21 : o_rd;
    assign i_data  = (both | rem) ? r[63:0] : q;                    // (DIVMOD's numbers have bit 0 = 0)
endmodule

// one bit of the quotient, or of the root
module step (
    input  wire        root,
    input  wire [65:0] r,
    input  wire [1:0]  in,
    input  wire [63:0] d,
    input  wire [63:0] q,
    output wire [65:0] r_next,
    output wire        bit_
);
    wire [65:0] now  = root ? {r[63:0], in} : {r[64:0], in[1]};
    wire [65:0] take = root ? {q, 2'b01} : {2'b00, d};
    wire [66:0] diff = {1'b0, now} - {1'b0, take};
    assign bit_   = !diff[66];
    assign r_next = bit_ ? diff[65:0] : now;
endmodule

// the leading zeros of 64 bits, 0 .. 64
module lead64 (
    input  wire [63:0] v,
    output wire [6:0]  n
);
    wire [31:0] a = (v[63:32] == 0) ? v[31:0] : v[63:32];
    wire [15:0] b = (a[31:16] == 0) ? a[15:0] : a[31:16];
    wire [7:0]  c = (b[15:8] == 0)  ? b[7:0]  : b[15:8];
    wire [3:0]  d = (c[7:4] == 0)   ? c[3:0]  : c[7:4];
    wire [1:0]  e = (d[3:2] == 0)   ? d[1:0]  : d[3:2];
    wire        none = (v == 64'd0);
    assign n = none ? 7'd64 : {1'b0, v[63:32] == 0, a[31:16] == 0, b[15:8] == 0, c[7:4] == 0, d[3:2] == 0, !e[1]};
endmodule
