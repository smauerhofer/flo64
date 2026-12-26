// stackregs.v: the stack pointers and the frame pointer of the flo64 processor, in
// stage 3 (execute): PSP, RSP (each twice: bank 0 the program's, bank 1 the
// interrupts', iPSP and iRSP), FP and LSP. 32 bits each.
//
//   They live in execute, so a stack instruction makes its address and steps its
//   pointer in one tick, and the next one sees the new pointer without forwarding.
//   A stack grows down, 8 bytes a cell; its pointer points to the next free cell.
//
//   op  name    addr (for stage 4)   at the edge, with en
//   0   NONE    -
//   1   PUSH    ptr                  ptr = ptr - 8
//   2   POP     ptr + 8              ptr = ptr + 8
//   3   SET     -                    ptr = d      (MOVR, ADDI2, ...: d from the ALU)
//   4   ENTER   RSP                  FP = RSP - 8, RSP = RSP - 8 - size
//   5   LEAVE   FP + 8               RSP = FP + 8, FP = d      (d the old R)
//
//   sel: 0 PSP, 1 RSP, 2 FP, 3 LSP (ENTER, LEAVE: any). bank: the PSP and RSP this
//   instruction works on. size: ENTER's 8n.
//
// ---------------------------------------------------------------- the undo record
//   A fault shows in stage 4 (../cpu.md), when the pointers have already moved. So at
//   en the old values of the bank's PSP and RSP, of FP and LSP are kept (was_*). They
//   belong to the instruction in stage 4: undo (a fault there) puts all four back. In a tick with undo, en is 0. An instruction
//   that writes the other bank by name (SET) uses no memory, so it never fails.
//
// ---------------------------------------------------------------- the read
//   For decode's instruction, a tick early (sread.v). rsel: 0 PSP, 1 RSP of the program,
//   2, 3 of the interrupts, 4 FP, 5 LSP. early = its value after the instruction that is
//   in execute (live: a valid one), but for a write with d: then late = 1.
//
// reset does not change the pointers: the program sets them before it uses them.

module stackregs (
    input  wire        clk,
    input  wire        en,             // the instruction in execute goes on
    input  wire        skip,           // but its operation is not done (a loop that goes on)
    input  wire        undo,           // the one in stage 4 fails
    input  wire [2:0]  op,
    input  wire [1:0]  sel,
    input  wire        bank,
    input  wire [31:0] size,
    input  wire [31:0] d,
    output wire [31:0] addr,
    input  wire        live,           // (and not skip)
    input  wire [2:0]  rsel,
    output reg  [31:0] early,
    output wire        late,

    output wire [31:0] psp0, output wire [31:0] rsp0,      // the program's
    output wire [31:0] psp1, output wire [31:0] rsp1,      // the interrupts'
    output wire [31:0] fp,   output wire [31:0] lsp,

    output reg  [31:0] was_psp, output reg [31:0] was_rsp, // before the instruction in stage 4
    output reg  [31:0] was_fp,  output reg [31:0] was_lsp,
    output reg         was_bank,
    output wire [31:0] psp_, output wire [31:0] rsp_,      // now, of the bank in use (for the check of the limits)
    output wire [32:0] frame           // the RSP that ENTER leaves; bit 32: below address 0
);
    localparam [2:0] PUSH = 3'd1, POP = 3'd2, SET = 3'd3, ENTER = 3'd4, LEAVE = 3'd5;

    reg [31:0] p [0:1];
    reg [31:0] r [0:1];
    wire [31:0] pr0 = p[0], pr1 = p[1], rr0 = r[0], rr1 = r[1];
    reg [31:0] f, l;
    initial begin
        p[0] = 0; p[1] = 0; r[0] = 0; r[1] = 0; f = 0; l = 0;
        was_psp = 0; was_rsp = 0; was_fp = 0; was_lsp = 0; was_bank = 0;
    end
    assign psp0 = p[0];  assign psp1 = p[1];
    assign rsp0 = r[0];  assign rsp1 = r[1];
    assign fp = f;       assign lsp = l;

    wire [31:0] pb = bank ? p[1] : p[0];
    wire [31:0] rb = bank ? r[1] : r[0];
    wire enter = (op == ENTER), leave = (op == LEAVE);

    // ---- the sums: one for all steps by 8, two more for ENTER
    wire [31:0] ptr  = leave ? f : enter ? rb :
                       (sel == 2'd0) ? pb : (sel == 2'd1) ? rb : (sel == 2'd2) ? f : l;
    wire        down = (op == PUSH) | enter;
    wire [28:0] step = ptr[31:3] + {{28{down}}, 1'b1};
    wire [31:0] moved = {step, ptr[2:0]};
    assign psp_ = pb;    assign rsp_ = rb;
    assign frame = {1'b0, rb} - {1'b0, size} - 33'd8;
    assign addr = down ? ptr : moved;

    wire [31:0] next = (op == SET) ? d : moved;
    wire one  = (op == PUSH) | (op == POP) | (op == SET);
    wire we_p = one & (sel == 2'd0);
    wire we_r = (one & (sel == 2'd1)) | enter | leave;
    wire we_f = (one & (sel == 2'd2)) | enter | leave;
    wire we_l = one & (sel == 2'd3);

    always @(posedge clk)
        if (undo) begin
            p[was_bank] <= was_psp;
            r[was_bank] <= was_rsp;
            f <= was_fp;
            l <= was_lsp;
        end else if (en) begin
            if (we_p & !skip) p[bank] <= next;
            if (we_r & !skip) r[bank] <= enter ? frame[31:0] : next;
            if (we_f & !skip) f <= leave ? d : next;            // ENTER: RSP - 8
            if (we_l & !skip) l <= next;
            was_psp <= pb;  was_rsp <= rb;  was_fp <= f;  was_lsp <= l;
            was_bank <= bank;
        end

    // ---- the read
    wire       rbank = rsel[1];
    wire       same  = live & (bank == rbank);
    wire       by8   = (op == PUSH) | (op == POP);
    always @*
        case (rsel)
            3'd0, 3'd2: early = (same & by8 & (sel == 2'd0)) ? moved : rbank ? pr1 : pr0;
            3'd1, 3'd3: early = (same & enter) ? frame[31:0] :
                                (same & (leave | (by8 & (sel == 2'd1)))) ? moved : rbank ? rr1 : rr0;
            3'd4:       early = (live & (enter | (by8 & (sel == 2'd2)))) ? moved : f;
            default:    early = (live & by8 & (sel == 2'd3)) ? moved : l;
        endcase
    assign late = (op == SET) ? ((sel == 2'd0) & !rsel[2] & !rsel[0] & (bank == rbank))
                              | ((sel == 2'd1) & !rsel[2] &  rsel[0] & (bank == rbank))
                              | ((sel == 2'd2) & (rsel == 3'd4)) | ((sel == 2'd3) & (rsel == 3'd5))
                              : leave & (rsel == 3'd4);
endmodule
