// alu.v: the ALU of the flo64 processor, in stage 3 (execute). No clock.
//
//   Two 64-bit inputs, a and b, the carry flag cin and TMPL (for DIVS, MULS); the
//   result y, TMPL's new value tmpl_y, and four flags. The operations are those of
//   ../isa.md. The multiplier (mul.v) stands beside it, as it takes 3 ticks.
//
//   The operation comes as control wires, ctl, which aluctl (below) makes from op.
//   aluctl belongs into decode, with ctl in a register between the two stages, so
//   that no decoding is on execute's long paths.
//
// ---------------------------------------------------------------- the ops
//   op       name    y                                      C out
//   00_0000  ADD     a + b                                  carry
//   00_0001  ADC     a + b + cin                            carry
//   00_0010  SUB     a - b                                  no borrow
//   00_0011  SBC     a - b - (1 - cin)                      no borrow
//   00_0100  TADD    a + b; V also when a or b is no fixnum carry
//   00_0101  CSUB    a - b if a >= b (unsigned), else a     1: subtracted
//   00_0110  TSUB    a - b; V also when a or b is no fixnum no borrow
//   00_0111  DIVS    one step of a division (below)         d[63]
//   00_1000  AND     a & b                                  cin
//   00_1001  OR      a | b                                  cin
//   00_1010  XOR     a ^ b                                  cin
//   00_1011  INV     ~a                                     cin
//   00_1100  RSB     b - a (NEG: b = 0)                     no borrow
//   00_1101  RSC     b - a - (1 - cin)                      no borrow
//   00_1110  MULS    one step of a multiply (below)         cin
//   00_1111  TTAG    (a ^ value) & mask, 8 bits; mask       cin
//                    = b[7:0], value = b[15:8]
//   01_0kkk          the shifts, kind kkk (shifter.v);      last bit out
//                    n = b[5:0]
//   10_0000  CLZ     (count.v)                              cin
//   10_0001  PCNT                                           cin
//   others: any result
//
//   DIVS: a = T, b = S:  q = {cin, a} >= b, d = q ? {cin, a} - b : a (64 bits),
//         y = {d[62:0], tmpl[63]}, tmpl_y = {tmpl[62:0], q}
//   MULS: a = T, b = S:  w = tmpl[0] ? a + b : a (65 bits),
//         y = w[64:1], tmpl_y = {w[0], tmpl[63:1]}
//
// ---------------------------------------------------------------- the flags
//   {V, N, Z, C}. Z: y = 0; N: y[63]; V: signed overflow of the adder's ops (CSUB: 0 when
//   it did not subtract), LSL's and ASL's of the shifter, else 0. Which flags an
//   instruction takes is up to decode's mask (flags.v).
//   DIVS gives only C, MULS none, TTAG only Z; the others of these are any value.
//   Z is worked out for each source on its own and chosen after that, so it does not
//   wait for the big result mux. The adder's Z does not wait for the carry either:
//   a + b + c = 0 exactly when a ^ b = ((a | b) << 1) | c.

module aluctl (
    input  wire [5:0]  op,
    output wire [18:0] ctl
);
    localparam [3:0] ADC = 4'h1, SUB = 4'h2, SBC = 4'h3, TADD = 4'h4, CSUB = 4'h5,
                     TSUB = 4'h6, DIVS = 4'h7, RSB = 4'hC, RSC = 4'hD, MULS = 4'hE,
                     TTAG = 4'hF;
    wire [3:0] o    = op[3:0];
    wire       rev  = (o == RSB) | (o == RSC);
    wire       sub  = (o == SUB) | (o == SBC) | (o == TSUB) | (o == CSUB) | (o == DIVS);
    wire       u0   = (op[5:4] == 2'b00);
    wire       lg   = (o[3:2] == 2'b10);
    wire       tag  = (o == TTAG);
    wire       muls = (o == MULS);
    wire       divs = (o == DIVS);
    assign ctl = {
        op[2:0],                                        // 18..16 the shift's kind; 17..16
                                                        //        also the logic op, 16 PCNT
        op[5],                                          // 15 the result: CLZ, PCNT
        !op[5] & op[4],                                 // 14 the shifter
        u0 & lg,                                        // 13 the logic
        u0 & tag,                                       // 12 the tag
        u0 & muls,                                      // 11 the sum shifted right
        u0 & divs,                                      // 10 the sum or a, shifted left
        u0 & !(lg | tag | muls | divs),                 //  9 the sum or a
        rev,                                            //  8 a inverted
        sub,                                            //  7 b inverted
        (o == ADC) | (o == SBC) | (o == RSC),           //  6 the carry in is cin,
        sub | rev,                                      //  5 else this
        (o == TADD) | (o == TSUB),                      //  4 V for a wrong tag
        o == CSUB,                                      //  3
        divs,                                           //  2
        muls,                                           //  1
        lg | tag | muls                                 //  0 C out is cin
    };
endmodule

module alu (
    input  wire [18:0] ctl,
    input  wire [63:0] a,
    input  wire [63:0] b,
    input  wire [63:0] b_cp,           // b again, for the comparison
    input  wire        cin,
    input  wire [63:0] tmpl,
    output wire [63:0] y,
    output wire [63:0] ys,             // the sum or the logic only: for addresses, the registers
                                       // of execute and the second write. Not CSUB's y: which
                                       // of its two it is hangs on the carry, too late here
    // y in parts, for execute: each late one is put together there with nothing but one OR behind it
    output wire [63:0] y_cs,           // CSUB's
    output wire [63:0] y_sh,           // the shifts'
    output wire [63:0] y_few,          // DIVS, MULS, TTAG, CLZ, PCNT; 0 if it is another
    output wire [63:0] tmpl_y,
    output wire [3:0]  flags
);
    wire [2:0] kind = ctl[18:16];
    wire s_ct = ctl[15], s_sh = ctl[14], s_lg = ctl[13], s_tag = ctl[12],
         s_sr = ctl[11], s_sl = ctl[10], s_sum = ctl[9];
    wire rev  = ctl[8], sub = ctl[7], usec = ctl[6], one = ctl[5], tagv = ctl[4],
         csub = ctl[3], divs = ctl[2], muls = ctl[1], keepc = ctl[0];

    // ---------------------------------------------------------------- the adder
    wire [63:0] a_in = rev ? ~a : a;
    wire [63:0] b_in = sub ? ~b : b & {64{!muls | tmpl[0]}};
    wire        c_in = usec ? cin : one;
    wire        c_add /* synthesis syn_keep = 1 */ = usec ? cin : one;     // the adder's own, so that it lies there
    // one 66-bit addition: the carry goes in through an extra bit at the bottom
    wire [65:0] full = {1'b0, a_in, 1'b1} + {1'b0, b_in, c_add};
    wire [63:0] sum  = full[64:1];
    wire        cy   = full[65];
    wire        ov   = (a_in[63] == b_in[63]) & (sum[63] != a_in[63]);

    // CSUB, DIVS choose between the sum and a, all 64 bits, by a >= b. That is also cy, but
    // a comparator of its own has it earlier: no carry in, no inverted b
    wire        ge;
    compare cp (.a(a), .b(b_cp), .ge(ge));
    wire        q    = cin | ge;                         // DIVS: {cin, a} >= b
    // a stays: a copy for each 16 bits, as it comes late and the bits lie far apart
    wire [3:0]  keep /* synthesis syn_keep = 1 */;
    wire [63:0] dall;
    genvar      j;
    generate for (j = 0; j < 4; j = j + 1) begin : part
        assign keep[j] = (csub & !ge) | (divs & !q);
        assign dall[16*j +: 16] = keep[j] ? a[16*j +: 16] : sum[16*j +: 16];
    end endgenerate
    wire [62:0] dlow = dall[62:0];
    wire        dtop = dall[63];

    // ---------------------------------------------------------------- the logic
    reg [63:0] lg;
    always @*
        case (kind[1:0])
            2'd0:    lg = a & b;
            2'd1:    lg = a | b;
            2'd2:    lg = a ^ b;
            default: lg = ~a;
        endcase

    wire [7:0] tag = (a[7:0] ^ b[15:8]) & b[7:0];

    // ---------------------------------------------------------------- the flags of those
    wire        z_sum = ((a_in ^ b_in) == {a_in[62:0] | b_in[62:0], c_in});
    wire        z_a   = (a == 64'h0);
    wire        z_add = (csub & !ge) ? z_a : z_sum;
    wire        n_add = csub ? dtop : sum[63];
    wire        c0    = keepc ? cin : divs ? dtop : cy;
    wire        v0    = csub ? (cy & ov) : (ov | (tagv & (|{a[1:0], b[1:0]})));

    assign tmpl_y = divs ? {tmpl[62:0], q} : {sum[0], tmpl[63:1]};

    // ---------------------------------------------------------------- the shifts
    wire [63:0] y1;
    wire        c1, v1, z1;
    shifter sh (.kind(kind), .v(a), .n(b[5:0]), .cin(cin), .y(y1), .z(z1), .c(c1), .ovf(v1));

    // ---------------------------------------------------------------- CLZ, PCNT
    wire [6:0] clz, pcnt;
    count ct (.a(a), .clz(clz), .pcnt(pcnt));
    wire [6:0] y2 = kind[0] ? pcnt : clz;

    // ---------------------------------------------------------------- the result
    assign ys = s_lg ? lg : sum;
    assign y = ({64{(s_sum & !csub) | s_lg}} & ys)
             | ({64{s_sum & csub}} & y_cs)
             | ({64{s_sh}}  & y_sh)
             | y_few;
    assign y_cs  = {dtop, dlow};
    assign y_sh  = y1;
    assign y_few = ({64{s_sl}}  & {dlow, tmpl[63]})
             | ({64{s_sr}}  & {cy, sum[63:1]})
             | {56'h0, ({8{s_tag}} & tag) | ({8{s_ct}} & {1'b0, y2})};

    wire z_ct = kind[0] ? z_a : a[63];                  // PCNT is 0 for 0, CLZ for a 1 on top
    assign flags[0] = s_ct ? cin : s_sh ? c1 : c0;
    assign flags[1] = (s_sum & z_add) | (s_lg & (lg == 64'h0)) | (s_sh & z1)
                    | (s_tag & (tag == 8'h0)) | (s_ct & z_ct);
    assign flags[2] = (s_sum & n_add) | (s_lg & lg[63]) | (s_sh & y1[63]);
    assign flags[3] = (s_sum & v0) | (s_sh & v1);
endmodule

// a >= b, unsigned. A module that synthesis keeps, so that it is not joined with the adder.
module compare (
    input  wire [63:0] a,
    input  wire [63:0] b,
    output wire        ge
) /* synthesis syn_hier = "hard" */;
    wire [64:0] d = {1'b0, a} - {1'b0, b};
    assign ge = !d[64];
endmodule
