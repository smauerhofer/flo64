// limits.v: the seldom changed registers of the flo64 processor, in stage 3 (execute):
// the stack limits with their check, HLIM (the heap limit of CONS), VEC (the vector table,
// bits 10..0 are 0).
//
//   PSPL, PSPH, RSPL, RSPH (each twice, as PSP and RSP), LSPL, LSPH. They are written
//   from execute. The check is made there too, on the pointers and limits as they are before the
//   instruction, so no adder is in it; its answer goes with the instruction into stage 4 (exc, past).
//   No step of an instruction writes a limit and is checked (predecode_tb.v tries that).
//
//   A limit is the lowest or highest value its pointer may take; bit 0 = 1 turns its
//   check on, bits 2..1 do not count (../isa.md, "The stack limits").
//     push    ptr - 8 < LO     ptr <= LO in cells     PSP 8, RSP 10, LSP 12
//     pop     ptr + 8 > HI     ptr >= HI              PSP 9, RSP 11, LSP 13
//     ENTER   the new RSP < LO, or below address 0    10
//     LEAVE   FP + 8 > HI      FP >= HI               11
//
//   chk says what is checked, for all steps of an instruction in its first one:
//     bit 0   its own push, pop, ENTER, LEAVE (op, sel as in stackregs.v)
//     bit 1   a pop of PSP in a later step (LPUSH, CONS)
//     bit 2   a pop of LSP in a later step (LPOP)
//   If two fail, the one of bit 0 counts. past = there is one; exc = the exception, if so.
//   Reset clears all: no checks, the vector table at 0 (the boot RAM's).
//
//   The read is for decode's instruction, a tick early (sread.v): early = the register,
//   late = it is just being written with d. The bank read hangs on I; only an interrupt
//   taken and RTI change I, and both throw away the instruction behind them.
//   None of these needs undo: what writes them uses no memory and cannot fail.

module limits (
    input  wire        clk,
    input  wire        reset,
    // ---- execute writes one
    input  wire        en,
    input  wire [7:0]  we,             // PSPL, PSPH, RSPL, RSPH, LSPL, LSPH, HLIM, VEC
    input  wire        wbank,
    input  wire [31:0] d,
    // ---- decode's instruction reads one
    input  wire [2:0]  rsel,           // 0 .. 7, as we
    input  wire        rbank,
    output wire [31:0] early,
    output wire        late,
    output wire [31:0] hlim,
    output wire [31:0] vec,
    // ---- the check, in execute; its answer is there in stage 4
    input  wire        take,           // stage 4 takes the instruction
    input  wire        skip,           // its operation is not done
    input  wire [2:0]  chk,
    input  wire [2:0]  op,
    input  wire [1:0]  sel,
    input  wire        bank,
    input  wire [31:0] psp,            // before the instruction; of its bank
    input  wire [31:0] rsp,
    input  wire [31:0] fp,
    input  wire [31:0] lsp,
    input  wire [32:0] frame,          // the RSP after ENTER; bit 32: below address 0
    output reg  [3:0]  exc,
    output reg         past
);
    // 0 .. 3 bank 0, 4 .. 7 bank 1, 8, 9 LSPL, LSPH, 10 HLIM, 11 VEC
    reg  [31:0] lim [0:11];
    wire [11:0] w = {we[7:4], we[3:0] & {4{wbank}}, we[3:0] & {4{!wbank}}};
    wire [31:0] wd = we[7] ? {d[31:11], 11'h000} : d;
    integer i;
    always @(posedge clk)
        for (i = 0; i < 12; i = i + 1)
            if (reset)     lim[i] <= 32'h0;
            else if (en & w[i]) lim[i] <= wd;
    assign hlim = lim[10];
    assign vec  = lim[11];

    wire [3:0] n = rsel[2] ? {2'b10, rsel[1:0]} : {1'b0, rbank, rsel[1:0]};
    assign early = lim[n];
    assign late  = w[n];

    wire [31:0] pl = bank ? lim[4] : lim[0];
    wire [31:0] ph = bank ? lim[5] : lim[1];
    wire [31:0] rl = bank ? lim[6] : lim[2];
    wire [31:0] rh = bank ? lim[7] : lim[3];
    wire [31:0] ll = lim[8];
    wire [31:0] lh = lim[9];

    wire p_ovf = pl[0] & (psp[31:3] <= pl[31:3]);
    wire p_unf = ph[0] & (psp[31:3] >= ph[31:3]);
    wire r_ovf = rl[0] & (rsp[31:3] <= rl[31:3]);
    wire r_unf = rh[0] & (rsp[31:3] >= rh[31:3]);
    wire l_ovf = ll[0] & (lsp[31:3] <= ll[31:3]);
    wire l_unf = lh[0] & (lsp[31:3] >= lh[31:3]);
    wire e_ovf = rl[0] & (frame[32] | (frame[31:3] < rl[31:3]));
    wire f_unf = rh[0] & (fp[31:3] >= rh[31:3]);

    localparam [2:0] PUSH = 3'd1, POP = 3'd2, ENTER = 3'd4, LEAVE = 3'd5;
    wire push = chk[0] & (op == PUSH), pop = chk[0] & (op == POP);
    wire x8  = push & (sel == 2'd0) & p_ovf;
    wire x9  = pop  & (sel == 2'd0) & p_unf;
    wire x10 = (push & (sel == 2'd1) & r_ovf) | (chk[0] & (op == ENTER) & e_ovf);
    wire x11 = (pop  & (sel == 2'd1) & r_unf) | (chk[0] & (op == LEAVE) & f_unf);
    wire x12 = push & (sel == 2'd3) & l_ovf;
    wire x13 = pop  & (sel == 2'd3) & l_unf;
    always @(posedge clk)
        if (take) begin
            exc  <= x8 ? 4'd8 : x9 ? 4'd9 : x10 ? 4'd10 : x11 ? 4'd11 : x12 ? 4'd12 : x13 ? 4'd13 :
                    (chk[1] & p_unf) ? 4'd9 : 4'd13;                 // if past
            past <= !skip & (x8 | x9 | x10 | x11 | x12 | x13 | (chk[1] & p_unf) | (chk[2] & l_unf));
        end
endmodule
