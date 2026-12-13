// alu.v: the ALU of the flo64 processor, in stage 3 (execute).
//
//   Two 64-bit inputs, a and b, a carry in, two 64-bit outputs, y and y2, and four
//   flags out. No clock but the multiplier's (mul.v): the flags register is flags.v.
//
// ---------------------------------------------------------------- the flags
//   bit 0  C  carry       add: the carry out; subtract: 1 = no borrow (as the 6502);
//                         shift: the last bit shifted out
//   bit 1  Z  zero        the result is 0 (for a 128-bit shift: all 128 bits)
//   bit 2  N  negative    bit 63 of the result (for a 128-bit shift: bit 127)
//   bit 3  V  overflow    add/subtract: signed overflow; AND, OR, XOR, NOT: bit 62
//                         of the result (as the 6502's BIT gives bit 6); ASL: 2 * a
//                         overflows; LSL: a << n overflows (signed), i.e. the top
//                         n + 1 bits of a are not all equal; all other ops: 0
//
// ---------------------------------------------------------------- two b inputs, two results
// b feeds the adder (ADD .. SBC, RSB, RSC, CSUB, TADD, TSUB), the logic ops (AND, OR,
// XOR) and the 128-bit shifts: it can be a register of stage 3 (execute's s3). bo is
// the plain operand B: it feeds the shifter (the amount), the divider, the multiply
// step, the multiplier and TTAG, which never take a register of stage 3. So the long
// path from the registers of stage 3 does not go through them (timing).
//
// x2_data (the second write) takes ya only: its ops are all adder or logic ops.
//
// ya is y for the adder and the logic ops only (for others: the adder's sum), and
// flags_a the flags of the adder alone: what the writes of the registers of stage 3,
// the jumps and the addresses need, without the long ops behind them. flags_s are the
// flags of ya for all of those ops (the adder's, or for AND, OR, XOR: V = bit 62, C =
// cin): for those ops they are the same as y and flags, a few levels of logic sooner.
//
// When an op does not set C (logic ops, a shift by 0), C out is the carry in. So with
// cin = the C flag, C stays as it is even if the op's flags mask updates it.
//
// ---------------------------------------------------------------- the ops
//   op     name    y                               y2       C out
//   00000  ADD     a + b                           0        carry
//   00001  ADC     a + b + cin                     0        carry
//   00010  SUB     a - b                           0        no borrow
//   00011  SBC     a - b - (1 - cin)               0        no borrow
//   00100  AND     a & b                           0        cin
//   00101  OR      a | b                           0        cin
//   00110  XOR     a ^ b                           0        cin
//   00111  NOT     ~a                              0        cin
//   01000  LSL     a << b[5:0]                     0        last bit out (cin if 0)
//   01001  LSR     a >> b[5:0]                     0        last bit out (cin if 0)
//   01010  ASR     a >> b[5:0], sign kept          0        last bit out (cin if 0)
//   01011  ROR     a rotated right by b[5:0]       0        bit 63 of y (cin if 0)
//   01100  LSL64   {b, a} << 1       (y = low cell, y2 = high cell)    b[63]
//   01101  LSR64   {b, a} >> 1                                          a[0]
//   01110  ASR64   {b, a} >> 1, sign kept                               a[0]
//   01111  ROL64   {b, a} << 1, cin into bit 0                          b[63]
//   10000  ROR64   {b, a} >> 1, cin into bit 127                        a[0]
//   10001  CSUB    a - b if that needs no borrow,  0        1 = taken (no borrow),
//                  else a (unchanged)                       0 = not taken
//   10010  DIVS    r = {cin, a} (65 bits);         {0, q}   bit 63 of d, the bit
//                  q = (r >= b);                            shifted out
//                  d = q ? r - b : r[63:0];
//                  y = {d[62:0], 0}: d shifted left
//   10011  MUL     a * b, low cell                 high     cin
//                  (unsigned, 128 bits)            cell
//   10100  SMUL    a * b, low cell                 high     cin
//                  (signed, 128 bits)              cell
//   10101  ASL     a << 1, bit 63 kept:            0        a[62], the bit pushed
//                  {a[63], a[61:0], 0}                      out
//   10110  ROL     a rotated left by b[5:0]        0        bit 0 of y (cin if 0)
//   10111  ROLC    {a[62:0], cin}: rotate left     0        a[63]
//                  through the carry (65 bits)
//   11000  RORC    {cin, a[63:1]}: rotate right    0        a[0]
//                  through the carry (65 bits)
//   11001  MULS    w = a + (cin ? b : 0), 65 bits; {0, w[0]} cin
//                  y = w[64:1]: w shifted right
//   11010  RSB     b - a                           0        no borrow
//   11011  RSC     b - a - (1 - cin)               0        no borrow
//   11100  TADD    a + b (tagged, for LISP)        0        carry
//   11101  TSUB    a - b (tagged)                  0        no borrow
//   11110  TTAG    (a ^ b) & (b >> 8), low 8 bits  0        cin
//   11111  HIB     {sext b[31:24], a[23:0]}: bits  0        cin
//                  31..24 from b, sign-extended to 64 (LITH)
//  100000  CLZ     the number of leading 0 bits    0        cin
//                  of a (64 when a = 0)
//  100001  PCNT    the number of 1 bits in a       0        cin
//  100010  -       (flo64: ABS is two steps, see below)
//                  stays, V = 1)
//  100111  HIX     {a[39:0], b[23:0]}: 24 more     0        cin
//                  bits from b (LITX, flo64)
//  100011  -       (flo64: MIN, MAX, MINU, MAXU are two steps, see below)
//  100100  -
//  100101  -
//  100110  -
//   others: as ADD
//
// RSB and RSC are SUB and SBC with a and b the other way round: the adder inverts a
// instead of b (b - a = ~a + b + 1). SUBR and SBCR use them when the register, not T, is the destination
// (register = register - T), because a register of stage 3 (PSP, RSP, FP, TMPL,
// TMPH) can only come in on b. Their flags are those of SUB and SBC on (b, a).
//
// TADD and TSUB are ADD and SUB for LISP fixnums, whose low 2 bits are 00 (as
// SPARC's TADDcc, TSUBcc): V = 1 when the add / subtract overflows, or when the low
// 2 bits of a or b are not 00 (one of them is not a fixnum). So one branch on V
// takes both cases to the slow path. C, Z, N as ADD and SUB.
//
// HIB puts byte 3 of bo over a's (LITH: T[31:24] = a constant) and copies the new
// bit 31 into bits 63..32 (flo64); bo, as it is always a constant. HIX shifts a
// left by 24 and puts bo[23:0] below (LITX, flo64): no flags (decode's mask is 0). Z and N are those of y, C is cin, V is 0 (LITH sets no flags).
//
// TTAG tests a tag: b[15:8] is a mask, b[7:0] a value; y = (a ^ value) & mask, on the
// low 8 bits (0 above), so Z = 1 exactly when (a & mask) == value. N = 0, V = 0, C =
// cin.
//
// MULS is one step of a 64 x 64 multiply (shift and add): a = T (the high cell so
// far), b = S (the multiplicand), cin = TMPL[0] (the multiplier bit: add or not). The
// add's carry comes into bit 63 of y; w[0], the bit shifted out, goes into bit 63 of
// TMPL as TMPL shifts right (tmplh.v). Z and N are those of y, V is 0.
//
// ASL is 2* for signed numbers: the sign stays. V = 1 if 2 * a does not fit in 64
// bits (signed), i.e. a[63] != a[62]; Z, N are those of y.
//
// MUL and SMUL use the on-chip multipliers (mul.v). Their Z and N are those of the
// 128-bit product (Z: all 128 bits 0, N: bit 127), C is cin, V is 0.
//
// DIVS is one step of a 128 / 64 division: first the conditional subtract, then the
// shift. a = T (the remainder so far), b = S (the divisor), cin = the C flag (the bit
// the step before shifted out of T, so r has 65 bits and no bit is lost). y2[0] = q is
// the quotient bit; it goes into TMPL at the bottom as TMPL shifts left, and the bit
// coming out of TMPL goes into bit 0 of y (both in stage 3: tmplh.v). Z and N are
// those of y, V is 0.
//
// CSUB is the step of a division (restoring division): subtract when it fits. Its Z
// and N are those of y (what is kept); V is the overflow of the subtraction when it
// is taken, 0 when not.
//
// CLZ and PCNT work on a alone. CLZ counts the 0 bits above the highest 1 (64 for 0),
// PCNT the 1 bits. Z and N are those of y, C is cin. (They cost about 80 LUT at 64
// bits, so they stay.)
//
// flo64: ABS and MIN, MAX, MINU, MAXU are no longer ops of the ALU (they took about
// 280 LUT and 64 ALU cells at 64 bits). The sequencer issues them as two steps: a
// compare (SUB, flags only), then a select in execute (execute.v, d_res 9 and 10):
//   MIN  dst, src:  CMP dst, src;  dst = GT ? src : dst      (MAX: LT, MINU: HI, MAXU: CC)
//   ABS  dst, src:  CMP src, 0;    dst = MI ? 0 - src : src  (the RSB of step 2's ALU)
// Their flags are those of the compare.
//
// For the 128-bit shifts a is the low cell and b the high cell; they shift by one bit,
// through the carry for ROL64 / ROR64, so a 128-bit value can be shifted one bit per
// instruction (as in a multiply or divide done by the program).

//
// flo64: the ALU of flo32, widened to 64 bits. The op numbers are flo32's; the names
// LSL64 .. ROR64 stay, though they now shift 128 bits ({TMPH, TMPL}). HIX is new.

module alu (
    input  wire        clk,            // flo64: for the multiplier's output registers
    input  wire [5:0]  op,
    input  wire [63:0] a,
    input  wire [63:0] b,
    input  wire [63:0] bo,             // operand B: for the shifter, divider, multipliers, TTAG
    input  wire        cin,
    output reg  [63:0] y,
    output reg  [63:0] y2,
    output wire [3:0]  flags,          // {V, N, Z, C}
    output reg  [63:0] ya,             // y of the adder and logic ops only
    output wire [3:0]  flags_a,        // the flags of the adder: {V, N, Z, C}
    output wire [3:0]  flags_s         // the flags of ya (adder and logic ops)
);
    localparam [5:0] ADD = 6'd0,  ADC = 6'd1,  SUB = 6'd2,  SBC = 6'd3,
                     AND = 6'd4,  OR  = 6'd5,  XOR = 6'd6,  NOT = 6'd7,
                     LSL = 6'd8,  LSR = 6'd9,  ASR = 6'd10, ROR = 6'd11,
                     LSL64 = 6'd12, LSR64 = 6'd13, ASR64 = 6'd14,
                     ROL64 = 6'd15, ROR64 = 6'd16, CSUB = 6'd17, DIVS = 6'd18,
                     MUL = 6'd19, SMUL = 6'd20, ASL = 6'd21,
                     ROL = 6'd22, ROLC = 6'd23, RORC = 6'd24, MULS = 6'd25,
                     RSB = 6'd26, RSC = 6'd27, TADD = 6'd28, TSUB = 6'd29, TTAG = 6'd30, HIB = 6'd31,
                     CLZ = 6'd32, PCNT = 6'd33, HIX = 6'd39;      // 34 .. 38: free (flo32's ABS, MIN .. MAXU)

    // ---- the adder: a' + b' + c', for add and subtract. a - b = a + ~b + 1 inverts b;
    // the reverse subtract b - a = ~a + b + 1 (RSB, RSC) inverts a instead.
    wire        rev   = (op == RSB) | (op == RSC);
    wire        mm    = 1'b0;           // flo64: MIN .. MAXU are no longer ALU ops
    wire        sub   = (op == SUB) | (op == SBC) | (op == CSUB) | (op == TSUB) | mm;
    wire [63:0] a_in  = rev ? ~a : a;
    wire [63:0] b_in  = sub ? ~b : b;
    wire        c_in  = (op == ADC) | (op == SBC) | (op == RSC) ? cin : sub | rev;
    wire [64:0] sum   = {1'b0, a_in} + {1'b0, b_in} + {64'h0, c_in};
    wire        ovf   = (a_in[63] == b_in[63]) & (sum[63] != a_in[63]);

    // ---- the multiply step: add b if cin, then shift right (65 bits)
    wire [64:0] mul_w = {1'b0, a} + (cin ? {1'b0, bo} : 65'h0);

    // ---- the multiplier: the on-chip ones; prod is a tick late (MUL, SMUL: two steps)
    wire [127:0] prod;
    mul multiplier (.clk(clk), .a(a), .b(bo), .sgn(op == SMUL), .p(prod));

    // ---- the division step: 65 bits {cin, a} minus b if it fits, then shifted
    wire [64:0] div_r = {cin, a};
    wire [65:0] div_d = {1'b0, div_r} - {2'b00, bo};
    wire        div_q = !div_d[65];                           // no borrow: it fits
    wire [63:0] div_k = div_q ? div_d[63:0] : div_r[63:0];    // what is kept

    // ---- the 64-bit shifts by n = b[5:0]: one shifter to the right for all five, as
    // in flo32. A left shift or rotate is a right one of the bits in reverse order.
    function [63:0] reverse(input [63:0] x);
        integer i;
        for (i = 0; i < 64; i = i + 1) reverse[i] = x[63 - i];
    endfunction

    wire [5:0]  n     = bo[5:0];
    wire        left  = (op == LSL) | (op == ROL);
    wire [63:0] src   = left ? reverse(a) : a;
    wire [63:0] fill  = (op == ASR) ? {64{a[63]}} :
                        (op == ROR) | (op == ROL) ? src : 64'h0;
    // ({fill, src, 1'b0} >> n) as a funnel of six stages, by 32, 16, 8, 4, 2 and 1:
    // each stage keeps only the bits still needed (97, 81, 73, 69, 67, 65).
    wire [128:0] w129 = {fill, src, 1'b0};
    wire [96:0] fs0   = n[5] ? w129[128:32] : w129[96:0];
    wire [80:0] fs1   = n[4] ? fs0[96:16] : fs0[80:0];
    wire [72:0] fs2   = n[3] ? fs1[80:8]  : fs1[72:0];
    wire [68:0] fs3   = n[2] ? fs2[72:4]  : fs2[68:0];
    wire [66:0] fs4   = n[1] ? fs3[68:2]  : fs3[66:0];
    wire [64:0] shr   = n[0] ? fs4[65:1]  : fs4[64:0];
    wire [63:0] sh_y  = left ? reverse(shr[64:1]) : shr[64:1];
    wire        sh_c  = shr[0];                               // the last bit out

    // LSL's V: a << n overflows (signed) when the top n + 1 bits of a are not all equal
    wire [63:0] lsl_dif = a ^ {a[62:0], 1'b0};
    wire [63:0] lsl_top = ~(64'hFFFF_FFFF_FFFF_FFFF >> n);
    wire        lsl_v   = |(lsl_dif & lsl_top);


    // ---- CLZ, PCNT, as trees, 6 levels deep
    //
    // CLZ: each half says whether it is all 0s and how many 0s lead it; the upper half
    // wins unless it is all 0s, then it is its width + the lower half's count.
    wire [31:0] z1;  wire [31:0] c1;                     // 32 x 2 bits: 0 .. 1 (+ all 0)
    wire [15:0] z2;  wire [31:0] c2;                     // 16 x 4 bits: 0 .. 3
    wire [7:0]  z3;  wire [23:0] c3;                     //  8 x 8 bits: 0 .. 7
    wire [3:0]  z4;  wire [15:0] c4;                     //  4 x 16 bits: 0 .. 15
    wire [1:0]  z5;  wire [9:0]  c5;                     //  2 x 32 bits: 0 .. 31
    genvar g;
    generate
        for (g = 0; g < 32; g = g + 1) begin : clz1
            assign z1[g] = !(a[2*g+1] | a[2*g]);
            assign c1[g] = !a[2*g+1];                     // 1 when the upper bit is 0
        end
        for (g = 0; g < 16; g = g + 1) begin : clz2
            assign z2[g] = z1[2*g+1] & z1[2*g];
            assign c2[2*g +: 2] = z1[2*g+1] ? {1'b1, c1[2*g]} : {1'b0, c1[2*g+1]};
        end
        for (g = 0; g < 8; g = g + 1) begin : clz3
            assign z3[g] = z2[2*g+1] & z2[2*g];
            assign c3[3*g +: 3] = z2[2*g+1] ? {1'b1, c2[4*g +: 2]} : {1'b0, c2[4*g+2 +: 2]};
        end
        for (g = 0; g < 4; g = g + 1) begin : clz4
            assign z4[g] = z3[2*g+1] & z3[2*g];
            assign c4[4*g +: 4] = z3[2*g+1] ? {1'b1, c3[6*g +: 3]} : {1'b0, c3[6*g+3 +: 3]};
        end
        for (g = 0; g < 2; g = g + 1) begin : clz5
            assign z5[g] = z4[2*g+1] & z4[2*g];
            assign c5[5*g +: 5] = z4[2*g+1] ? {1'b1, c4[8*g +: 4]} : {1'b0, c4[8*g+4 +: 4]};
        end
    endgenerate
    wire [6:0]  clz_n = (z5[1] & z5[0]) ? 7'd64 :
                        z5[1] ? {2'b01, c5[4:0]} : {2'b00, c5[9:5]};

    // PCNT: pairs, then sums of 2, 4, 8, 16, 32 bits
    wire [63:0] p1;  wire [47:0] p2;  wire [31:0] p3;  wire [19:0] p4;  wire [11:0] p5;
    generate
        for (g = 0; g < 32; g = g + 1) begin : pc1
            assign p1[2*g +: 2] = {1'b0, a[2*g]} + {1'b0, a[2*g+1]};                  // 0 .. 2
        end
        for (g = 0; g < 16; g = g + 1) begin : pc2
            assign p2[3*g +: 3] = {1'b0, p1[4*g +: 2]} + {1'b0, p1[4*g+2 +: 2]};       // 0 .. 4
        end
        for (g = 0; g < 8; g = g + 1) begin : pc3
            assign p3[4*g +: 4] = {1'b0, p2[6*g +: 3]} + {1'b0, p2[6*g+3 +: 3]};       // 0 .. 8
        end
        for (g = 0; g < 4; g = g + 1) begin : pc4
            assign p4[5*g +: 5] = {1'b0, p3[8*g +: 4]} + {1'b0, p3[8*g+4 +: 4]};       // 0 .. 16
        end
        for (g = 0; g < 2; g = g + 1) begin : pc5
            assign p5[6*g +: 6] = {1'b0, p4[10*g +: 5]} + {1'b0, p4[10*g+5 +: 5]};     // 0 .. 32
        end
    endgenerate
    wire [6:0]  pcnt_n = {1'b0, p5[5:0]} + {1'b0, p5[11:6]};                           // 0 .. 64

    // The result in two parts: y_old for the ops 0 .. 31, y_new for CLZ, PCNT, HIX (op[5]),
    // as in flo32.
    reg [63:0] y_old, y_new;
    reg c, v;
    always @* begin
        y_old = 64'h0; y2 = 64'h0; c = cin; v = 1'b0;
        case (op)
        ADD, ADC, SUB, SBC, RSB, RSC: begin y_old = sum[63:0]; c = sum[64]; v = ovf; end
        AND:   begin y_old = a & b; v = y_old[62]; end
        OR:    begin y_old = a | b; v = y_old[62]; end
        XOR:   begin y_old = a ^ b; v = y_old[62]; end
        NOT:   begin y_old = ~a; v = y_old[62]; end
        LSL, LSR, ASR, ROR, ROL:
               begin y_old = sh_y; if (n != 0) c = sh_c; v = (op == LSL) & lsl_v; end
        ROLC:  begin y_old = {a[62:0], cin}; c = a[63]; end
        RORC:  begin y_old = {cin, a[63:1]}; c = a[0];  end
        MULS:  begin y_old = mul_w[64:1]; y2 = {63'h0, mul_w[0]}; end
        LSL64: begin {y2, y_old} = {b[62:0], a, 1'b0};      c = b[63]; end
        ROL64: begin {y2, y_old} = {b[62:0], a, cin};       c = b[63]; end
        LSR64: begin {y2, y_old} = {1'b0, b, a[63:1]};      c = a[0];  end
        ASR64: begin {y2, y_old} = {b[63], b, a[63:1]};     c = a[0];  end
        ROR64: begin {y2, y_old} = {cin, b, a[63:1]};       c = a[0];  end
        CSUB:  begin c = sum[64]; y_old = c ? sum[63:0] : a; v = c & ovf; end
        DIVS:  begin y_old = {div_k[62:0], 1'b0}; y2 = {63'h0, div_q}; c = div_k[63]; end
        MUL, SMUL: begin y_old = prod[63:0]; y2 = prod[127:64]; end
        ASL:   begin y_old = {a[63], a[61:0], 1'b0}; c = a[62]; v = a[63] ^ a[62]; end
        TADD, TSUB: begin y_old = sum[63:0]; c = sum[64]; v = ovf | (|{a[1:0], b[1:0]}); end
        TTAG:  begin y_old = {56'h0, (a[7:0] ^ bo[7:0]) & bo[15:8]}; end
        HIB:   begin y_old = {{32{bo[31]}}, bo[31:24], a[23:0]}; end
        default: begin y_old = sum[63:0]; c = sum[64]; v = ovf; end
        endcase
    end

    // the new ops and their flags {V, N, Z}: Z and N of the result, from the inputs
    wire        a_zero = (a == 64'h0);
    reg  [2:0]  f_new;
    always @*
        case (op)
            CLZ:     begin y_new = {57'h0, clz_n};  f_new = {2'b00, a[63]};  end   // 0 only for a 1 on top
            PCNT:    begin y_new = {57'h0, pcnt_n}; f_new = {2'b00, a_zero}; end
            HIX:     begin y_new = {a[39:0], bo[23:0]}; f_new = 3'b000; end         // LITX: no flags
            default: begin y_new = 64'h0; f_new = 3'b000; end                       // (34 .. 38: free)
        endcase

    always @* y = op[5] ? y_new : y_old;

    wire wide = ((op >= LSL64) & (op <= ROR64)) | (op == MUL) | (op == SMUL);
    wire z    = wide ? ({y2, y_old} == 128'h0) : (y_old == 64'h0);
    wire neg  = wide ? y2[63] : y_old[63];

    assign flags = op[5] ? {f_new, cin} : {v, neg, z, c};

    // the short result: the adder and the logic ops
    always @*
        case (op)
            AND:     ya = a & b;
            OR:      ya = a | b;
            XOR:     ya = a ^ b;
            default: ya = sum[63:0];
        endcase
    assign flags_a = {ovf, sum[63], sum[63:0] == 64'h0, sum[64]};
    wire   logic_op = (op == AND) | (op == OR) | (op == XOR);
    assign flags_s = logic_op ? {ya[62], ya[63], ya == 64'h0, cin} : flags_a;
endmodule
