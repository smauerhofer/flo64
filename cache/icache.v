// icache.v: the instruction cache of the flo64 computer, 32 KB, 2 ways, lines of 32 bytes. cache.md,
// ../cpu/cpu.md "The caches".
//
// ---------------------------------------------------------------- fetch's line port
//   next_line: the line that line_addr will be after the edge; so the block RAMs answer in the first tick
//   of l_sel, and a hit takes 1 tick. l_sel and l_addr hold until l_ready; l_rdata is there in that tick.
//   A line that is not here is asked from the D-cache (i_*), and goes to fetch in the tick in which it comes.
//
// ---------------------------------------------------------------- code that a program writes
//   snoop: a store is in stage 4, into snoop_line. If the line is here it is dropped 2 ticks later. That is soon
//   enough: cpu.v asks for no line before the store is in the D-cache, and that takes longer.
//   So that fetch and the stores do not wait for each other, the tags are there twice (tag*, stag*).
//   A line on its way from the D-cache that a store changes meanwhile is not kept (bad).
//
// ---------------------------------------------------------------- the ticks of a change
//   In the tick after a write to the tags (clash) nothing is said: the block RAMs may have read the old ones.
//   A new line's tags are written a tick after it, or later if a line is dropped just then (new_v).
module icache (
    input  wire         clk,
    input  wire         reset,
    input  wire [29:5]  next_line,
    input  wire         l_sel,
    input  wire [29:5]  l_addr,
    output wire [255:0] l_rdata,
    output wire         l_ready,
    input  wire         snoop,
    input  wire [29:5]  snoop_line,
    // ---- the D-cache
    output reg          i_sel,
    output wire [29:5]  i_addr,
    input  wire [255:0] i_rdata,
    input  wire         i_ready
);
    reg  [9:0]   clear;                            // after a reset all lines are dropped; 512: done
    wire         clearing = !clear[9];
    always @(posedge clk)
        if (reset) clear <= 10'd0;
        else if (clearing) clear <= clear + 1'b1;

    // ================================================================ the block RAMs
    wire [255:0] q0, q1;
    wire [16:0]  t0, t1, s0, s1;                   // valid, bits 29..14
    reg          way;                              // the one that goes
    wire         fill = i_sel & i_ready;
    wire         tw0, tw1;
    wire [8:0]   ta;
    wire [16:0]  td;
    reg          a_v, b_v;                         // a store, one and two ticks later
    reg  [29:5]  a_line, b_line;
    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : cells
            cacheram way0 (clk, next_line[13:5], q0[64*g +: 64], fill & !way, l_addr[13:5], i_rdata[64*g +: 64]);
            cacheram way1 (clk, next_line[13:5], q1[64*g +: 64], fill &  way, l_addr[13:5], i_rdata[64*g +: 64]);
        end
    endgenerate
    cacheram #(17) tag0  (clk, next_line[13:5], t0, tw0, ta, td);
    cacheram #(17) tag1  (clk, next_line[13:5], t1, tw1, ta, td);
    cacheram #(17) stag0 (clk, a_line[13:5],    s0, tw0, ta, td);
    cacheram #(17) stag1 (clk, a_line[13:5],    s1, tw1, ta, td);

    // ================================================================ fetch
    reg          clash;
    wire         h0 = t0[16] & (t0[15:0] == l_addr[29:14]), h1 = t1[16] & (t1[15:0] == l_addr[29:14]);
    wire         look = l_sel & !i_sel & !clash;
    wire         hit  = look & (h0 | h1);
    assign l_ready = hit | fill;
    assign l_rdata = i_sel ? i_rdata : (({256{h0}} & q0) | ({256{h1}} & q1));
    assign i_addr  = l_addr;

    // the way that was used last: the other one goes
    reg          used [0:511] /* synthesis syn_ramstyle = "distributed_ram" */;
    always @(posedge clk) if (l_ready) used[l_addr[13:5]] <= fill ? way : h1;
`ifdef FLO64_SIM
    integer      k;
    initial for (k = 0; k < 512; k = k + 1) used[k] = 1'b0;
`endif

    // ================================================================ the stores
    // b_*: the tags of the store's set are there; drop its line. After a write to the same set in the
    // tick of the reading they are not to be trusted: again (a store waits long enough for that).
    reg          b_clash;
    wire         d0 = b_v & (b_clash | (s0[16] & (s0[15:0] == b_line[29:14])));
    wire         d1 = b_v & (b_clash | (s1[16] & (s1[15:0] == b_line[29:14])));
    wire         drop = d0 | d1;

    // ================================================================ a new line
    reg          new_v, new_way, bad;
    reg  [29:5]  new_line;
    wire         changes = (a_v & (a_line == l_addr)) | (b_v & (b_line == l_addr)) | (snoop & (snoop_line == l_addr));
    wire         new_changes = (a_v & (a_line == new_line)) | (b_v & (b_line == new_line)) | (snoop & (snoop_line == new_line));
    wire         new_go = new_v & !drop & !clearing;
    assign tw0 = clearing | d0 | (new_go & !new_way);
    assign tw1 = clearing | d1 | (new_go &  new_way);
    assign ta  = clearing ? clear[8:0] : drop ? b_line[13:5] : new_line[13:5];
    assign td  = {new_go & !bad & !new_changes, new_line[29:14]};
    always @(posedge clk) begin
        a_v     <= snoop & !reset;
        a_line  <= snoop_line;
        b_v     <= a_v & !reset;
        b_line  <= a_line;
        b_clash <= (tw0 | tw1) & (ta == a_line[13:5]);
        clash   <= reset | clearing | tw0 | tw1 | fill | new_v;
        // ---- ask the D-cache
        if (look & !hit) begin i_sel <= 1'b1; way <= !used[l_addr[13:5]]; end
        else if (i_ready) i_sel <= 1'b0;
        // ---- what comes from there
        if (fill) begin new_v <= 1'b1; new_way <= way; new_line <= l_addr; bad <= bad | changes; end
        else begin
            if (new_go) new_v <= 1'b0;
            bad <= (i_sel & (bad | changes)) | (new_v & (bad | new_changes));
        end
        if (reset) begin i_sel <= 1'b0; new_v <= 1'b0; bad <= 1'b0; end
    end
endmodule
