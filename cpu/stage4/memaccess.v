// memaccess.v: stage 4 of the flo64 processor, memory access: the stack caches
// (stackcache.v), the store buffer, the data port to the memory, and the I/O.
// ../cpu.md, "Stage 4: memory".
//
// ---------------------------------------------------------------- where an access goes
//   1. a stack cache that has the line: 1 tick, no waiting
//   2. a load: the store buffer, if it has all its bytes: 2 ticks (got)
//      a store: into the store buffer, if that is empty: 1 tick
//   3. a load: the D-cache's short way (q_*): it has begun to look while the load was in execute, and in the
//      load's first tick here it says whether it has the cell: 2 ticks
//   4. the data port, by the address the boot RAM or the DDR3's caches; or the I/O
// stall holds x_* until the access is done. It does not look at fault: a failing instruction
// is thrown away by execute. So nothing may change in its tick (ok = 0), and what takes longer
// begins in the second tick (later).
//
// ---------------------------------------------------------------- the data port
//   b_sel, b_we, b_addr (a cell), b_be, b_line, b_wdata hold until b_ready; b_rdata, the whole
//   line of 32 bytes, is there in that tick. b_line = 1: a whole line is written, else the bytes
//   b_be of one cell (it is in all four places of b_wdata).
//   One after the other: the store buffer and the spill buffer in the order in which they were
//   filled, then the load, or the line for a stack cache. So each sees what was stored before.
//
// ---------------------------------------------------------------- the I/O
//   io_sel, io_we, io_size, io_addr, io_wdata hold until io_ready; the data is right-aligned.
//   Nothing goes there before all older stores are in the memory, old lines of the stack
//   caches too (BOOT_LOCK needs that). io_full with io_ready: the device has no room, and has not taken
//   the store: io_fault in the next tick, exception 7, or 14 in the blitter's page.
//
// ---------------------------------------------------------------- code
//   hold_code: a store is on its way to the memory. No line of code may be asked for now.

module memaccess (
    input  wire         clk,
    input  wire         reset,

    // ---- from execute
    input  wire         x_mem,         // x_valid & (x_load | x_store)
    input  wire         x_valid,
    input  wire         x_load,
    input  wire         x_store,
    input  wire         x_stack,
    input  wire [2:0]   x_spop,        // the operation on the stack pointer (stackregs.v),
    input  wire [1:0]   x_spsel,       // which one,
    input  wire         x_bank,
    input  wire         x_adj,         // and SET only moves it (ADDI2, INCR .. DECWR)
    input  wire [1:0]   x_size,
    input  wire         x_signed,
    input  wire [31:0]  x_addr,
    input  wire [21:0]  x_slots,       // six copies of x_addr[6:5]
    input  wire [63:0]  x_wdata,
    input  wire [4:0]   x_scf,
    input  wire         fault,
    output wire         stall,
    output wire         hit,           // a stack cache has the line. It is late, so stall comes for both cases too:
    output wire         stall_hit,     // stall if hit
    output wire         stall_miss,    // stall if not
    input  wire [63:0]  x_result,
    output wire [63:0]  m_result,      // the loaded value, or x_result if it is no load
    output wire         io_fault,
    output wire         io_blit,
    output wire         hold_code,
    output wire [1:0]   perf,          // for the performance counters (../perf.v): a stack cache writes a line, one reads a line

    // ---- the data port
    output reg          b_sel,
    output reg          b_we,
    output reg          b_line,
    output reg  [31:3]  b_addr,
    output reg  [7:0]   b_be,
    output wire [255:0] b_wdata,
    input  wire [255:0] b_rdata,
    input  wire         b_ready,

    // ---- the D-cache's short way (../../cache/dcache.v): for x_addr, in the first tick of a load
    input  wire         q_hit,
    input  wire [63:0]  q_cell,

    // ---- the I/O
    output reg          io_sel,
    output reg          io_we,
    output reg  [1:0]   io_size,
    output reg  [20:0]  io_addr,
    output reg  [63:0]  io_wdata,
    input  wire [63:0]  io_rdata,
    input  wire         io_ready,
    input  wire         io_full
);
    localparam [2:0] PUSH = 3'd1, SET = 3'd3, ENTER = 3'd4, LEAVE = 3'd5;

    wire io     = x_mem & x_addr[30];
    wire acc    = x_mem & !x_addr[30];
    reg  later, io_later;                                  // io_later: and it is an I/O access
    always @(posedge clk) begin
        later    <= !reset & x_valid & stall & !fault;
        io_later <= !reset & io & stall & !fault;
    end

    // ================================================================ the bytes
    reg [7:0] be;
    always @*
        case (x_size)
            2'd0:    be = 8'h01 << x_addr[2:0];
            2'd1:    be = 8'h03 << x_addr[2:0];
            2'd2:    be = x_addr[2] ? 8'hF0 : 8'h0F;
            default: be = 8'hFF;
        endcase
    wire [63:0] wcell = (x_size == 2'd0) ? {8{x_wdata[7:0]}} : (x_size == 2'd1) ? {4{x_wdata[15:0]}} :
                        (x_size == 2'd2) ? {2{x_wdata[31:0]}} : x_wdata;

    // ================================================================ the stack caches
    wire         is_r = (x_spop == ENTER) | (x_spop == LEAVE) | (x_spsel == 2'd1);
    wire [2:0]   own  = is_r ? {x_bank, 1'b0, !x_bank} : (x_spsel == 2'd3) ? 3'd2 : {1'b0, x_bank, x_bank};
    wire         fresh, fresh_miss, need, sp_v, take_spill, quiet, scf_busy;
    wire [63:0]  rdata;
    wire [31:5]  sp_addr;
    wire [255:0] sp_line;
    reg          filling, spilling, loading;               // what the data port does
    wire         b_done = b_sel & b_ready;
    assign       perf   = {spilling, filling};
    stackcache sc (
        .clk(clk), .reset(reset), .acc(acc), .idle(!x_mem | io_later), .store(x_store), .stack(x_stack),
        .push(x_stack & x_store & ((x_spop == PUSH) | (x_spop == ENTER))), .later(later), .ok(!fault),
        .own(own), .addr(x_addr[31:3]), .slots(x_slots), .be(be), .wcell(wcell),
        .leave(x_valid & !fault & (x_spop == SET) & (x_spsel != 2'd2) & !x_adj), .scf(x_scf & {5{x_valid}}),
        .hit(hit), .fresh(fresh), .fresh_miss(fresh_miss), .load(x_load), .offset(x_addr[2:0]),
        .size(x_size), .signed_(x_signed), .rdata(rdata), .need(need), .filling(filling), .fill(b_done & filling), .fill_line(b_rdata),
        .sp_v(sp_v), .sp_addr(sp_addr), .sp_line(sp_line), .sp_done(b_done & spilling),
        .take_spill(take_spill), .quiet(quiet), .scf_busy(scf_busy));

    // ================================================================ the store buffer
    reg          sb_v, sb_first;                           // sb_first: it is older than the spill buffer (never both wait; cpu_tb.v checks it)
    reg  [31:3]  sb_addr;
    reg  [7:0]   sb_be;
    reg  [63:0]  sb_data;
    wire         sb_same = sb_v & (sb_addr == x_addr[31:3]);
    wire         sb_has  = sb_same & !(|(be & ~sb_be));
    wire         sb_take = acc & x_store & !x_stack & !hit & !sb_v & !fault;
    always @(posedge clk) begin
        if (reset)                                        sb_v <= 1'b0;
        else if (sb_take)                                 sb_v <= 1'b1;
        else if (b_done & b_we & !spilling)               sb_v <= 1'b0;
        if (sb_take) begin sb_addr <= x_addr[31:3]; sb_be <= be; sb_data <= wcell; end
        if (sb_take)         sb_first <= 1'b0;
        else if (take_spill) sb_first <= 1'b1;
    end
    assign hold_code = sb_v | (x_valid & x_store & !x_stack);

    // ================================================================ the data port
    reg          got;                                      // the load's cell is here
    reg  [63:0]  got_cell;
    wire         want_load = acc & later & x_load & !x_stack & !hit & !got;       // (sb_has: got is there by now)
    assign b_wdata = b_line ? sp_line : {4{sb_data}};
    always @(posedge clk)
        if (reset) begin
            b_sel <= 1'b0; filling <= 1'b0; spilling <= 1'b0; loading <= 1'b0;
        end else if (b_sel) begin
            if (b_ready) begin b_sel <= 1'b0; filling <= 1'b0; spilling <= 1'b0; loading <= 1'b0; end
        end else begin
            if (sb_v & (sb_first | !sp_v)) begin
                b_sel <= 1'b1; b_we <= 1'b1; b_line <= 1'b0; b_addr <= sb_addr; b_be <= sb_be;
            end else if (sp_v) begin
                b_sel <= 1'b1; b_we <= 1'b1; b_line <= 1'b1; b_addr <= {sp_addr, 2'd0}; b_be <= 8'hFF; spilling <= 1'b1;
            end else if (need | want_load) begin
                b_sel <= 1'b1; b_we <= 1'b0; b_line <= 1'b0; b_addr <= x_addr[31:3]; b_be <= be;
                filling <= need; loading <= want_load;
            end
        end
    // the short way: not if an older store to this cell, or this line on its way out, is not there yet
    wire         quick = acc & x_load & !x_stack & !later & q_hit & !sb_same & !(sp_v & (sp_addr == x_addr[31:5])) & !fault;
    // from the store buffer: the comparison is too long for the same tick, so this takes 2 ticks as well
    wire         from_sb = acc & x_load & !x_stack & sb_has & !fault;
    always @(posedge clk) begin
        got <= !reset & stall & (got | quick | from_sb | (b_done & loading));
        if (!got) got_cell <= sb_has ? sb_data : later ? b_rdata[{x_addr[4:3], 6'd0} +: 64] : q_cell;
    end

    // ================================================================ the I/O
    reg          io_fin, io_bad;
    reg  [63:0]  io_got;
    // registers of their own, so that the devices do not hang on x_*: no tick more, as io_sel begins later
    always @(posedge clk) begin io_we <= x_store; io_size <= x_size; io_addr <= x_addr[20:0]; io_wdata <= x_wdata; end
    assign io_fault = io_fin & io_bad;
    assign io_blit  = (x_addr[20:12] == 9'h00F);
    always @(posedge clk) begin
        if (reset)        io_sel <= 1'b0;
        else if (io_sel)  io_sel <= !io_ready;
        else              io_sel <= io & later & quiet & !sb_v & !io_fin;
        io_fin <= !reset & io_sel & io_ready;
        if (io_sel) begin io_got <= io_rdata; io_bad <= io_full & x_store; end
    end

    // ================================================================ the end of an access
    wire done = fresh_miss | (!x_stack & (x_store ? !sb_v : got));     // without a hit
    assign stall_hit  = (io & !io_fin) | (x_valid & scf_busy);
    assign stall_miss = stall_hit | (acc & !done);
    assign stall      = hit ? stall_hit : stall_miss;

    // What goes on to stage 5: the loaded value, or execute's result. hit is late, so the stack
    // caches' values and the others are brought into place before it chooses.
    wire [63:0] value;
    align al (.cell_(io ? io_got : got_cell), .offset(x_addr[2:0] & {3{!io}}), .size(x_size),
        .signed_(x_signed), .value(value));
    wire [63:0] other = x_load ? value : x_result;
    assign m_result = rdata | (other & {64{!(hit & x_load)}});
endmodule

// the bytes of a load, at the right end of 64 bits, extended with 0 or their sign
module align (
    input  wire [63:0] cell_,
    input  wire [2:0]  offset,
    input  wire [1:0]  size,
    input  wire        signed_,
    output wire [63:0] value
);
    wire [31:0] word  = offset[2] ? cell_[63:32] : cell_[31:0];
    wire [15:0] half  = offset[1] ? word[31:16] : word[15:0];
    wire [7:0]  byte_ = offset[0] ? half[15:8] : half[7:0];
    wire        sign  = signed_ & ((size == 2'd2) ? word[31] : (size == 2'd1) ? half[15] : byte_[7]);
    assign value = (size == 2'd3) ? cell_ : (size == 2'd2) ? {{32{sign}}, word} :
                   (size == 2'd1) ? {{48{sign}}, half} : {{56{sign}}, byte_};
endmodule
