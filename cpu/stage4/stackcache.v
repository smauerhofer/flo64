// stackcache.v: the five stack caches of the flo64 processor, in stage 4, and the spill
// buffer. ../cpu.md, "The stack caches".
//
//   A cache a stack: 0 PSP, 1 RSP, 2 LSP, 3 iPSP, 4 iRSP; each 4 lines of 32 bytes. A line
//   goes into the slot of its address bits 6..5, so four lines in a row have places of their
//   own. Line {cache, slot} is one of 0 to 19.
//
// ---------------------------------------------------------------- an access (acc)
//   All five caches are asked for the line (hit), for every load and store. Only a push or pop
//   (stack) brings a line in, into the cache of its pointer (own), and only if no other has it;
//   so a line is in at most one of them.
//     a push into the highest cell of a line that nobody has: the rest of the line is below
//     the stack, so nothing is read. The line is taken in the same tick (fresh), if the
//     spill buffer has room for the one that was in the slot.
//     any other push or pop: the old line goes away first, then need = 1: the line is
//     wanted from the memory; fill = 1 brings it.
//
// ---------------------------------------------------------------- a line that goes away
//   clean: dropped. Dirty: into the spill buffer (sp_*), from where the memory gets it. But a
//   dirty line below the one of the push or pop holds only popped cells: dropped.
//   That holds as long as the pointer moves by pushes, pops, ENTER, LEAVE, ADDI2, INCR .. DECWR.
//   Any other write to it (leave) is a change to another stack: then the lines are old. Clean
//   ones are dropped, dirty ones go to the memory in the next free ticks, never dropped.
//   SCF (scf: a mask) writes the dirty ones too, but they stay, clean.
//
//   quiet: no old line and nothing in the spill buffer. scf_busy: SCF is not done yet.
//
// ---------------------------------------------------------------- in time
//   In the first tick of an instruction in stage 4 the checks are made too; ok = 0: it fails, and
//   nothing may change. later = 1: it is here for longer, so it has passed them.
//   ok is late, and the way on to the write enables of 320 LUT RAMs is long. So a store is written without
//   waiting for ok, and the cell's old value kept in back_*; if it fails, that is put back in the next tick, when
//   stage 4 is empty. Until then nobody reads the cell: work waits. What is valid, dirty and in the tags does wait for ok.

module stackcache (
    input  wire         clk,
    input  wire         reset,
    input  wire         acc,           // a load or store, not in the I/O (that one waits for quiet)
    input  wire         idle,          // surely no acc. Early, but 0 in the first tick of an I/O access too
    input  wire         store,
    input  wire         stack,         // a push or pop
    input  wire         push,          // a push that goes into a new cell
    input  wire         later,
    input  wire         ok,
    input  wire [2:0]   own,
    input  wire [31:3]  addr,
    input  wire [21:0]  slots,         // addr[6:5] eleven times: for each cache's lines; for writing tags; for each cache's tags
    input  wire [7:0]   be,
    input  wire [63:0]  wcell,
    input  wire         leave,         // own's pointer is written
    input  wire [4:0]   scf,
    output wire         hit,           // late: it waits for the tags
    output wire         fresh_miss,    // fresh, if not hit
    output wire         fresh,
    input  wire         load,
    input  wire [2:0]   offset,        // of the bytes in the cell; for align (memaccess.v)
    input  wire [1:0]   size,
    input  wire         signed_,
    output wire [63:0]  rdata,         // the loaded value; 0 if it is no load or nobody has it
    output wire         need,
    input  wire         filling,       // it is on its way: until then nothing else is written
    input  wire         fill,
    input  wire [255:0] fill_line,

    output reg          sp_v,
    output reg  [31:5]  sp_addr,
    output reg  [255:0] sp_line,
    input  wire         sp_done,
    output wire         take_spill,    // it gets a line at this edge
    output wire         quiet,
    output wire         scf_busy
);
    reg [31:7] tags0 [0:3], tags1 [0:3], tags2 [0:3], tags3 [0:3], tags4 [0:3];
    reg [31:0] valid, dirty, old;      // of line {cache, slot}
    integer i;

    // ================================================================ asking
    // All five caches give their value from the slot while the tags are compared; has picks one.
    // (The tags and the lines have a second port for the line that goes away: a copy of the LUT RAM,
    // so that the ways to hit and to the loaded value start at x_addr's flip-flops.)
    reg  [4:0] job;                    // a line for the spill buffer, when no access is here
    reg        job_v;
    reg        back;                   // a failed store is taken back in this tick
    wire       work = job_v & idle;
    wire [1:0] slot = work ? job[1:0] : addr[6:5];
    wire [1:0] slot_t /* synthesis syn_keep = 1 */ = work ? job[1:0] : slots[11:10];   // the same, for the tags
    wire [2:0] rc   = work ? job[4:2] : own;               // the cache whose line may go
    wire [1:0]  as = slots[11:10];
    // the way to hit is long: each cache's tags are read with flip-flops of their own
    wire [1:0]  a0 = slots[13:12], a1 = slots[15:14], a2 = slots[17:16], a3 = slots[19:18], a4 = slots[21:20];
    wire [31:7] t0 = tags0[a0], t1 = tags1[a1], t2 = tags2[a2], t3 = tags3[a3], t4 = tags4[a4];
    wire [4:0] has = {valid[{3'd4, a4}] & (t4 == addr[31:7]), valid[{3'd3, a3}] & (t3 == addr[31:7]),
                      valid[{3'd2, a2}] & (t2 == addr[31:7]), valid[{3'd1, a1}] & (t1 == addr[31:7]),
                      valid[{3'd0, a0}] & (t0 == addr[31:7])};
    assign     hit = |has;

    // ================================================================ the lines
    wire         put  = acc & store & (hit | fresh);
    wire         we   = put & ok;
    wire [4:0]   into = has | ({5{!hit}} & (5'd1 << own));  // the cache that is written
    reg  [4:0]   back_into;
    reg  [3:0]   back_slot;                                // address bits 6..3
    reg  [63:0]  back_cell;
    wire [255:0] din  = filling ? fill_line : {4{back ? back_cell : wcell}};
    wire [255:0] line [0:4], gone [0:4];                   // for a load; for the spill buffer
    wire [63:0]  one  [0:4];
    wire [63:0]  was  [0:4];
    always @(posedge clk) begin
        back      <= !reset & put & !ok;
        back_into <= into;
        back_slot <= {as, addr[4:3]};
        back_cell <= was[0] | was[1] | was[2] | was[3] | was[4];
    end
    genvar c, k;
    generate
        for (c = 0; c < 5; c = c + 1) begin : s
            wire [1:0] at = back ? back_slot[3:2] : slots[2*c +: 2];
            for (k = 0; k < 32; k = k + 1) begin : b
                reg [7:0] ram  [0:3] /* synthesis syn_ramstyle = "distributed_ram" */;
                reg [7:0] copy [0:3] /* synthesis syn_ramstyle = "distributed_ram" */;
`ifdef FLO64_SIM
                integer j;
                initial for (j = 0; j < 4; j = j + 1) begin ram[j] = $random; copy[j] = ram[j]; end
`endif
                always @(posedge clk)
                    if ((into[c] & (fill | (put & (addr[4:3] == k / 8) & be[k % 8]))) | (back & back_into[c] & (back_slot[1:0] == k / 8))) begin
                        ram[at]  <= din[8*k +: 8];
                        copy[at] <= din[8*k +: 8];
                    end
                assign line[c][8*k +: 8] = ram[slots[2*c +: 2]];
                assign gone[c][8*k +: 8] = copy[slot];
            end
            wire [63:0] value;
            align al (.cell_(line[c][{addr[4:3], 6'd0} +: 64]), .offset(offset), .size(size), .signed_(signed_),
                .value(value));
            assign one[c] = value & {64{has[c] & load}};
            assign was[c] = line[c][{addr[4:3], 6'd0} +: 64] & {64{into[c]}};
        end
    endgenerate
    assign rdata = one[0] | one[1] | one[2] | one[3] | one[4];
    wire [255:0] rline = (rc == 3'd0) ? gone[0] : (rc == 3'd1) ? gone[1] : (rc == 3'd2) ? gone[2] :
                         (rc == 3'd3) ? gone[3] : gone[4];

    // ================================================================ the line that must go
    wire [4:0]  mine   = {own, addr[6:5]};
    wire        is_old = old[mine];
    wire        full   = valid[mine] & dirty[mine];        // it cannot just be overwritten
    wire [31:7] tag    = (rc == 3'd0) ? tags0[slot_t] : (rc == 3'd1) ? tags1[slot_t] : (rc == 3'd2) ? tags2[slot_t] :
                         (rc == 3'd3) ? tags3[slot_t] : tags4[slot_t];
    wire        dead   = !is_old & (tag < addr[31:7]);     // only popped cells
    wire        top    = push & (addr[4:3] == 2'd3);
    assign      fresh_miss = top & !(full & sp_v);
    assign      fresh  = fresh_miss & !hit;
    wire        miss   = acc & stack & !hit & !top & later;
    assign      need   = miss & !full;
    wire        out_new  = acc & ok & fresh & full & !dead;
    wire        out_miss = miss & full & !dead & !sp_v;
    wire        want     = valid[job] & dirty[job] & (old[job] | scf[job[4:2]]);
    wire        out_job  = work & !back & want & !sp_v;
    assign      take_spill = out_new | out_miss | out_job;
    always @(posedge clk) begin
        if (reset)           sp_v <= 1'b0;
        else if (take_spill) sp_v <= 1'b1;
        else if (sp_done)    sp_v <= 1'b0;
        if (!sp_v) begin                       // (nothing is taken while it is full; take_spill is late)
            sp_addr <= {tag, slot};
            sp_line <= rline;
        end
    end

    // ================================================================ old lines, SCF
    wire [31:0] scf20 = {12'd0, {4{scf[4]}}, {4{scf[3]}}, {4{scf[2]}}, {4{scf[1]}}, {4{scf[0]}}};
    wire [31:0] live  = valid & dirty;
    wire [31:0] jobs  = live & (old | scf20);
    assign quiet    = !(|(live & old)) & !sp_v;
    assign scf_busy = (|(live & scf20)) | ((|scf) & sp_v);
    always @(posedge clk) begin
        job_v <= !reset & (|jobs);
        for (i = 0; i < 20; i = i + 1) if (jobs[i]) job <= i[4:0];
    end

    // ================================================================ what is where
    always @(posedge clk)
        if (reset) begin valid <= 32'd0; dirty <= 32'd0; old <= 32'd0; end
        else begin
            if (leave)
                for (i = 0; i < 20; i = i + 1)
                    if (i[4:2] == own) begin old[i] <= 1'b1; valid[i] <= valid[i] & dirty[i]; end
            if (out_job) begin dirty[job] <= 1'b0; if (old[job]) valid[job] <= 1'b0; end
            if (miss & full & (dead | !sp_v)) valid[mine] <= 1'b0;
            if (we) begin
                for (i = 0; i < 5; i = i + 1) if (into[i]) dirty[{i[2:0], addr[6:5]}] <= 1'b1;
                if (!hit) begin valid[mine] <= 1'b1; old[mine] <= 1'b0; end
            end
            if (fill) begin valid[mine] <= 1'b1; dirty[mine] <= 1'b0; old[mine] <= 1'b0; end
        end
    always @(posedge clk)
        if (fill | (we & !hit))
            case (own)
                3'd0:    tags0[as] <= addr[31:7];
                3'd1:    tags1[as] <= addr[31:7];
                3'd2:    tags2[as] <= addr[31:7];
                3'd3:    tags3[as] <= addr[31:7];
                default: tags4[as] <= addr[31:7];
            endcase
endmodule
