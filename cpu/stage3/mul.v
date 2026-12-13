// mul.v: the 64 x 64 -> 128 multiplier of the flo64 processor, on the on-chip
// multipliers of the GW2AR (four MULT36X36: 16 of the 18 x 18 multipliers).
//
//   p = a * b, 128 bits. sgn = 0: unsigned; 1: signed (two's complement).
//
// flo32 multiplied 32 x 32 on one MULT36X36. flo64 splits each operand in two halves
// of 32 bits, a = ah * 2^32 + al, and adds the four products of the halves:
//
//   p = al*bl + (al*bh + ah*bl) * 2^32 + ah*bh * 2^64
//
// The low halves al, bl are always unsigned; the high halves ah, bh are signed when
// sgn = 1. Each MULT36X36 multiplies two signed 36-bit numbers: a low half goes in
// with 4 bits of 0 on top (so it stays positive), a high half with 4 copies of its
// sign (or 0s when unsigned). The products are 72-bit signed numbers, extended to 128
// bits before the sum.
//
// Two ticks (flo64): the output registers of the MULT36X36 hold the four products, so
// p is the product of the a and b of the tick before. The sequencer issues MUL and
// SMUL as two steps with the same operands: the first only starts the multiply
// (writes nothing), the second takes p. So the multipliers are off the critical path;
// the sum of the four products is the second tick's. (This saves no LUTs: it is for
// the clock.)
//
// Simulation: iverilog has no model of MULT36X36, so with FLO64_SIM defined the same
// product is written as a plain multiply.

module mul (
    input  wire         clk,
    input  wire [63:0]  a,
    input  wire [63:0]  b,
    input  wire         sgn,           // 1: signed
    output wire [127:0] p
);
`ifdef FLO64_SIM
    // 65 bits, signed: the 64 bits with a sign bit (0 when unsigned)
    wire signed [64:0]  sa = $signed({sgn & a[63], a});
    wire signed [64:0]  sb = $signed({sgn & b[63], b});
    wire signed [129:0] sp = sa * sb;
    reg  [127:0] pr;
    always @(posedge clk) pr <= sp[127:0];      // as the MULT36X36's output registers
    assign p = pr;
`else
    wire [35:0] al = {4'h0, a[31:0]};
    wire [35:0] bl = {4'h0, b[31:0]};
    wire [35:0] ah = {{4{sgn & a[63]}}, a[63:32]};
    wire [35:0] bh = {{4{sgn & b[63]}}, b[63:32]};

    wire [71:0] p_ll, p_lh, p_hl, p_hh;

    mul36 m_ll (.clk(clk), .a(al), .b(bl), .p(p_ll));
    mul36 m_lh (.clk(clk), .a(al), .b(bh), .p(p_lh));
    mul36 m_hl (.clk(clk), .a(ah), .b(bl), .p(p_hl));
    mul36 m_hh (.clk(clk), .a(ah), .b(bh), .p(p_hh));

    // each product sign-extended to 128 bits, then shifted to its place
    wire [127:0] e_ll = {{56{p_ll[71]}}, p_ll};
    wire [127:0] e_lh = {{56{p_lh[71]}}, p_lh};
    wire [127:0] e_hl = {{56{p_hl[71]}}, p_hl};
    wire [127:0] e_hh = {{56{p_hh[71]}}, p_hh};

    assign p = e_ll + (e_lh << 32) + (e_hl << 32) + (e_hh << 64);
`endif
endmodule

`ifndef FLO64_SIM
// One MULT36X36, signed 36 x 36 -> 72; the inputs go straight in, the output is
// registered (one tick).
module mul36 (
    input  wire        clk,
    input  wire [35:0] a,
    input  wire [35:0] b,
    output wire [71:0] p
);
    MULT36X36 #(
        .AREG(1'b0), .BREG(1'b0), .OUT0_REG(1'b1), .OUT1_REG(1'b1),
        .PIPE_REG(1'b0), .ASIGN_REG(1'b0), .BSIGN_REG(1'b0),
        .MULT_RESET_MODE("SYNC")
    ) dsp (
        .A(a), .B(b), .ASIGN(1'b1), .BSIGN(1'b1),
        .CE(1'b1), .CLK(clk), .RESET(1'b0),
        .DOUT(p)
    );
endmodule
`endif
