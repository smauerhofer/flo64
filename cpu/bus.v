// bus.v: the processor's lines of code and its data port, to the boot RAM (below 0001_0000: its 16 KB, four times)
// or to the DDR3's caches (m_*, l_*), by the address. No clock: the address holds until ready.
module bus (
    // ---- the processor (cpu.v)
    input  wire         line_sel,
    input  wire [31:5]  line_addr,
    output wire [255:0] line_data,
    output wire         line_ready,
    input  wire         b_sel,
    input  wire [31:3]  b_addr,
    output wire [255:0] b_rdata,
    output wire         b_ready,
    // ---- the boot RAM
    output wire         ra_sel,
    input  wire [255:0] ra_rdata,
    input  wire         ra_ready,
    output wire         rb_sel,
    input  wire [255:0] rb_rdata,
    input  wire         rb_ready,
    // ---- the caches
    output wire         l_sel,
    input  wire [255:0] l_rdata,
    input  wire         l_ready,
    output wire         m_sel,
    input  wire [255:0] m_rdata,
    input  wire         m_ready
);
    wire a_boot = (line_addr[31:16] == 16'h0), b_boot = (b_addr[31:16] == 16'h0);
    assign ra_sel     = line_sel & a_boot;
    assign l_sel      = line_sel & !a_boot;
    assign line_data  = a_boot ? ra_rdata : l_rdata;
    assign line_ready = a_boot ? ra_ready : l_ready;
    assign rb_sel     = b_sel & b_boot;
    assign m_sel      = b_sel & !b_boot;
    assign b_rdata    = b_boot ? rb_rdata : m_rdata;
    assign b_ready    = b_boot ? rb_ready : m_ready;
endmodule
