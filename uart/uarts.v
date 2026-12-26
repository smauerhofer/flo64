// uarts.v: UART1 .. UART8, eight copies of uart.v, pages 7001_1000 .. 7001_8000. uart.md.
//
// A tick for the way in and one for the way out: an access takes 4 ticks instead of 2, and the eight are far from the
// processor's slow ways. A UART's io_rdata and io_full are 0 but in its io_ready, so they are simply put together.
module uarts #(
    parameter CLK_HZ = 50_000_000,
    parameter BAUD   = 115_200
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        io_sel,              // one of the eight pages
    input  wire        io_we,
    input  wire [1:0]  io_size,
    input  wire [15:0] io_addr,             // bits 15..12: 1 .. 8
    input  wire [31:0] io_wdata,
    output reg  [31:0] io_rdata,
    output reg         io_ready,
    output reg         io_full,
    output reg  [8:1]  irq,
    input  wire [8:1]  rx,
    output wire [8:1]  tx
);
    reg         sel, we;
    reg  [1:0]  size;
    reg  [15:0] addr;
    reg  [31:0] wdata;
    wire [8:1]  ready, full, asks;
    wire [31:0] rdata [1:8];
    genvar n;
    generate for (n = 1; n <= 8; n = n + 1) begin : u
        uart #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) one (
            .clk(clk), .reset(reset), .io_sel(sel & (addr[15:12] == n)), .io_we(we), .io_size(size), .io_addr(addr[11:0]),
            .io_wdata(wdata), .io_rdata(rdata[n]), .io_ready(ready[n]), .io_full(full[n]), .irq(asks[n]),
            .uart_rx(rx[n]), .uart_tx(tx[n]));
    end endgenerate
    always @(posedge clk) begin
        sel      <= !reset & io_sel & !(|ready) & !io_ready;
        {we, size, addr, wdata} <= {io_we, io_size, io_addr, io_wdata};
        io_ready <= !reset & (|ready);
        io_full  <= |full;
        io_rdata <= rdata[1] | rdata[2] | rdata[3] | rdata[4] | rdata[5] | rdata[6] | rdata[7] | rdata[8];
        irq      <= reset ? 8'd0 : asks;
    end
endmodule
