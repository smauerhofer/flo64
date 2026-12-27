// perf.v: the performance counters, page 7000_4000 (perf.md): 21 of 48 bits, read only (LDR), and CTRL (LDRW, STRW).
//
// ---------------------------------------------------------------- the ticks
//   A tick's events are looked at in three steps, so that they are on no slow path: the wires of that tick go into flip-flops
//   (perf in cpu.v, m_perf here); a tick later it is worked out what they say (inc); and then they are counted. All take the same
//   way, so what belongs together stays together, and what is written into CTRL holds for all from the tick of the store on.
//
// ---------------------------------------------------------------- the counting
//   Each counter has 6 bits of its own (few), and its 48 bits in LUT RAM (total). One adder goes round: in each tick it adds one
//   counter's few to its total. A load takes one of these ticks for its counter, at most one of three: so it is every counter's
//   turn after 32 ticks at the latest, and few holds 63.
//   A load is such a turn, too: it reads the sum, so it is right to the tick.
//   CLEAR cannot reach the LUT RAM at once: a bit a counter (none) says that its total is still to be taken as 0.
module perf #(
    parameter ON = 1                        // 0: no counters, all reads as 0
) (
    input  wire         clk,
    input  wire         reset,
    input  wire [17:0]  e_perf,             // from cpu.v, in flip-flops there
    input  wire [5:0]   m_event,            // from the caches and stage 4, one flip-flop each or a little more:
                                            //   0 the I-cache waits for a line   1 the D-cache works with the DDR3 for stage 4
                                            //   2 it asks for a line that it lacks   3 a dirty line waits to go to the DDR3
                                            //   4 a stack cache reads a line, 5 one writes a line
    input  wire         io_sel,
    input  wire         io_we,
    input  wire [1:0]   io_size,
    input  wire [11:0]  io_addr,
    input  wire [2:0]   io_wdata,
    output reg  [63:0]  io_rdata,
    output reg          io_ready
);
    always @(posedge clk) io_ready <= !reset & io_sel & !io_ready;
    generate if (ON == 0) begin : off
        always @(posedge clk) io_rdata <= 64'd0;
    end else begin : c
        localparam N = 21;
        // ================================================================ CTRL
        reg          run, main, w;                          // w: a store into CTRL; 1 in the tick of io_ready
        wire         clear = reset | (w & io_wdata[1]);
        wire         ctrl  = (io_size == 2'd2) & (io_addr == 12'd0);
        wire [4:0]   which = io_addr[7:3] - 5'd1;
        wire         one   = (io_size == 2'd3) & (io_addr[11:8] == 4'd0) & (io_addr[2:0] == 3'd0) & (which < N);
        wire         ask   = io_sel & !io_ready & one;      // (a store does no harm)
        always @(posedge clk) begin
            w <= !reset & io_sel & !io_ready & io_we & ctrl;
            if (reset)  {main, run} <= 2'b01;
            else if (w) {main, run} <= {io_wdata[2], io_wdata[0]};
        end

        // ================================================================ what happened in the tick
        wire         level0, io, hit, stall_hit, stall_miss, valid, holds, ld, sleeps, fault, jump, lack, mem, load, stack, counts, hw, own;
        assign {level0, io, hit, stall_hit, stall_miss, valid, holds, ld, sleeps, fault, jump, lack, mem, load, stack, counts, hw, own} = e_perf;
        reg  [5:0]   m, was;
        reg  [2:1]   cause;                                 // fetch waited for the I-cache, one and two ticks ago
        wire [5:0]   begins = m & ~was;
        always @(posedge clk) begin m <= m_event; was <= m; cause <= {cause[1], lack & m[0]}; end
        wire         stall = hit ? stall_hit : stall_miss;
        wire         held  = !fault & stall;
        wire         empty = fault | (!stall & !valid);     // a fault throws away what is in execute
        wire         goes  = !fault & !stall & valid & !holds;
        wire         waits = !fault & !stall & valid & holds;
        wire         done  = !fault & !stall;               // stage 4 is done with what it has
        wire         by_sc = hit | stack;                   // (a new line, too: then hit is 0)
        wire         go    = run & (!main | level0);
        wire         go_4  = run & (!main | own);           // for the instruction in stage 4
        reg  [N-1:0] inc;
        always @(posedge clk) begin
            // each tick is one of six
            inc[0]  <= go;                                  // TICKS
            inc[1]  <= go & goes;                           // STEPS
            inc[2]  <= go & empty;                          // EMPTY
            inc[3]  <= go & waits & ld;                     // LUWAIT
            inc[4]  <= go & waits & !ld & !sleeps;          // XWAIT
            inc[5]  <= go & held;                           // MEMWAIT
            inc[6]  <= go & waits & !ld & sleeps;           // SLEEP
            // parts of them. What fetch lacks reaches execute two ticks later, as a gap
            inc[7]  <= go & empty & cause[2];               // IMWAIT
            inc[8]  <= go & held & m[1];                    // DMWAIT
            inc[9]  <= go & held & io & !m[1];              // IOWAIT
            // how often
            inc[10] <= go_4 & done & counts;                // INSTRS
            inc[11] <= go & (fault | (!stall & !holds & jump));     // JUMPS
            inc[12] <= go_4 & done & mem & by_sc;           // STACKS
            inc[13] <= go_4 & done & mem & !by_sc & load;   // LOADS
            inc[14] <= go_4 & done & mem & !by_sc & !load;  // STORES
            inc[15] <= go & begins[0];                      // IMISS
            inc[16] <= go & begins[2];                      // DMISS
            inc[17] <= go & begins[3];                      // DWBACK
            inc[18] <= go & begins[4];                      // SFILL
            inc[19] <= go & begins[5];                      // SSPILL
            inc[20] <= run & done & hw;                     // INTRS
            if (clear) inc <= {N{1'b0}};
        end

        // ================================================================ the counters
        reg  [47:0]  total [0:31] /* synthesis syn_ramstyle = "distributed_ram" */;
        reg  [6*N-1:0] few;
        reg  [N-1:0] none;
        reg  [4:0]   round;                                 // whose turn it is
        wire [4:0]   at    = ask ? which : round;
        wire [47:0]  sum   = (total[at] & {48{!none[at]}}) + {42'd0, few[6 * at +: 6]};
        integer      i;
        always @(posedge clk) begin
            total[at] <= sum;
            if (reset)     round <= 5'd0;
            else if (!ask) round <= (round == N - 1) ? 5'd0 : round + 5'd1;
            for (i = 0; i < N; i = i + 1) begin
                few[6 * i +: 6] <= clear ? 6'd0 : (at == i) ? {5'd0, inc[i]} : few[6 * i +: 6] + {5'd0, inc[i]};
                none[i]         <= clear | (none[i] & (at != i));
            end
            io_rdata <= one ? {16'd0, sum} : ctrl ? {61'd0, main, 1'b0, run} : 64'd0;
        end
    end endgenerate
endmodule
