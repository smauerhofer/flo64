// dcache.v: the data cache of the flo64 computer, 32 KB, 2 ways, lines of 32 bytes, write-back; the buffer
// for what goes to the DDR3; and the write-through region. cache.md, ../cpu/cpu.md "The caches".
//
// ---------------------------------------------------------------- who asks
//   1. stage 4's data port (memaccess.v, bus.v): m_sel and the b_* hold until m_ready; m_rdata, the whole
//      line, is there in that tick. A hit: ready in the second tick of m_sel.
//   2. a load on the short way: q_index (bits 13..5) comes from execute, a tick before the load is in
//      stage 4; there q_hit and q_cell answer at once for x_addr. q_hit = 0 says nothing: the load
//      then comes on the data port. Only in ticks in which nobody else uses the block RAMs.
//   3. the I-cache, when it lacks a line: i_sel, i_addr hold until i_ready, with i_rdata. It gets the line
//      from here, or from the DDR3 past the D-cache. While the DDR3 works for it, stage 4 goes on.
//
// ---------------------------------------------------------------- the write buffer: one line
//   wb_*, with a bit for each byte. In it is
//   - a dirty line that was thrown out: it goes after the line that takes its place was asked for; or
//   - stores into the write-through region (wb_wc), as long as they fall into the same line. It goes when it is
//     full, when 32 ticks bring no store, when a device is asked (flush), or when it is in somebody's way.
//   Whoever wants the line that waits there lets it go first, and then reads it from the DDR3, which
//   does one order after the other. So everybody sees the newest bytes.
//
// ---------------------------------------------------------------- the write-through region
//   It is never in the D-cache. The line that was read last stays usable in the DDR3's answer register
//   (last_v), until something else is read, something is stored there, or a device is asked (it may have
//   been the blitter, whether it is done).
module dcache (
    input  wire         clk,
    input  wire         reset,

    // ---- stage 4's data port
    input  wire         m_sel,
    input  wire         b_we,
    input  wire         b_line,
    input  wire [29:3]  b_addr,
    input  wire [7:0]   b_be,
    input  wire [255:0] b_wdata,
    output wire [255:0] m_rdata,
    output wire         m_ready,

    // ---- a load on the short way
    input  wire [13:5]  q_index,
    input  wire [29:3]  x_addr,
    output wire         q_hit,
    output wire [63:0]  q_cell,

    // ---- the I-cache
    input  wire         i_sel,
    input  wire [29:5]  i_addr,
    output wire [255:0] i_rdata,
    output wire         i_ready,

    // ---- the write-through region (../computer/address-map.md), a device is asked
    input  wire [29:12] wt_base,
    input  wire [29:12] wt_mask,            // 0 in the bits inside the region
    input  wire         wt_on,
    input  wire         flush,
    output wire [2:0]   perf,               // for the performance counters (../cpu/perf.v)
    output reg          old,                // something stored there before flush has not gone to the DDR3 yet (../display/blitter.v)

    // ---- the DDR3 (../ddr3/ddr3.v)
    output wire         d_sel,
    output wire         d_we,
    output wire [29:5]  d_addr,
    output wire [255:0] d_wdata,
    output wire [31:0]  d_bytes,
    input  wire         d_take,
    input  wire         d_rvalid,
    input  wire [255:0] d_rdata
);
    // ================================================================ after a reset all lines are dropped
    reg  [9:0]   clear;                            // 512: done
    wire         clearing = !clear[9];
    always @(posedge clk)
        if (reset) clear <= 10'd0;
        else if (clearing) clear <= clear + 1'b1;

    // ================================================================ the block RAMs
    localparam [2:0] IDLE = 0, LOOK = 1, ORDER = 2, FILL = 3, ILOOK = 4, IORDER = 5;
    reg  [2:0]   state;
    reg          i_busy;                           // the DDR3 reads a line for the I-cache
    wire         idle  = (state == IDLE) & !clearing;
    wire         m_go  = idle & m_sel;
    wire         i_go  = idle & !m_sel & i_sel & !i_busy;
    wire [8:0]   index = m_sel ? b_addr[13:5] : (i_sel & !i_busy) ? i_addr[13:5] : q_index;
    wire [255:0] q0, q1;
    wire [17:0]  t0, t1;                           // valid, dirty, bits 29..14
    wire         we0, we1;
    wire [255:0] in0, in1;
    wire [17:0]  tag_in;
    wire [8:0]   wa = clearing ? clear[8:0] : b_addr[13:5];
    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : cells
            cacheram way0 (clk, index, q0[64*g +: 64], we0, wa, in0[64*g +: 64]);
            cacheram way1 (clk, index, q1[64*g +: 64], we1, wa, in1[64*g +: 64]);
        end
    endgenerate
    cacheram #(18) tag0 (clk, index, t0, we0 | clearing, wa, tag_in);
    cacheram #(18) tag1 (clk, index, t1, we1 | clearing, wa, tag_in);

    // which way was used last: the other one goes
    reg          used [0:511] /* synthesis syn_ramstyle = "distributed_ram" */;
    wire         used_we, used_way;
    wire [8:0]   used_at;
    always @(posedge clk) if (used_we) used[used_at] <= used_way;
`ifdef FLO64_SIM
    integer      k;
    initial for (k = 0; k < 512; k = k + 1) used[k] = 1'b0;
`endif

    // ================================================================ the short way
    reg          q_ok;
    always @(posedge clk) q_ok <= !reset & idle & !m_sel & !(i_sel & !i_busy);
    wire         qh0 = t0[17] & (t0[15:0] == x_addr[29:14]), qh1 = t1[17] & (t1[15:0] == x_addr[29:14]);
    wire [255:0] q_line = ({256{qh0}} & q0) | ({256{qh1}} & q1);
    assign       q_hit  = q_ok & (qh0 | qh1);
    assign       q_cell = q_line[{x_addr[4:3], 6'd0} +: 64];

    // ================================================================ stage 4's data port, the I-cache
    wire         mh0 = t0[17] & (t0[15:0] == b_addr[29:14]), mh1 = t1[17] & (t1[15:0] == b_addr[29:14]);
    wire         ih0 = t0[17] & (t0[15:0] == i_addr[29:14]), ih1 = t1[17] & (t1[15:0] == i_addr[29:14]);
    reg          wt, wb_v, wb_go, wb_wc, last_v, o_sel;
    reg  [29:5]  wb_addr, last_addr;
    reg  [31:0]  wb_bytes;
    reg  [255:0] wb_data;
    reg  [4:0]   wb_time;
    reg          old_way;                          // the way that goes
    wire         m_hit   = mh0 | mh1;
    wire         i_hit   = ih0 | ih1;
    wire         wb_same = wb_v & (wb_addr == b_addr[29:5]), wb_same_i = wb_v & (wb_addr == i_addr);
    wire         way     = m_hit ? mh1 : old_way;
    wire         dirty   = !m_hit & (old_way ? &t1[17:16] : &t0[17:16]);
    wire [31:0]  bytes   = !b_we ? 32'd0 : b_line ? 32'hFFFF_FFFF : ({24'd0, b_be} << {b_addr[4:3], 3'd0});

    wire         look    = (state == LOOK);
    wire         last_hit = last_v & (last_addr == b_addr[29:5]);
    // the write-through region
    wire         wc_in   = look & wt & b_we & (!wb_v | (wb_same & wb_wc & !wb_go));
    wire         wt_done = wc_in | (look & wt & !b_we & last_hit & !wb_same);
    // the cache
    wire         whole   = b_we & b_line;          // nothing need be read for it
    wire         evict   = look & !wt & dirty & !wb_v;
    wire         put     = look & !wt & (m_hit ? b_we : (whole & (!dirty | !wb_v) & !wb_same));
    wire         hit_done = look & !wt & (m_hit | put);
    wire         need    = look & ((wt & !b_we & !last_hit) | (!wt & !m_hit & !whole & (!dirty | !wb_v))) & !wb_same;
    wire         blocked = (look & wb_v & !wt_done & !hit_done & !need) | ((state == ILOOK) & wb_same_i & !i_hit);
    wire         fill    = (state == FILL) & d_rvalid;

    assign m_ready = hit_done | wt_done | fill;
    assign m_rdata = (look & !wt) ? (({256{mh0}} & q0) | ({256{mh1}} & q1)) : d_rdata;
    assign i_ready = ((state == ILOOK) & i_hit) | (i_busy & d_rvalid);
    assign i_rdata = i_busy ? d_rdata : (({256{ih0}} & q0) | ({256{ih1}} & q1));

    // ---- what is written: the line with the store's bytes in it
    wire [255:0] mask;
    generate for (g = 0; g < 32; g = g + 1) begin : masks assign mask[8*g +: 8] = {8{bytes[g]}}; end endgenerate
    assign in0 = (b_wdata & mask) | ((fill ? d_rdata : q0) & ~mask);
    assign in1 = (b_wdata & mask) | ((fill ? d_rdata : q1) & ~mask);
    wire         store = put | (fill & !wt);
    assign we0 = store & !(fill ? old_way : way);
    assign we1 = store &  (fill ? old_way : way);
    assign tag_in = clearing ? 18'd0 : {1'b1, b_we, b_addr[29:14]};

    wire         q_used = q_hit;
    assign used_we  = q_used | hit_done | (fill & !wt);
    assign used_at  = q_used ? x_addr[13:5] : b_addr[13:5];
    assign used_way = q_used ? qh1 : fill ? old_way : way;

    always @(posedge clk) begin
        if (m_go) begin
            wt      <= wt_on & (((b_addr[29:12] ^ wt_base) & wt_mask) == 18'd0);
            old_way <= !used[b_addr[13:5]];
        end
        case (state)
            IDLE:    if (m_go) state <= LOOK; else if (i_go) state <= ILOOK;
            LOOK:    if (need) begin state <= ORDER; o_sel <= 1'b1; end
                     else if (m_ready) state <= IDLE;
            ORDER:   if (d_take) begin state <= FILL; o_sel <= 1'b0; end
            FILL:    if (d_rvalid) state <= IDLE;
            ILOOK:   if (i_hit) state <= IDLE;
                     else if (!wb_same_i) begin state <= IORDER; o_sel <= 1'b1; end
            default: if (d_take) begin state <= IDLE; o_sel <= 1'b0; i_busy <= 1'b1; end
        endcase
        if (i_busy & d_rvalid) i_busy <= 1'b0;

        // ---- the write-through region's last line
        if ((state == FILL) & d_rvalid) begin last_v <= wt; last_addr <= b_addr[29:5]; end
        if ((o_sel & d_take) | wc_in | flush) last_v <= 1'b0;

        // ---- the write buffer
        wb_time <= wc_in ? 5'd0 : wb_time + 1'b1;
        if (wb_v & (blocked | flush | (&wb_bytes) | (&wb_time))) wb_go <= 1'b1;
        if (!o_sel & wb_v & wb_go & d_take) wb_v <= 1'b0;
        if (evict) begin
            wb_v <= 1'b1; wb_go <= 1'b1; wb_wc <= 1'b0; wb_bytes <= 32'hFFFF_FFFF;
            wb_addr <= {old_way ? t1[15:0] : t0[15:0], b_addr[13:5]};
        end
        if (wc_in) begin
            wb_v <= 1'b1; wb_go <= wb_v & flush; wb_wc <= 1'b1; wb_addr <= b_addr[29:5];
            wb_bytes <= bytes | (wb_bytes & {32{wb_v}});
        end
        if (evict | wc_in)
            wb_data <= evict ? (old_way ? q1 : q0) : ((b_wdata & mask) | (wb_data & ~mask));

        if (reset) begin
            state <= IDLE; o_sel <= 1'b0; i_busy <= 1'b0; last_v <= 1'b0; wb_v <= 1'b0; wb_go <= 1'b0;
        end
    end

    // it works with the DDR3 for stage 4 (in a second tick of LOOK it waits for the write buffer); it asks for a line; a dirty line waits
    reg          looked;
    always @(posedge clk) looked <= look;
    assign perf = {wb_v & !wb_wc, state == ORDER, (state == ORDER) | (state == FILL) | (look & looked)};

    always @(posedge clk) old <= !reset & wb_v & (flush | old) & !(!o_sel & wb_go & d_take);

    // ================================================================ the DDR3: a read goes first
    assign d_sel   = o_sel | (wb_v & wb_go);
    assign d_we    = !o_sel;
    assign d_addr  = !o_sel ? wb_addr : (state == IORDER) ? i_addr : b_addr[29:5];
    assign d_wdata = wb_data;
    assign d_bytes = wb_bytes;
endmodule
