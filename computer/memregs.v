// memregs.v: the memory's registers, page 7000_3000 (address-map.md, "The memory's registers"):
//   0x00 MEM_STATUS   bit 0: the DDR3 is ready; bit 1: an error, stays 1 until a 1 is written there
//   0x04 WT_BASE      0x08 WT_SIZE    the write-through region
//   0x0C BOOT_LOCK
// Words only. What a program writes is taken in the tick of io_ready.
module memregs (
    input  wire         clk,
    input  wire         reset,
    input  wire         io_sel,
    input  wire         io_we,
    input  wire [1:0]   io_size,
    input  wire [11:0]  io_addr,
    input  wire [31:0]  io_wdata,
    output reg  [31:0]  io_rdata,
    output reg          io_ready,
    input  wire         ready,              // from the DDR3
    input  wire         error,
    output reg          irq,                // interrupt 0: the error bit
    output reg          boot_lock,
    output reg  [29:12] wt_base,
    output reg  [29:12] wt_mask,            // a 1 for each address bit that must be equal
    output reg          wt_on
);
    reg  [31:0] base, size;
    wire        w = io_sel & io_we & io_ready & (io_size == 2'd2);
    wire [31:0] m = ~(size - 32'd1);
    always @(posedge clk) begin
        io_ready <= !reset & io_sel & !io_ready;
        io_rdata <= (io_size != 2'd2)    ? 32'd0 :
                    (io_addr == 12'h000) ? {30'd0, irq, ready} :
                    (io_addr == 12'h004) ? base :
                    (io_addr == 12'h008) ? size :
                    (io_addr == 12'h00C) ? {31'd0, boot_lock} : 32'd0;
        wt_base <= base[29:12]; wt_mask <= m[29:12]; wt_on <= (size != 32'd0);
        irq <= error | (irq & !(w & (io_addr == 12'h000) & io_wdata[1]));
        if (w & (io_addr == 12'h004)) base <= io_wdata;
        if (w & (io_addr == 12'h008)) size <= io_wdata;
        if (w & (io_addr == 12'h00C) & io_wdata[0]) boot_lock <= 1'b1;
        if (reset) begin irq <= 1'b0; boot_lock <= 1'b0; base <= 32'h3C00_0000; size <= 32'h0400_0000; end
    end
endmodule
