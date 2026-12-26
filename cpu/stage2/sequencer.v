// sequencer.v: the steps of long instructions, in stage 2 (decode) of the flo64 processor.
// After flo32's sequencer.v.
//
//   Most instructions go through the pipeline once. Some are issued as several steps, one
//   right behind the other:
//     2   ROT, DROT, LPUSH, LPOP, ABS, MIN2 .. MAXU3, FMA3 .. FNMA3, and CMP3 when its destination is
//         outside the register file (compare, then write the flags there)
//     4   CONS
//   step = 0 for the first. The instruction stays in f_* for all its steps: stall holds
//   fetch until the last one goes. So nothing, not even an interrupt, comes between them.
//
//   hold      execute takes no instruction at this edge: nothing is issued
//   redirect  f_* is thrown away: back to step 0. A redirect from execute comes from an
//             older instruction, before any step of this one. A fault of step 0 itself
//             (stage 4) throws the other steps away: they have changed nothing, as
//             step 0 checks for all of them.

module sequencer (
    input  wire        clk,
    input  wire        reset,
    input  wire        redirect,
    input  wire        f_valid,
    input  wire [1:0]  last,           // its last step (predecode.v)
    input  wire        hold,
    output reg  [1:0]  step,
    output wire        stall
);
    assign stall = hold | (f_valid & (step != last));
    always @(posedge clk)
        if (reset | redirect)     step <= 2'd0;
        else if (f_valid & !hold) step <= (step == last) ? 2'd0 : step + 2'd1;
endmodule
