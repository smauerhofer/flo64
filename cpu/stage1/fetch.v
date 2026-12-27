// fetch.v: stage 1 of the flo64 processor, fetch. After flo32's fetch.v.
//
//   It holds the PC, keeps the last lines of code in its line store, and hands decode one
//   instruction a tick (f_*).
//
// ---------------------------------------------------------------- instructions
// 1 to 4 bytes, the byte at the PC lowest; its top 2 bits are the length - 1. So the next
// PC is known without decoding.
//   The line rule (../isa.md): bytes past the end of the 32-byte line read as 0, and the
//   next instruction is then the one at the start of the next line.
//
// ---------------------------------------------------------------- the line store
// 16 lines of 32 bytes, direct mapped: slot = PC[8:5], tag = PC[31:9], both in LUT RAM, read
// in the tick of the PC. So a loop, a call or a return into lines that are here loses no
// tick for reading.
//   If the PC's line is not here, it is read (into its slot); else the line after it, if
//   that one is not here. A read that has begun is always finished, also after a redirect.
//
// ---------------------------------------------------------------- the line port
//   line_sel and line_addr hold until line_ready = 1, with line_data (byte k in bits
//   8k+7 .. 8k) in that tick. next_line: the line that is most likely asked for next, a tick
//   before line_sel, so a cache can begin to look.
//
// ---------------------------------------------------------------- code that a program writes
// snoop: a store is in stage 4, into snoop_line. The slot that has this line drops it, a read
// of it under way is not used, and nothing is taken from it in this tick. (Stage 4 does the
// store before any line that fetch asks for later.) The new code must be seen from the
// next jump, call or return on:
//   - a jump that execute takes:    the store is done by then
//   - one that decode takes, right behind the store: the store is in stage 4 when the target
//     is taken from the line store: the snoop is in time
//   - a RET taken here, right behind the store (f_store): a tick too early. So nothing is
//     taken in the next tick (late).
//   UNEXT does not wait (it stays in its own line); ../isa.md says so.
//
// ---------------------------------------------------------------- jumps taken here
//   UNEXT  is taken as if R were not 0; f_pred = 1 tells execute, which goes back at the end.
//   RET    goes to R if no older instruction still writes R (r_free): f_pred = 1. R is then
//          what the RET will find in execute, so nothing need be checked.
//   SKIP   to the start of the next line.
//
// ---------------------------------------------------------------- INTR and EXC
// Put into f_* in place of the next instruction, with f_inject = 1 and f_pc = the PC, which
// stays. In this order:
//   - EXC n     asked for by the last redirect (redirect_exc)
//   - EXC 5     the PC has nothing behind it: code is only below 4000_0000
//   - INTR 64+k while irq_pending
// Each of them jumps in execute, and that throws away whatever fetch has handed on behind it. A
// redirect of an older instruction throws them away too; what still holds comes again.
//
// ---------------------------------------------------------------- decode
//   f_* are registers; decode takes them at the edge if advance & last. f_next_instr is what f_instr
//   will be after the edge if f_load = 1. f_load does not look at redirect: that comes late,
//   and clears f_valid anyway. f_p and f_next_p are what predecode.v says of these two.

module fetch (
    input  wire         clk,
    input  wire         reset,

    // ---- from later stages
    // advance is the latest signal of the processor. So all else is worked out before it, for both cases, and chosen at the end
    input  wire         advance,        // execute takes decode's instruction at the edge
    input  wire         fault,          // redirect, whatever advance is
    input  wire         jump,           // redirect if advance = 1
    input  wire         last,           // decode is done with f_* if advance = 1: its last step
    input  wire [31:0]  redirect_pc,
    input  wire         redirect_exc,   // put EXC redirect_n there
    input  wire [7:0]   redirect_n,
    input  wire         irq_pending,    // a device asks, and E = 1
    input  wire [5:0]   irq_num,
    input  wire         snoop,          // a store in stage 4
    input  wire [31:5]  snoop_line,
    input  wire [31:0]  r,              // R, with this tick's write
    input  wire         r_free,         // nobody in decode, execute, stage 4 writes R
    input  wire         f_store,        // the instruction in f_* stores (not a push)

    // ---- to decode
    output reg          f_valid,
    output reg  [31:0]  f_pc,
    output reg  [31:5]  f_after,        // the line behind f_pc's, for decode
    output reg  [31:0]  f_instr,
    output reg          f_inject,
    output reg          f_pred,
    output wire [31:0]  f_next_instr,
    output reg  [38:0]  f_p,            // what predecode.v says of f_instr
    output wire [38:0]  f_next_p,
    output wire         f_load,
    output wire         f_lacks,        // the PC's line is not here (../perf.v)

    // ---- the line port
    output reg          line_sel,
    output reg  [31:5]  line_addr,
    input  wire [255:0] line_data,
    input  wire         line_ready,
    output wire [31:5]  next_line
);
    reg  [31:0] pc;
    wire        redirect = fault | (advance & jump);

    // ================================================================ the line store
    reg [255:0] lines [0:15] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg [31:9]  tags  [0:15] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg [15:0]  valid;

    wire         nothing = (pc[31:30] != 2'b00);           // exception 5
    wire [31:5]  after   = pc[31:5] + 27'd1;
    wire [255:0] line    = lines[pc[8:5]];
    wire         held    = valid[pc[8:5]] & (tags[pc[8:5]] == pc[31:9]);
    assign       f_lacks = !held;
    wire         hit     = held & !(snoop & (snoop_line == pc[31:5]));
    wire         ahead   = valid[after[8:5]] & (tags[after[8:5]] == after[31:9]);
    assign       next_line = hit ? after : pc[31:5];

    reg          line_bad;                                 // a store has changed the line being read
    wire         done = line_sel & line_ready;
    wire         snoop_read = snoop & (snoop_line == line_addr);
    always @(posedge clk) if (done) begin
        lines[line_addr[8:5]] <= line_data;
        tags[line_addr[8:5]]  <= line_addr[31:9];
    end
    always @(posedge clk)
        if (reset) begin
            valid <= 16'h0; line_sel <= 1'b0; line_bad <= 1'b0;
        end else begin
            if (snoop & (tags[snoop_line[8:5]] == snoop_line[31:9])) valid[snoop_line[8:5]] <= 1'b0;
            if (done) valid[line_addr[8:5]] <= !line_bad & !snoop_read;
            if (line_sel) begin
                line_sel <= !line_ready;
                line_bad <= !line_ready & (line_bad | snoop_read);
            end else begin                                 // (redirect is late: it only stops line_sel)
                line_addr <= next_line;
                line_sel  <= !redirect & (hit ? !ahead & (after[31:30] == 2'b00) : !nothing);
            end
        end

    // ================================================================ the instruction at the PC
    wire [279:0] padded = {24'h0, line};
    wire [31:0]  window = padded[{pc[4:0], 3'b000} +: 32];
    wire [5:0]   low    = {1'b0, pc[4:0]} + {4'h0, window[7:6]} + 6'd1;
    wire         unext  = (window[7:0] == 8'h48) & (window[15:13] == 3'd0);
    wire         ret    = (window[7:0] == 8'h01) & r_free;
    wire         skip   = (window[7:0] == 8'h3C);
    wire         leave  = low[5] | skip;                   // on to the next line
    wire [31:0]  pc_next = ret ? r : unext ? {pc[31:5], window[12:8]} :
                           {leave ? after : pc[31:5], low[4:0] & {5{!leave}}};

    // ================================================================ INTR, EXC
    reg          exc, late;
    reg  [7:0]   exc_n;
    wire         inject = exc | nothing | irq_pending;
    wire [15:0]  vector = exc ? {exc_n, 8'h4A} : nothing ? 16'h054A : {2'b01, irq_num, 8'h49};

    // ================================================================ f_*, the PC
    wire         take     = !f_valid | (advance & last);
    wire         fresh = hit & !inject & !late;
    assign       f_next_instr = inject ? {16'h0, vector} : window;
    // each kind on its own, chosen at the end: what predecode.v says of the window does not wait for inject. What it says of INTR and EXC is constant
    wire [38:0]  p_window, p_intr, p_exc;
    predecode_alone pre (.instr(window),    .p(p_window));
    predecode pre_i (.instr(32'h0000_0049), .p(p_intr));
    predecode pre_e (.instr(32'h0000_004A), .p(p_exc));
    assign       f_next_p = !inject ? p_window : (exc | nothing) ? p_exc : p_intr;
    wire         some  /* synthesis syn_keep = 1 */ = inject | fresh;
    assign       f_load = some & take;
    // the PC changes: if advance is 1, if it is 0
    wire         go_1  /* synthesis syn_keep = 1 */ = reset | fault | jump | ((last | !f_valid) & fresh);
    wire         go_0  /* synthesis syn_keep = 1 */ = reset | fault | (!f_valid & fresh);
    wire         go    = advance ? go_1 : go_0;

    always @(posedge clk) begin
        if (f_load) begin
            f_pc     <= pc;
            f_after  <= after;
            f_instr  <= f_next_instr;
            f_p      <= f_next_p;
            f_inject <= inject;
            f_pred   <= !inject & (unext | ret);
        end
        if (reset | redirect) begin
            f_valid <= 1'b0;
            late    <= 1'b0;
            exc     <= !reset & redirect_exc;
            exc_n   <= redirect_n;
        end else if (take) begin
            f_valid <= some;
            late    <= fresh & ret & f_valid & f_store;
            if (inject) exc <= 1'b0;
        end
        if (go) pc <= reset ? 32'h0 : redirect ? redirect_pc : pc_next;
    end
endmodule
