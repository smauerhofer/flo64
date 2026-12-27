// ddr3.v: the 1 GB of DDR3 as a memory of lines of 32 bytes, for the caches. Inside: Gowin's
// controller (DDR3_Memory_Interface_Top), its PLL, and the way between the two clocks. ddr3.md.
//
// ---------------------------------------------------------------- the port, in step with clk
//   sel with we, addr, wdata, bytes: hold until take = 1. In that tick they are taken into
//   registers here, and the next sel may come at once (it waits for its take).
//   A write is done with that. bytes: a 1 for each byte that is written.
//   A read's line is in rdata when rvalid = 1, for one tick (rdata stays until the next read's).
//   One after the other: a read sees every write before it. (The video unit's reads, below, go in between.)
//   ready = 0: the controller still calibrates itself after loading; take waits for it.
//   error = 1 for a tick: a line did not come. rvalid then comes too, with anything in rdata.
//   reset: a read on its way is forgotten. The DDR3 itself and what is in it stay as they are.
//
// ---------------------------------------------------------------- the two clocks
//   The controller has its own clock (d_clk, 100 MHz), not in step with clk. An order stands in
//   the registers c_*; then c_order turns over, and goes through three flip-flops of the other clock.
//   So everything has stood for more than a tick when it is taken there. The answer
//   comes back the same way: d_line, then d_answer turns over. The video unit's port is on the controller's clock itself.
//
// ---------------------------------------------------------------- the blitter's port, on d_clk too
//   b_sel with the rest holds until b_take = 1; a new one may be there in the next tick. A read's line comes in v_data with b_valid = 1,
//   in the order of the reads. What was taken comes before every later order of the other two. The blitter comes last: after the video
//   unit and the processor.
module ddr3 (
    input  wire         clk,                // 50 MHz
    input  wire         reset,

    input  wire         sel,
    input  wire         we,
    input  wire [29:5]  addr,
    input  wire [255:0] wdata,
    input  wire [31:0]  bytes,
    output wire         take,
    output reg          rvalid,
    output wire [255:0] rdata,
    output wire         ready,
    output reg          error,

    // ---- the video unit's port, in step with v_clk: v_sel with v_addr hold until v_take; a new one may come in every
    //      tick. The lines come in the same order, v_valid = 1 for a tick each. They can only be read.
    output wire         v_clk,
    input  wire         v_sel,
    input  wire [29:5]  v_addr,
    output wire         v_take,
    output reg          v_valid,
    output reg  [255:0] v_data,

    // ---- the blitter's port, in step with v_clk
    input  wire         b_sel,
    input  wire         b_we,
    input  wire [29:5]  b_addr,
    input  wire [255:0] b_wdata,
    input  wire [31:0]  b_bytes,
    output wire         b_take,
    output reg          b_valid,
    output wire         busy,               // an order of clk's port is not with the controller yet, or its line not here

    // ---- the DDR3 chips
    output wire [14:0]  ddr_addr,
    output wire [2:0]   ddr_bank,
    output wire         ddr_cs,
    output wire         ddr_ras,
    output wire         ddr_cas,
    output wire         ddr_we,
    output wire         ddr_ck,
    output wire         ddr_ck_n,
    output wire         ddr_cke,
    output wire         ddr_odt,
    output wire         ddr_reset_n,
    output wire [3:0]   ddr_dm,
    inout  wire [31:0]  ddr_dq,
    inout  wire [3:0]   ddr_dqs,
    inout  wire [3:0]   ddr_dqs_n
);
    // ================================================================ the start: once, after loading
`ifdef FLO64_SIM
    localparam   START = 6;
`else
    localparam   START = 15;                // 0.7 ms
`endif
    reg  [START:0] count = 0;
    reg          on = 0;
    wire         clk400, lock, run, d_clk, d_ready;
    always @(posedge clk) begin
        if (!count[START]) count <= count + 1'b1;
        on <= count[START];
    end
    ddr3_pll pll (.clk(clk), .reset(!on), .run(run), .clk400(clk400), .lock(lock));

    // ================================================================ the orders, clk
    reg          c_order = 0, c_we = 0, c_forget = 0, c_error = 0;
    reg  [29:5]  c_addr;
    reg  [255:0] c_wdata;
    reg  [31:0]  c_bytes;
    reg  [2:0]   c_answer = 0;              // d_answer, on its way
    reg  [1:0]   c_ready = 0;
    reg          d_answer = 0, d_error = 0;
    reg  [255:0] d_line;
    assign       busy = (c_order != c_answer[2]);        // (so no order is taken before the last read's rvalid)
    assign       ready = c_ready[1];
    assign       take  = sel & ready & !busy & !reset;
    assign       rdata = d_line;
    always @(posedge clk) begin
        c_answer <= {c_answer[1:0], d_answer};
        c_ready  <= {c_ready[0], d_ready};
        if (take) begin
            c_order <= !c_order; c_we <= we; c_addr <= addr; c_wdata <= wdata; c_bytes <= bytes;
        end
        c_forget <= (c_forget | reset) & busy;
        rvalid   <= !reset & !c_forget & (c_answer[2] != c_answer[1]) & !c_we;
        c_error  <= d_error;                // (it stands long before the answer turns over)
        error    <= !reset & !c_forget & (c_answer[2] != c_answer[1]) & !c_we & c_error;
    end

    // ================================================================ the controller's side, d_clk
    // One place for an order, d_*: it stands until the controller takes it, then the next one is there. cmd_en is 1 only with
    // cmd_ready, wr_data_en only with wr_data_rdy: right whether the core looks at both or relies on the user to have looked. So reads follow each other without waiting for their lines.
    // The video unit comes first, but after 16 of its lines the processor gets one order in, if it waits.
    wire         cmd_ready, wr_ready, rd_valid;
    wire [255:0] rd_data;
    reg  [2:0]   d_order = 0;
    reg          d_en = 0, d_wen = 0, d_we = 0, d_busy = 0;     // d_busy: the processor's order is in d_* or with the controller
    reg  [29:5]  d_addr;
    reg          d_mine = 0;                                    // the order in d_* is the processor's
    reg          d_blit = 0;                                    // the blitter's
    reg  [255:0] d_wdata;
    reg  [31:0]  d_mask;
    reg  [11:0]  d_time = 0;
    reg  [3:0]   turns = 0;
    reg          turn = 0;                                      // the processor's turn
    // The lines come in the order they were asked for. on_way: how many of the video unit's and the blitter's are to come, tag says whose each is; ahead: how many of
    // them come before the processor's
    reg  [5:0]   on_way = 0, ahead = 0;
    reg          d_read = 0, room = 0;                          // the processor's read is with the controller
    wire         d_new  = (d_order[2] != d_answer) & !d_busy;
    wire         free   = (!d_en | cmd_ready) & !d_wen & d_ready;           // (the data's register is free: so no wide choice hangs on wr_ready)
    wire         pick_c = free & d_new & (!v_sel | turn);
    wire         pick_v = free & v_sel & !pick_c & room;
    wire         pick_b = free & b_sel & !v_sel & !d_new & room;
    wire         taken  = d_en & cmd_ready & !d_we;             // a read goes to the controller
    wire         v_line = rd_valid & !(d_read & (ahead == 6'd0));
    wire         c_line = rd_valid & d_read & (ahead == 6'd0);
    wire         late   = &d_time;
    assign       v_take = pick_v;
    assign       b_take = pick_b;
    reg          tag [0:63] /* synthesis syn_ramstyle = "distributed_ram" */;
    reg  [5:0]   tag_w = 0, tag_r = 0;
    wire         whose = tag[tag_r];                            // 1: the blitter's
    assign       v_clk  = d_clk;
    initial      begin v_valid = 0; b_valid = 0; end
    always @(posedge d_clk) begin
        d_order <= {d_order[1:0], c_order};
        if (cmd_ready) d_en  <= 1'b0;
        if (wr_ready)  d_wen <= 1'b0;
        if (pick_c | pick_v | pick_b) begin
            d_en   <= 1'b1;
            d_wen  <= (pick_c & c_we) | (pick_b & b_we);
            d_we   <= (pick_c & c_we) | (pick_b & b_we);
            d_mine <= pick_c;
            d_blit <= pick_b;
            d_addr <= pick_c ? c_addr : v_sel ? v_addr : b_addr;
        end
        if (!d_wen) begin d_wdata <= d_new ? c_wdata : b_wdata; d_mask <= d_new ? ~c_bytes : ~b_bytes; end
        if (taken & !d_mine) begin tag[tag_w] <= d_blit; tag_w <= tag_w + 1'b1; end
        if (v_line) tag_r <= tag_r + 1'b1;
        if (pick_c)                     begin turns <= 4'd0; turn <= 1'b0; end
        else if (!d_new)                begin turns <= 4'd0; turn <= 1'b0; end
        else if (pick_v)                begin turns <= turns + 1'b1; turn <= turn | (&turns); end
        // ---- the lines on their way
        on_way <= on_way + (taken & !d_mine) - v_line;
        room   <= (on_way < 6'd40);
        if (taken & d_mine) begin ahead <= on_way - v_line; d_read <= 1'b1; end
        else if (v_line & d_read) ahead <= ahead - 1'b1;
        // ---- the processor's order
        d_time <= d_busy ? d_time + 1'b1 : 12'd0;
        if (pick_c) d_busy <= 1'b1;
        else if (d_busy & (c_we ? !(d_mine & (d_en | d_wen)) : (c_line | late))) begin
            d_busy   <= 1'b0;
            d_answer <= !d_answer;
            d_error  <= !c_we & !c_line;
            d_read   <= 1'b0;
        end
        if (c_line) d_line <= rd_data;
        v_valid <= v_line & !whose;
        b_valid <= v_line &  whose;
        if (v_line) v_data <= rd_data;
    end

    // The controller's address: the rank (there is one), 3 bits bank, 15 bits row, 10 bits column, in
    // words of 32 bits. A line is a burst of 8 words.
    DDR3_Memory_Interface_Top mc (
        .clk(clk), .pll_stop(run), .memory_clk(clk400), .pll_lock(lock), .rst_n(on), .clk_out(d_clk), .ddr_rst(),
        .init_calib_complete(d_ready),
        .cmd_ready(cmd_ready), .cmd({2'b00, !d_we}), .cmd_en(d_en & cmd_ready), .addr({1'b0, d_addr, 3'b000}),
        .wr_data_rdy(wr_ready), .wr_data(d_wdata), .wr_data_en(d_wen & wr_ready), .wr_data_end(d_wen & wr_ready), .wr_data_mask(d_mask),
        .rd_data(rd_data), .rd_data_valid(rd_valid), .rd_data_end(),
        .sr_req(1'b0), .ref_req(1'b0), .sr_ack(), .ref_ack(), .burst(1'b0),
        .O_ddr_addr(ddr_addr), .O_ddr_ba(ddr_bank), .O_ddr_cs_n(ddr_cs), .O_ddr_ras_n(ddr_ras), .O_ddr_cas_n(ddr_cas),
        .O_ddr_we_n(ddr_we), .O_ddr_clk(ddr_ck), .O_ddr_clk_n(ddr_ck_n), .O_ddr_cke(ddr_cke), .O_ddr_odt(ddr_odt),
        .O_ddr_reset_n(ddr_reset_n), .O_ddr_dqm(ddr_dm), .IO_ddr_dq(ddr_dq), .IO_ddr_dqs(ddr_dqs), .IO_ddr_dqs_n(ddr_dqs_n));
endmodule
