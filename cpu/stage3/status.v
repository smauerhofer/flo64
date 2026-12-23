// status.v: ST, the status register of the flo64 processor, in stage 3 (execute).
//
//   bit 0 C, 1 Z, 2 N, 3 V (flags.v), 4 E, 5 I, bits 12..6 LEVEL (../isa.md)
//
//   op, at the edge with en:
//   0  FLAGS  the ALU's flags, those of mask
//   1  WRITE  the flags = d[3:0]                       (MOVR ST, T ..)
//   2  POPF   the flags = d[3:0], E = d[4]
//   3  CLRE   E = 0
//   4  SETE   E = 1
//   5  TAKE   a device's interrupt: E = 0, I = 1, LEVEL = level
//   6  RTI    all of it = d[12:0]                      (d: R's upper half)
//   (0 with mask 0: nothing.)
//   undo: a fault in stage 4: all 13 bits as they were before the instruction there.
//   With clre too (the fault of an INTR or EXC itself): then E = 0. en is 0 in that tick.

module status (
    input  wire        clk,
    input  wire        reset,
    input  wire        en,
    input  wire [2:0]  op,
    input  wire [3:0]  mask,
    input  wire [3:0]  alu_flags,      // {V, N, Z, C}
    input  wire [12:0] d,
    input  wire [6:0]  level,
    input  wire        undo,
    input  wire        clre,
    output wire [12:0] st
);
    localparam [2:0] FLAGS = 3'd0, WRITE = 3'd1, POPF = 3'd2, CLRE = 3'd3, SETE = 3'd4,
                     TAKE = 3'd5, RTI = 3'd6;
    reg  [12:0] was;
    reg         e, i;
    reg  [6:0]  lv;
    wire [3:0]  f;
    assign st = {lv, i, e, f};

    wire all = (op == WRITE) | (op == POPF) | (op == RTI);
    flags fl (.clk(clk), .reset(reset), .en(en & (all | (op == FLAGS))),
              .mask(all ? 4'hF : mask), .alu_flags(all ? d[3:0] : alu_flags),
              .load(undo), .old(was[3:0]), .f(f));

    always @(posedge clk)
        if (reset) begin
            {lv, i, e} <= 9'h0;
            was <= 13'h0;
        end else if (undo) {lv, i, e} <= {was[12:5], was[4] & !clre};
        else if (en) begin
            was <= st;
            case (op)
                POPF:    e <= d[4];
                CLRE:    e <= 1'b0;
                SETE:    e <= 1'b1;
                TAKE:    {lv, i, e} <= {level, 1'b1, 1'b0};
                RTI:     {lv, i, e} <= d[12:4];
                default: ;
            endcase
        end
endmodule
