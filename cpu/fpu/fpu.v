// fpu.v: the floating-point stages of the flo64 processor, beside stages 4 and 5; with the divider
// (divide.v), the status FST, and the bits that say which registers wait for a result. What the operations give:
// ../fpu.md; how execute works with it: ../cpu.md, "The floating-point stages".
//
//   op   0 FSQRT  1 FNEG  2 FABS  3 ITOF  4 .. 7 FTOI, FTOIZ, FTOID, FTOIU  8 FWIDE  9 FNARROW
//        16 FADD  17 FSUB  18 FMUL  19 FDIV  20 FCMP  21 FMIN  22 FMAX
//        24 FMA (c + a * b)  25 FMS (a * b - c)  26 FNMA (c - a * b)
//        32 + n   a whole division (divide.v)
//
// ---------------------------------------------------------------- the stages
//   Execute's operands go into ra, rb in every tick; nothing else of the FPU hangs on execute's long ways.
//   An operation begins with go, when execute passes the instruction on. A new one can come every tick,
//   and none ever waits.
//     1  unpack, the special numbers, the exponents; the four products of a multiply
//     2  the products added; c shifted to its place beside a * b
//     3  a * b + c, and c - a * b; the one that is not negative
//     4  how many leading zeros
//     5  shifted left by them
//     6  rounded, packed; at its end the result is in w_data, and is written and passed on in the next tick
//   Everything is one a * b + c, exact to the last bit until it is rounded in stage 6:
//     FADD  a * 1 + b        FMUL  a * b + 0        the others: only a c, no product.
//   FDIV and FSQRT begin in stage 1 as all others; it starts the divider, and the quotient comes back
//   into stage 2 when that has a free tick.
//
//   The field of stages 2 to 5 has 164 bits:
//     163 .. 100   a 64-bit c, shifted right by sh       (a float's mantissa: 163 .. 111)
//     108 .. 3     a * b;   3 bits more, for a c just below a very small a * b
//   ef = the exponent of bit 163. A c too far down is only a 1 in sticky. An a * b too far down stays
//   at its place: there it is below half of c's last bit, as it really is.
//   Denormals need nothing special: the shift of stage 5 ends at the smallest exponent.
//
// ---------------------------------------------------------------- trials
//   With an exception enabled execute first sends the operation as a trial (try_): it writes nothing. t_done = 1 for
//   a tick with its flags t_flags. If only NV or DZ are enabled that comes from stage 1 already.
//
// ---------------------------------------------------------------- kill
//   A fault in stage 4 in an operation's first tick here is its own (FADD's pop past the stack's limit):
//   the operation is thrown away. Faults of older instructions come before go.

module fpu (
    input  wire        clk,
    input  wire        reset,

    // ---- from execute
    input  wire [63:0] a,
    input  wire [63:0] b,
    input  wire [5:0]  op,
    input  wire        load_c,         // a is the c of the next FMA
    input  wire        go,
    input  wire        try_,
    input  wire [5:0]  rd,
    input  wire        kill,
    input  wire        fast_go,        // FNEG, FABS, FCMP, FMIN, FMAX passes on (its NV)

    output wire        div_busy,
    output wire        busy,           // something may still change FST
    output wire [35:0] pend,           // r0 .. r31, T, S, R, L: a result is on its way
    output reg         t_done,
    output reg  [4:0]  t_flags,

    // ---- the result
    output reg         w_en,
    output reg  [5:0]  w_sel,
    output reg  [63:0] w_data,

    // ---- FNEG, FABS, FCMP, FMIN, FMAX: a tick after the operands are there
    output wire [63:0] fast,
    output wire [3:0]  fast_flags,     // {V, N, Z, C}

    // ---- FST
    input  wire        fst_we,
    input  wire [12:0] fst_d,
    output reg  [12:0] fst             // {enables, 000, flags}: NV DZ OF UF NX
);
    localparam [2:0] SP_NAN = 1, SP_INF = 2, SP_ZERO = 3, SP_IBIG = 4;      // the special results

    // ================================================================ the operands
    reg  [63:0] ra, rb, rc;
    reg         c_next, v1, t1, g1;
    reg  [5:0]  op1, rd1;
    wire        stop = kill & v1 & !t1;
    always @(posedge clk) begin
        ra <= a; rb <= b; op1 <= op; rd1 <= rd;
        c_next <= load_c;
        if (c_next) rc <= ra;
        v1 <= !reset & (go | try_);
        t1 <= try_;
        g1 <= !reset & go;
    end

    // ================================================================ the fast ones: from ra, rb
    wire a_max = (ra[62:52] == 11'h7FF), b_max = (rb[62:52] == 11'h7FF);
    wire a_low = (ra[51:0] == 52'd0),    b_low = (rb[51:0] == 52'd0);
    wire a_nan = a_max & !a_low,         b_nan = b_max & !b_low;
    wire a_sig = a_nan & !ra[51],        b_sig = b_nan & !rb[51];
    wire a_zero = (ra[62:52] == 0) & a_low, b_zero = (rb[62:52] == 0) & b_low;
    wire below = (ra[62:0] < rb[62:0]), same = (ra[62:0] == rb[62:0]);
    wire first = (ra[63] ^ rb[63]) ? ra[63] : ra[63] ? !below & !same : below;     // a < b, and -0 < +0
    wire equal = (a_zero & b_zero) | (same & (ra[63] == rb[63]));
    wire apart = a_nan | b_nan;
    assign fast_flags = {apart, !apart & !equal & first, !apart & equal, apart | equal | !first};
    wire pick_a = b_nan | (!a_nan & (first ^ op1[1]));                             // 21 FMIN, 22 FMAX
    assign fast = !op1[4]          ? {op1[0] & !ra[63], ra[62:0]} :                // 1 FNEG, 2 FABS
                  (a_nan & b_nan)  ? 64'h7FF8_0000_0000_0000 : pick_a ? ra : rb;
    wire is_fast = !op1[5] & ((op1 == 6'd1) | (op1 == 6'd2) | (op1[4] & op1[2]));
    wire fast_nv = op1[4] & (a_sig | b_sig);
    reg  late_nv;
    always @(posedge clk) late_nv <= !reset & fast_go & fast_nv;

    // ================================================================ stage 1
    wire is_whole = op1[5];
    wire is_sqrt  = (op1 == 6'd0), is_itof = (op1 == 6'd3), is_ftoi = (op1[5:2] == 4'b0001);
    wire is_wide  = (op1 == 6'd8), is_narrow = (op1 == 6'd9), is_div = (op1 == 6'd19);
    wire is_add   = (op1[5:1] == 5'b01000), is_mul = (op1 == 6'd18), is_fma = (op1[5:3] == 3'b011);
    wire product  = is_add | is_mul | is_fma;

    // a * b + c
    wire [63:0] mb = is_add ? 64'h3FF0_0000_0000_0000 : rb;
    wire [63:0] mc = is_add ? rb : is_fma ? rc : 64'd0;
    wire        a_hid = (ra[62:52] != 0), b_hid = (mb[62:52] != 0), c_hid = (mc[62:52] != 0);
    wire [52:0] am = {a_hid, ra[51:0]}, bm = {b_hid, mb[51:0]}, cm = {c_hid, mc[51:0]};
    wire        m_zero = (mb[62:0] == 63'd0);
    wire        m_inf  = !is_add & b_max & b_low;
    wire        c_max  = (mc[62:52] == 11'h7FF), c_low = (mc[51:0] == 52'd0);
    wire        c_inf  = c_max & c_low, c_nan = c_max & !c_low, c_sig = c_nan & !mc[51];
    wire        a_inf  = a_max & a_low;
    wire        s_p    = ra[63] ^ mb[63] ^ (op1 == 6'd26);
    wire        s_c    = is_mul ? s_p : mc[63] ^ (op1 == 6'd17) ^ (op1 == 6'd25);
    wire        p_zero = a_zero | m_zero;
    wire        p_inf  = a_inf | m_inf;
    wire [12:0] ea = {2'b00, ra[62:53], ra[52] | !a_hid}, eb = {2'b00, mb[62:53], mb[52] | !b_hid};
    wire [12:0] ec = {2'b00, mc[62:53], mc[52] | !c_hid};
    wire [12:0] ep = ea + eb - 13'd967;                        // the exponent of bit 163 (- 1023 + 56)
    wire [12:0] over = ep - ec;                                // how much further down c is
    wire        c_top = p_zero | over[12];

    // only a c, with 64 bits: a conversion, or the divider's result
    wire        d_ready, d_s, d_st, d_trial;
    wire [63:0] d_m;
    wire [12:0] d_e;
    wire [5:0]  d_rd;
    wire        d_take = d_ready & !v1;
    wire [63:0] i_abs  = ra[63] ? 64'd0 - ra : ra;
    wire [63:0] one_m  = !v1 ? d_m : is_itof ? i_abs :
                         is_wide ? {ra[30:23] != 0, ra[22:0], 40'd0} : {a_hid, ra[51:0], 11'd0};
    wire [12:0] one_e  = !v1 ? d_e : is_itof ? 13'd1086 :
                         is_wide ? {5'd0, ra[30:24], ra[23] | (ra[30:23] == 0)} + 13'd896 : ea;
    wire        one_s  = !v1 ? d_s : is_wide ? ra[31] : ra[63];
    wire [12:0] lowest = (v1 & is_ftoi) ? 13'd1086 : (v1 & is_narrow) ? 13'd897 : 13'd1;
    wire [12:0] under  = lowest - one_e;
    wire        fits   = under[12] | (under == 13'd0);         // nothing to shift

    // the special numbers
    wire        w_max  = (ra[30:23] == 8'hFF), w_low = (ra[22:0] == 23'd0);
    reg  [2:0]  sp;
    reg         sp_s, nv, dz;
    always @* begin
        sp = 3'd0; sp_s = 1'b0; nv = 1'b0; dz = 1'b0;
        if (product) begin
            nv = a_sig | (!is_add & b_sig) | c_sig | (a_zero & m_inf) | (a_inf & m_zero)
               | (p_inf & c_inf & (s_p != s_c) & !a_nan & (is_add | !b_nan));
            if (nv | a_nan | (!is_add & b_nan) | c_nan) sp = SP_NAN;
            else if (p_inf) begin sp = SP_INF; sp_s = s_p; end
            else if (c_inf) begin sp = SP_INF; sp_s = s_c; end
        end else if (is_div) begin
            nv = a_sig | b_sig | (a_zero & b_zero) | (a_inf & b_max & b_low);
            sp_s = ra[63] ^ rb[63];
            if (nv | a_nan | b_nan)            begin sp = SP_NAN; sp_s = 1'b0; end
            else if (a_inf)                    sp = SP_INF;
            else if (a_zero | (b_max & b_low)) sp = SP_ZERO;
            else if (b_zero)                   begin sp = SP_INF; dz = 1'b1; end
        end else if (is_sqrt) begin
            nv = a_sig | (ra[63] & !a_zero & !a_nan);
            if (nv | a_nan)  sp = SP_NAN;
            else if (a_zero) begin sp = SP_ZERO; sp_s = ra[63]; end
            else if (a_inf)  sp = SP_INF;
        end else if (is_ftoi) begin
            if (a_nan)       begin sp = SP_ZERO; nv = 1'b1; end
            else if ((ra[62:52] >= 11'd1086) & !(ra == 64'hC3E0_0000_0000_0000))
                             begin sp = SP_IBIG; sp_s = ra[63]; nv = 1'b1; end
        end else if (is_narrow) begin
            nv = a_sig;
            if (a_nan)       sp = SP_NAN;
            else if (a_inf)  begin sp = SP_INF; sp_s = ra[63]; end
        end else if (is_wide) begin
            nv = w_max & !w_low & !ra[22];
            if (w_max)       begin sp = w_low ? SP_INF : SP_NAN; sp_s = w_low & ra[31]; end
        end else if (is_fast) nv = fast_nv;
    end

    // sp != 0, but early
    wire special = product ? a_max | (!is_add & b_max) | c_max :
                   is_div  ? a_max | b_max | a_zero | b_zero :
                   is_sqrt ? a_max | a_zero | ra[63] :
                   is_ftoi ? (ra[62:52] >= 11'd1086) & !(ra == 64'hC3E0_0000_0000_0000) :
                   is_narrow ? a_max : is_wide & w_max;
`ifdef FLO64_SIM
    always @(posedge clk) if (v1 & (special !== (sp != 3'd0))) $display("fpu: special is wrong, op %h %h %h %h, 1 wrong", op1, ra, rb, rc);
`endif
    wire early   = t1 & (special | is_fast | (fst[10:8] == 3'd0));             // a trial that ends here
    wire to_div  = is_whole | ((is_sqrt | is_div) & !special);
    wire v1_on   = v1 & !stop & !early;
    wire d_start = v1_on & to_div;

    reg         v2, t2, whole2, narrow2, sub2, sticky2, s2_p, s2_c, sps2, hasp2;
    reg  [1:0]  mode2;
    reg  [5:0]  rd2;
    reg  [2:0]  sp2;
    reg  [4:0]  fl2;
    reg  [63:0] m2;
    reg  [7:0]  sh2;
    reg  [12:0] ef2;
    reg  [60:0] p00;
    reg  [60:0] p10;
    reg  [43:0] p01, p11;
    reg  [52:0] pt;
    // 26 x 35 bits, signed with a 0 on top, as in ../stage3/mul.v: two DSP blocks each
    wire signed [26:0] a0 = {1'b0, am[25:0]}, a1 = {1'b0, am[51:26]};
    wire signed [35:0] b0 = {1'b0, bm[34:0]}, b1 = {18'd0, bm[52:35]};
    wire signed [62:0] m00 = a0 * b0, m10 = a1 * b0, m01 = a0 * b1, m11 = a1 * b1;
    always @(posedge clk) begin
        v2      <= !reset & ((v1_on & !to_div) | d_take);
        t2      <= v1 ? t1 : d_trial;
        rd2     <= v1 ? rd1 : d_rd;
        whole2  <= v1 & is_ftoi;
        narrow2 <= v1 & is_narrow;
        mode2   <= op1[1:0];
        sp2     <= v1 ? sp : 3'd0;
        sps2    <= sp_s;
        fl2     <= v1 ? {nv, dz, 3'b000} : 5'd0;
        hasp2   <= v1 & product;
        if (v1 & product) begin
            m2  <= {cm, 11'd0};
            s2_p <= s_p; s2_c <= s_c; sub2 <= s_p ^ s_c; sticky2 <= 1'b0;
            ef2 <= c_top ? ec : ep;
            sh2 <= c_top ? 8'd0 : (over > 13'd164) ? 8'd164 : over[7:0];
        end else begin
            m2  <= one_m;
            s2_p <= one_s; s2_c <= one_s; sub2 <= 1'b0; sticky2 <= !v1 & d_st;
            ef2 <= fits ? one_e : lowest;
            sh2 <= fits ? 8'd0 : (under > 13'd164) ? 8'd164 : under[7:0];
        end
        p00 <= m00[60:0]; p10 <= m10[60:0]; p01 <= m01[43:0]; p11 <= m11[43:0];
        pt  <= am[52] ? bm : 53'd0;
    end

    wire        d_busy, i_ready, i_take, i_more;
    wire [5:0]  i_sel;
    wire [63:0] i_data;
    divide div (
        .clk(clk), .reset(reset), .start(d_start), .op(op1), .a(ra), .b(rb), .rd(rd1), .trial(t1), .busy(d_busy),
        .f_ready(d_ready), .f_take(d_take), .f_m(d_m), .f_e(d_e), .f_s(d_s), .f_st(d_st), .o_rd(d_rd), .o_trial(d_trial),
        .i_ready(i_ready), .i_take(i_take), .i_sel(i_sel), .i_data(i_data), .i_more(i_more));
    wire        to_div_op = is_whole | is_sqrt | is_div;
    assign div_busy = d_busy | (v1 & to_div_op);

    // ================================================================ stage 2
    wire [105:0] sum_a = {1'b0, p11, p00} + {19'd0, p10, 26'd0};
    wire [105:0] sum_b = {27'd0, p01, 35'd0} + {1'b0, pt, 52'd0};
    wire [163:0] placed;
    wire         lost;
    down164 down (.v({m2, 100'd0}), .n(sh2), .y(placed), .lost(lost));
    reg          v3, t3, whole3, narrow3, sub3, sticky3, s3_p, s3_c, sps3;
    reg  [1:0]   mode3;
    reg  [5:0]   rd3;
    reg  [2:0]   sp3;
    reg  [4:0]   fl3;
    reg  [12:0]  ef3;
    reg  [105:0] p3;
    reg  [163:0] c3;
    always @(posedge clk) begin
        v3 <= !reset & v2; t3 <= t2; rd3 <= rd2; whole3 <= whole2; narrow3 <= narrow2; mode3 <= mode2;
        sp3 <= sp2; sps3 <= sps2; fl3 <= fl2; ef3 <= ef2; sub3 <= sub2; s3_p <= s2_p; s3_c <= s2_c;
        p3 <= hasp2 ? sum_a + sum_b : 106'd0;
        c3 <= placed; sticky3 <= sticky2 | lost;
    end

    // ================================================================ stage 3
    // a * b ends at bit 108. So only the 109 bits below need an adder; what is above is c's, unchanged, 1 more or 1 less.
    wire [108:0] pw   = {p3, 3'd0};
    wire [108:0] low  = c3[108:0];
    wire [54:0]  high3 = c3[163:109];
    // with sticky c is a little more than c3: 1 less
    // (kept: Gowin would put the 1 more or less behind the late choice, as a long row of LUTs)
    // (the carry goes in through an extra bit at the bottom: Gowin makes a second, slow row of LUTs for a third summand)
    wire [110:0] up_  /* synthesis syn_keep = 1 */ = {1'b0, pw, 1'b1} + {1'b0, low ^ {109{sub3}}, sub3 & !sticky3};
    wire [109:0] up   = up_[110:1];
    wire [109:0] back /* synthesis syn_keep = 1 */ = {1'b0, low} - {1'b0, pw};                   // bit 109: a * b is larger than c's low part
    wire         turn = sub3 & ((|high3) | !up[109]);              // c is the larger one
    wire [54:0]  more /* synthesis syn_keep = 1 */ = high3 + 55'd1;
    wire [54:0]  less /* synthesis syn_keep = 1 */ = high3 - 55'd1;
    reg          v4, t4, whole4, narrow4, sticky4, s4, sps4;
    reg  [1:0]   mode4;
    reg  [5:0]   rd4;
    reg  [2:0]   sp4;
    reg  [4:0]   fl4;
    reg  [12:0]  ef4;
    reg  [163:0] f4;
    reg          sub4;
    always @(posedge clk) begin
        v4 <= !reset & v3; t4 <= t3; rd4 <= rd3; whole4 <= whole3; narrow4 <= narrow3; mode4 <= mode3;
        sp4 <= sp3; sps4 <= sps3; fl4 <= fl3; ef4 <= ef3; sticky4 <= sticky3; sub4 <= sub3;
        s4 <= turn ? s3_c : s3_p;
        f4[108:0]   <= turn ? back[108:0] : up[108:0];
        f4[163:109] <= !sub3 ? (up[109] ? more : high3) : !turn ? 55'd0 : back[109] ? less : high3;
    end

    // ================================================================ stage 4
    wire [6:0]  z2, z1, z0;
    lead64 l2 (.v(f4[163:100]), .n(z2));
    lead64 l1 (.v(f4[99:36]), .n(z1));
    lead64 l0 (.v({f4[35:0], 28'd0}), .n(z0));
    wire [7:0]  zeros = !z2[6] ? {1'b0, z2} : !z1[6] ? 8'd64 + {1'b0, z1} : 8'd128 + {1'b0, z0};
    wire        none  = z2[6] & z1[6] & z0[6];
    wire [12:0] room  = ef4 - (narrow4 ? 13'd897 : 13'd1);         // no further than to the smallest exponent
    wire [7:0]  left  = whole4 ? 8'd0 : (room < {5'd0, zeros}) ? room[7:0] : zeros;
    reg          v5, t5, whole5, narrow5, sticky5, s5, sps5, zero5;
    reg  [1:0]   mode5;
    reg  [5:0]   rd5;
    reg  [2:0]   sp5;
    reg  [4:0]   fl5;
    reg  [12:0]  ef5;
    reg  [163:0] f5;
    reg  [7:0]   left5;
    always @(posedge clk) begin
        v5 <= !reset & v4; t5 <= t4; rd5 <= rd4; whole5 <= whole4; narrow5 <= narrow4; mode5 <= mode4;
        sp5 <= sp4; sps5 <= sps4; fl5 <= fl4; ef5 <= ef4; sticky5 <= sticky4; f5 <= f4; left5 <= left;
        zero5 <= none & !sticky4;
        s5    <= s4 & !(none & !sticky4 & sub4);                   // x - x = +0
    end

    // ================================================================ stage 5
    wire [163:0] high = f5 << left5;
    reg          v6, t6, whole6, narrow6, s6, sps6, zero6, half6, more6, tiny6;
    reg  [1:0]   mode6;
    reg  [5:0]   rd6;
    reg  [2:0]   sp6;
    reg  [4:0]   fl6;
    reg  [12:0]  e6;                                               // the exponent - 1
    reg  [63:0]  m6;                                               // the bits that stay, at the right end
    always @(posedge clk) begin
        v6 <= !reset & v5; t6 <= t5; rd6 <= rd5; whole6 <= whole5; narrow6 <= narrow5; mode6 <= mode5;
        sp6 <= sp5; sps6 <= sps5; fl6 <= fl5; s6 <= s5; zero6 <= zero5;
        e6    <= ef5 - {5'd0, left5} - (narrow5 ? 13'd897 : 13'd1);
        tiny6 <= !high[163];
        m6    <= whole5 ? high[163:100] : narrow5 ? {40'd0, high[163:140]} : {11'd0, high[163:111]};
        half6 <= whole5 ? high[99] : narrow5 ? high[139] : high[110];
        more6 <= sticky5 | (|high[98:0]) | (!whole5 & (|high[109:99])) | (narrow5 & (|high[138:110]));
    end

    // ================================================================ stage 6
    wire         inexact = half6 | more6;
    reg          inc;
    always @*
        if (!whole6) inc = half6 & (more6 | m6[0]);
        else case (mode6)
            2'd0:    inc = half6 & (more6 | m6[0]);
            2'd1:    inc = 1'b0;
            2'd2:    inc = s6 & inexact;
            default: inc = !s6 & inexact;
        endcase
    // the mantissa's top bit adds 1 to the exponent, and so does rounding up to the next power of 2
    wire [63:0]  base   = whole6 ? 64'd0 : narrow6 ? {32'd0, e6[8:0], 23'd0} : {e6[11:0], 52'd0};
    wire         minus  = whole6 & s6;                             // -(m + inc) = ~m + 1 - inc
    wire [64:0]  sum6   = {base, 1'b1} + {m6 ^ {64{minus}}, inc ^ minus};
    wire [63:0]  packed_ = sum6[64:1];
    wire         big    = !whole6 & !zero6 & (narrow6 ? (e6 >= 13'd254) | (packed_[31:23] >= 9'd255)
                                                      : (e6 >= 13'd2046) | (packed_[63:52] >= 12'd2047));
    wire         inf    = (sp6 == SP_INF) | ((sp6 == 3'd0) & big);
    wire         sign   = (sp6 == 3'd0) ? s6 : sps6;
    wire [63:0]  value  =
        (sp6 == SP_NAN)  ? (narrow6 ? 64'h7FC0_0000 : 64'h7FF8_0000_0000_0000) :
        inf              ? (narrow6 ? {32'd0, sign, 31'h7F80_0000} : {sign, 63'h7FF0_0000_0000_0000}) :
        (sp6 == SP_IBIG) ? {sign, {63{!sign}}} :
        ((sp6 == SP_ZERO) | zero6) ? (narrow6 ? {32'd0, sign, 31'd0} : {sign & !whole6, 63'd0}) :
        whole6           ? packed_ :
        narrow6          ? {32'd0, sign, packed_[30:0]} : {sign, packed_[62:0]};
    wire [4:0]   flags  = (sp6 != 3'd0) ? fl6 :
                          {2'b00, big, !whole6 & tiny6 & inexact, inexact | big};

    assign i_take = i_ready & !v6;
    always @(posedge clk) begin
        w_en   <= !reset & ((v6 & !t6) | i_take);
        w_sel  <= v6 ? rd6 : i_sel;
        w_data <= v6 ? value : i_data;
        t_done  <= !reset & ((v6 & t6) | (v1 & early));
        t_flags <= (v1 & early) ? {nv, dz, 3'b000} : flags;
        if (reset)       fst <= 13'd0;
        else if (fst_we) fst <= {fst_d[12:8], 3'd0, fst_d[4:0]};
        else             fst[4:0] <= fst[4:0] | (flags & {5{v6 & !t6}}) | {late_nv & !kill, 4'd0};
    end
    assign busy = v1 | v2 | v3 | v4 | v5 | v6 | d_busy | late_nv;

    // ================================================================ the registers that wait
    function [35:0] which(input [5:0] sel); which = sel[5] ? {{32'd0, 4'd1} << sel[1:0], 32'd0} : 36'd1 << sel[4:0]; endfunction
    wire [35:0] s_bit = 36'h2_0000_0000;
    // go is late, so the newest one is not written into the register: it is added from stage 1
    reg  [35:0] older, newest;
    always @(posedge clk) newest <= which(rd) | (s_bit & {36{op[5] & op[3]}});     // DIVMOD: S too
    assign pend = older | (newest & {36{g1}});
    always @(posedge clk)
        if (reset) older <= 36'd0;
        else older <= pend & ~(which(w_sel) & {36{w_en}}) & ~(newest & {36{stop}});
endmodule

// 164 bits shifted right by 0 .. 164; lost: a 1 fell out
module down164 (
    input  wire [163:0] v,
    input  wire [7:0]   n,
    output wire [163:0] y,
    output wire         lost
);
    wire [163:0] a = n[7] ? {128'd0, v[163:128]} : v;
    wire [163:0] b = n[6] ? {64'd0, a[163:64]} : a;
    wire [163:0] c = n[5] ? {32'd0, b[163:32]} : b;
    wire [163:0] d = n[4] ? {16'd0, c[163:16]} : c;
    wire [163:0] e = n[3] ? {8'd0, d[163:8]} : d;
    wire [163:0] f = n[2] ? {4'd0, e[163:4]} : e;
    wire [163:0] g = n[1] ? {2'd0, f[163:2]} : f;
    assign y    = n[0] ? {1'd0, g[163:1]} : g;
    assign lost = (n[7] & (|v[127:0])) | (n[6] & (|a[63:0])) | (n[5] & (|b[31:0])) | (n[4] & (|c[15:0]))
                | (n[3] & (|d[7:0])) | (n[2] & (|e[3:0])) | (n[1] & (|f[1:0])) | (n[0] & g[0]);
endmodule
