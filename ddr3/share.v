// share.v: two devices at the blitter's port of ddr3.v: the blitter (g_) and the picture decoder (j_), which only writes (ddr3.md, "Two at
// the blitter's port"). All in step with the controller's clock.
//   Who has the port keeps it until his order is taken; then it is the other's turn, if he waits. The orders pass through without a register,
//   so what a device sees taken is with the controller, and comes before every later order of the video unit and the processor.
module share (
    input  wire         d_clk,
    input  wire         g_sel,
    input  wire         g_we,
    input  wire [29:5]  g_addr,
    input  wire [255:0] g_wdata,
    input  wire [31:0]  g_bytes,
    output wire         g_take,
    input  wire         j_sel,
    input  wire [29:5]  j_addr,
    input  wire [255:0] j_wdata,
    input  wire [31:0]  j_bytes,
    output wire         j_take,
    // ---- to ddr3.v
    output wire         b_sel,
    output wire         b_we,
    output wire [29:5]  b_addr,
    output wire [255:0] b_wdata,
    output wire [31:0]  b_bytes,
    input  wire         b_take
);
    reg         who = 0;                        // 1: the picture decoder
    assign      b_sel   = who ? j_sel : g_sel;
    assign      b_we    = who | g_we;
    assign      b_addr  = who ? j_addr  : g_addr;
    assign      b_wdata = who ? j_wdata : g_wdata;
    assign      b_bytes = who ? j_bytes : g_bytes;
    assign      g_take  = b_take & !who;
    assign      j_take  = b_take & who;
    always @(posedge d_clk) if (!b_sel | b_take) who <= who ? !g_sel : j_sel;
endmodule
