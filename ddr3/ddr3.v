// ddr3.v: the 1 GB of DDR3 as a memory of lines of 32 bytes, for the caches. Inside: Gowin's
// controller (DDR3_Memory_Interface_Top), its PLL, and the way between the two clocks. ddr3.md.
//
// ---------------------------------------------------------------- the port, in step with clk
//   sel with we, addr, wdata, bytes: hold until take = 1. In that tick they are taken into
//   registers here, and the next sel may come at once (it waits for its take).
//   A write is done with that. bytes: a 1 for each byte that is written.
//   A read's line is in rdata when rvalid = 1, for one tick (rdata stays until the next read's).
//   One after the other: a read sees every write before it.
//   ready = 0: the controller still calibrates itself after loading; take waits for it.
//   error = 1 for a tick: a line did not come. rvalid then comes too, with anything in rdata.
//   reset: a read on its way is forgotten. The DDR3 itself and what is in it stay as they are.
//
// ---------------------------------------------------------------- the two clocks
//   The controller has its own clock (d_clk, 100 MHz), not in step with clk. An order stands in
//   the registers c_*; then c_order turns over, and goes through three flip-flops of the other clock.
//   So everything has stood for more than a tick when it is taken there. The answer
//   comes back the same way: d_line, then d_answer turns over.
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
    wire         busy = (c_order != c_answer[2]);        // (so no order is taken before the last read's rvalid)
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
    // cmd_en and wr_data_en come for one tick, a tick after both ready were seen. One order at a time.
    wire         cmd_ready, wr_ready, rd_valid;
    wire [255:0] rd_data;
    reg  [2:0]   d_order = 0;
    reg          d_en = 0, d_wen = 0, d_busy = 0;
    reg  [11:0]  d_time;
    wire         d_new = (d_order[2] != d_answer) & !d_busy;
    always @(posedge d_clk) begin
        d_order <= {d_order[1:0], c_order};
        d_en    <= 1'b0;
        d_wen   <= 1'b0;
        d_time  <= d_time + 1'b1;
        if (d_new) begin
            d_time <= 12'd0;
            if (cmd_ready & wr_ready & d_ready) begin
                d_en   <= 1'b1;
                d_wen  <= c_we;
                d_busy <= 1'b1;
            end
        end else if (d_busy & (c_we | rd_valid | (&d_time))) begin
            d_busy   <= 1'b0;
            d_answer <= !d_answer;
            d_error  <= !c_we & !rd_valid;
        end
        if (rd_valid) d_line <= rd_data;
    end

    // The controller's address: the rank (there is one), 3 bits bank, 15 bits row, 10 bits column, in
    // words of 32 bits. A line is a burst of 8 words.
    DDR3_Memory_Interface_Top mc (
        .clk(clk), .pll_stop(run), .memory_clk(clk400), .pll_lock(lock), .rst_n(on), .clk_out(d_clk), .ddr_rst(),
        .init_calib_complete(d_ready),
        .cmd_ready(cmd_ready), .cmd({2'b00, !c_we}), .cmd_en(d_en), .addr({1'b0, c_addr, 3'b000}),
        .wr_data_rdy(wr_ready), .wr_data(c_wdata), .wr_data_en(d_wen), .wr_data_end(d_wen), .wr_data_mask(~c_bytes),
        .rd_data(rd_data), .rd_data_valid(rd_valid), .rd_data_end(),
        .sr_req(1'b0), .ref_req(1'b0), .sr_ack(), .ref_ack(), .burst(1'b0),
        .O_ddr_addr(ddr_addr), .O_ddr_ba(ddr_bank), .O_ddr_cs_n(ddr_cs), .O_ddr_ras_n(ddr_ras), .O_ddr_cas_n(ddr_cas),
        .O_ddr_we_n(ddr_we), .O_ddr_clk(ddr_ck), .O_ddr_clk_n(ddr_ck_n), .O_ddr_cke(ddr_cke), .O_ddr_odt(ddr_odt),
        .O_ddr_reset_n(ddr_reset_n), .O_ddr_dqm(ddr_dm), .IO_ddr_dq(ddr_dq), .IO_ddr_dqs(ddr_dqs), .IO_ddr_dqs_n(ddr_dqs_n));
endmodule
