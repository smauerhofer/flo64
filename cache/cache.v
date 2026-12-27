// cache.v: the two caches of the flo64 computer connected: icache.v asks dcache.v for the lines it lacks.
// The ports are described there; cache.md.
module cache (
    input  wire         clk,
    input  wire         reset,
    // ---- fetch
    input  wire [29:5]  next_line,
    input  wire         l_sel,
    input  wire [29:5]  l_addr,
    output wire [255:0] l_rdata,
    output wire         l_ready,
    input  wire         snoop,
    input  wire [29:5]  snoop_line,
    // ---- stage 4
    input  wire         m_sel,
    input  wire         b_we,
    input  wire         b_line,
    input  wire [29:3]  b_addr,
    input  wire [7:0]   b_be,
    input  wire [255:0] b_wdata,
    output wire [255:0] m_rdata,
    output wire         m_ready,
    input  wire [13:5]  q_index,
    input  wire [29:3]  x_addr,
    output wire         q_hit,
    output wire [63:0]  q_cell,
    // ---- the write-through region, a device is asked
    input  wire [29:12] wt_base,
    input  wire [29:12] wt_mask,
    input  wire         wt_on,
    input  wire         flush,
    output wire         old,
    output wire [3:0]   perf,               // for the performance counters (../cpu/perf.v): m_event
    // ---- the DDR3
    output wire         d_sel,
    output wire         d_we,
    output wire [29:5]  d_addr,
    output wire [255:0] d_wdata,
    output wire [31:0]  d_bytes,
    input  wire         d_take,
    input  wire         d_rvalid,
    input  wire [255:0] d_rdata
);
    wire         i_sel, i_ready;
    wire [29:5]  i_addr;
    wire [255:0] i_rdata;
    icache ic (
        .clk(clk), .reset(reset), .next_line(next_line), .l_sel(l_sel), .l_addr(l_addr), .l_rdata(l_rdata), .l_ready(l_ready),
        .snoop(snoop), .snoop_line(snoop_line), .i_sel(i_sel), .i_addr(i_addr), .i_rdata(i_rdata), .i_ready(i_ready));
    assign       perf[0] = i_sel;
    dcache dc (
        .clk(clk), .reset(reset), .m_sel(m_sel), .b_we(b_we), .b_line(b_line), .b_addr(b_addr), .b_be(b_be), .b_wdata(b_wdata),
        .m_rdata(m_rdata), .m_ready(m_ready), .q_index(q_index), .x_addr(x_addr), .q_hit(q_hit), .q_cell(q_cell),
        .i_sel(i_sel), .i_addr(i_addr), .i_rdata(i_rdata), .i_ready(i_ready),
        .wt_base(wt_base), .wt_mask(wt_mask), .wt_on(wt_on), .flush(flush), .old(old), .perf(perf[3:1]), .d_sel(d_sel), .d_we(d_we), .d_addr(d_addr),
        .d_wdata(d_wdata), .d_bytes(d_bytes), .d_take(d_take), .d_rvalid(d_rvalid), .d_rdata(d_rdata));
endmodule
