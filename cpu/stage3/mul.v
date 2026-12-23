// mul.v: MUL and SMUL of the flo64 processor: 64 x 64 -> 128 bits in 3 ticks.
//
//   p = a * b; sgn = 0 unsigned, 1 signed. a, b and sgn are there in tick 1; p and its
//   flags in tick 3, from registers through one adder:
//
//     tick 1   six products of at most 27 x 36 bits, in the DSP blocks    -> registers
//     tick 2   the three products of each half of b added                 -> registers
//     tick 3   the two sums added: p
//
//   It takes new operands every tick. Execute holds a MUL for the three ticks.
//
// Both operands get a sign bit on top (65 bits) and are cut into pieces:
//     a = a2 * 2^52 + a1 * 2^26 + a0      a0, a1: 26 bits, unsigned; a2: 13, signed
//     b = b1 * 2^35 + b0                  b0: 35 bits, unsigned;     b1: 30, signed
// so that each piece fits a signed 27 x 36 multiplier (MULT27X36: 2 DSP blocks,
// Gowin's UG305). Written as plain multiplies: the synthesis takes the DSP blocks.

module mul (
    input  wire         clk,
    input  wire [63:0]  a,
    input  wire [63:0]  b,
    input  wire         sgn,
    output wire [127:0] p,
    output wire         z,             // p = 0
    output wire         n              // p[127]
);
    wire signed [26:0] a0 = {1'b0, a[25:0]};
    wire signed [26:0] a1 = {1'b0, a[51:26]};
    wire signed [26:0] a2 = {{15{sgn & a[63]}}, a[63:52]};
    wire signed [35:0] b0 = {1'b0, b[34:0]};
    wire signed [35:0] b1 = {{7{sgn & b[63]}}, b[63:35]};

    // tick 1
    reg signed [62:0] p00, p10, p20, p01, p11, p21;
    always @(posedge clk) begin
        p00 <= a0 * b0;   p10 <= a1 * b0;   p20 <= a2 * b0;
        p01 <= a0 * b1;   p11 <= a1 * b1;   p21 <= a2 * b1;
    end

    // tick 2: signed, 102 bits (65 + 36 and a spare one)
    reg signed [101:0] r0, r1;
    wire signed [101:0] x00 = p00, x10 = p10, x20 = p20, x01 = p01, x11 = p11, x21 = p21;
    always @(posedge clk) begin
        r0 <= x00 + (x10 <<< 26) + (x20 <<< 52);
        r1 <= x01 + (x11 <<< 26) + (x21 <<< 52);
    end

    // tick 3: the low 35 bits are r0's as they are
    wire [92:0] hi = {{26{r0[101]}}, r0[101:35]} + r1[92:0];
    assign p = {hi, r0[34:0]};
    assign z = (p == 128'h0);
    assign n = p[127];
endmodule
