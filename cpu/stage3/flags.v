// flags.v: the flags C, Z, N, V of the flo64 processor, in stage 3 (execute): bits 3..0
// of ST. (E, I and LEVEL, the rest of ST, come with the interrupts.)
//
//   f = {V, N, Z, C}. Decode gives each instruction a mask: bit k = 1: flag k takes the
//   ALU's. The register is written as the instruction leaves execute (en), so the next
//   one there sees the new flags: no forwarding is needed.
//   load: stage 4 undoes a failing instruction (../cpu.md, the undo record), or RTI:
//   all four flags from old. It wins over en. reset clears them.

module flags (
    input  wire       clk,
    input  wire       reset,           // synchronous, active high
    input  wire       en,              // the instruction in execute takes effect
    input  wire [3:0] mask,            // which flags it updates
    input  wire [3:0] alu_flags,       // {V, N, Z, C}
    input  wire       load,
    input  wire [3:0] old,
    output reg  [3:0] f                // {V, N, Z, C}
);
    always @(posedge clk)
        if (reset)     f <= 4'h0;
        else if (load) f <= old;
        else if (en)   f <= (f & ~mask) | (alu_flags & mask);
endmodule
