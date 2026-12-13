// pc.v: the program counter (PC) of the flo64 processor, in stage 1.
//
//   It holds the byte address of the next instruction to fetch. At each rising edge:
//
//     reset            PC = RESET_PC
//     else load        PC = load_value      (a jump, a taken branch, an interrupt, ...)
//     else irq_pending PC stays             (an interrupt is pending)
//     else step        PC = PC + len        (the instruction at PC was fetched; len 1..4)
//     else             PC stays
//
//   load wins over step: when a later stage redirects the processor, the instruction
//   being fetched in that tick does not count.
//
//   While an interrupt is pending the PC is not increased: it keeps the address of the
//   first instruction not yet fetched, which is where the program goes on after the
//   interrupt.
//
// flo64: addresses are 64 bits, but the machine decodes only their low 32 bits, sign-
// extended (canonical, ../isa.md). So the register holds 32 bits and its adder is 32
// bits wide; value is them sign-extended. A jump to an address that is not canonical
// goes to the canonical one with the same low 32 bits. The PC wraps from 7FFF_FFFF to
// FFFF_FFFF_8000_0000, which is nothing in the address map either way.

module pc #(
    parameter [63:0] RESET_PC = 64'h0
) (
    input  wire        clk,
    input  wire        reset,          // synchronous, active high

    input  wire        load,
    input  wire [63:0] load_value,

    input  wire        irq_pending,

    input  wire        step,
    input  wire [2:0]  len,            // 1..4

    output wire [63:0] value
);
    reg [31:0] v;

    always @(posedge clk) begin
        if (reset)
            v <= RESET_PC[31:0];
        else if (load)
            v <= load_value[31:0];
        else if (step & !irq_pending)
            v <= v + {29'd0, len};
    end

    assign value = {{32{v[31]}}, v};
endmodule
