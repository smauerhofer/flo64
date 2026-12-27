// top.v: the DDR3 test on the Tang Console 138K. ddr3.md.
module top (
    input  wire        clk,                 // 50 MHz
    input  wire        s1_n,                // begin again
    output wire        uart_tx,
    output wire [14:0] ddr_addr,
    output wire [2:0]  ddr_bank,
    output wire        ddr_cs, ddr_ras, ddr_cas, ddr_we, ddr_ck, ddr_ck_n, ddr_cke, ddr_odt, ddr_reset_n,
    output wire [3:0]  ddr_dm,
    inout  wire [31:0] ddr_dq,
    inout  wire [3:0]  ddr_dqs, ddr_dqs_n
);
    reg  [1:0]   s1 = 0;
    reg  [16:0]  count = 0;
    reg          reset = 1;
    always @(posedge clk) begin
        s1    <= {s1[0], s1_n};
        count <= !s1[1] ? 17'd0 : count[16] ? count : count + 1'b1;
        reset <= !count[16];
    end
    wire         sel, we, take, rvalid, ready, error;
    wire [29:5]  addr;
    wire [255:0] wdata, rdata;
    wire [31:0]  bytes;
    ddr3test test (.clk(clk), .reset(reset), .uart_tx(uart_tx), .sel(sel), .we(we), .addr(addr), .wdata(wdata),
        .bytes(bytes), .take(take), .rvalid(rvalid), .rdata(rdata), .ready(ready), .error(error));
    ddr3 mem (.b_sel(1'b0), .b_we(1'b0), .b_addr(25'd0), .b_wdata(256'd0), .b_bytes(32'd0),
        .clk(clk), .reset(reset), .sel(sel), .we(we), .addr(addr), .wdata(wdata), .bytes(bytes), .take(take),
        .rvalid(rvalid), .rdata(rdata), .ready(ready), .error(error), .v_sel(1'b0), .v_addr(25'd0), .ddr_addr(ddr_addr), .ddr_bank(ddr_bank),
        .ddr_cs(ddr_cs), .ddr_ras(ddr_ras), .ddr_cas(ddr_cas), .ddr_we(ddr_we), .ddr_ck(ddr_ck), .ddr_ck_n(ddr_ck_n),
        .ddr_cke(ddr_cke), .ddr_odt(ddr_odt), .ddr_reset_n(ddr_reset_n), .ddr_dm(ddr_dm), .ddr_dq(ddr_dq),
        .ddr_dqs(ddr_dqs), .ddr_dqs_n(ddr_dqs_n));
endmodule
