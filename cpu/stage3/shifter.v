// shifter.v: the shifts and rotates of the flo64 processor, in stage 3 (execute), used
// by alu.v. One funnel for all eight kinds, 0 .. 63 places. No clock.
//
//   kind   name   y                                            c (n > 0)
//   000    LSL    v << n                                       v[64 - n]
//   001    LSR    v >> n, 0 in                                 v[n - 1]
//   010    ASL    {v[63], (v << n)[62:0]}                      v[63 - n]
//   011    ASR    v >> n, v[63] in                             v[n - 1]
//   100    ROL    v rotated left                               v[64 - n], bit 0 of y
//   101    ROR    v rotated right                              v[n - 1], bit 63 of y
//   110    ROCL   the 65 bits {cin, v} rotated left            v[64 - n]
//   111    ROCR   the 65 bits {cin, v} rotated right           v[n - 1]
//
//   kind = {0x59 instead of 0x58, byte 1 bits 7..6} (isa.md, "By a constant").
//   n = 0: y = v, c = cin. ovf: LSL, ASL: v * 2^n does not fit in 64 bits (signed), i.e.
//   the top n + 1 bits of v are not all equal; else 0.
//
// The funnel: 129 bits go in, are shifted right by s = 0 .. 63, and 66 come out; the
// middle 64 are the result.
//   right:  {hi, v, 0} >> n             bit 0 of the 66 is v[n - 1], the carry
//   left:   {0, v, X, 0} >> (63 - n)    X the 63 bits that come in behind v; bit 65 is
//                                       v[64 - n], the carry; bit 64 is v[63 - n], ASL's

module shifter (
    input  wire [2:0]  kind,
    input  wire [63:0] v,
    input  wire [5:0]  n,
    input  wire        cin,
    output wire [63:0] y,
    output wire        z,              // y = 0
    output wire        c,
    output wire        ovf
);
    wire right = kind[0];
    wire rot   = kind[2];
    wire ext   = kind[1];              // arithmetic, or with carry

    wire [63:0] hi = rot ? (ext ? {v[62:0], cin} : v)
                         : {64{ext & v[63]}};
    wire [62:0] x  = rot ? (ext ? {cin, v[63:2]} : v[63:1]) : 63'h0;

    // syn_keep: the levels stay what they are; without it Gowin mixes them, and the way becomes 10 or 11 LUTs deep
    wire [128:0] in /* synthesis syn_keep = 1 */ = right ? {hi, v, 1'b0} : {1'b0, v, x, 1'b0};
    wire [5:0]   s  /* synthesis syn_keep = 1 */ = right ? n : ~n;     // 63 - n

    // three levels of four-way muxes: by 0/16/32/48, 0/4/8/12, 0/1/2/3
    reg [80:0] f1 /* synthesis syn_keep = 1 */;        // 66 + 15
    reg [68:0] f2 /* synthesis syn_keep = 1 */;        // 66 + 3
    reg [65:0] f3;
    always @* begin
        case (s[5:4])
            2'd0: f1 = in[80:0];     2'd1: f1 = in[96:16];
            2'd2: f1 = in[112:32];   default: f1 = in[128:48];
        endcase
        case (s[3:2])
            2'd0: f2 = f1[68:0];     2'd1: f2 = f1[72:4];
            2'd2: f2 = f1[76:8];     default: f2 = f1[80:12];
        endcase
        case (s[1:0])
            2'd0: f3 = f2[65:0];     2'd1: f3 = f2[66:1];
            2'd2: f3 = f2[67:2];     default: f3 = f2[68:3];
        endcase
    end

    wire asl = (kind == 3'b010);
    wire n0  = (n == 6'd0);
    assign y = {asl ? v[63] : f3[64], f3[63:1]};
    assign c = n0 ? cin : right ? f3[0] : asl ? f3[64] : f3[65];

    // y = 0, from v and not from y, as that is late: which bits of v stay? With the carry the 65 bits lose one, c
    wire [63:0] ones  = 64'hFFFF_FFFF_FFFF_FFFF;
    wire [63:0] stay  = rot ? (ext & !n0 ? ~(right ? (64'd1 << n) >> 1 : (64'h8000_0000_0000_0000 >> n) << 1) : ones)
                      : right ? ones << n : asl ? (ones >> 1 >> n) | 64'h8000_0000_0000_0000 : ones >> n;
    assign z = ((v & stay) == 64'd0) & !(rot & ext & !n0 & cin);

    // the overflow: is one of the bits 63 .. 63 - n unlike the sign?
    wire [63:0] top = ~(64'h7FFF_FFFF_FFFF_FFFF >> n);  // bits 63 .. 63 - n are 1
    assign ovf = !right & !rot & (|((v ^ {64{v[63]}}) & top));
endmodule
