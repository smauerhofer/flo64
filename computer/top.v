// top.v: the flo64 computer on the Tang Console 138K. The pins are in top.cst.
`include "version.vh"
module top (
    input  wire clk,                        // 50 MHz
    input  wire s1_n,                       // the reset; both low while pressed
    input  wire s2_n,
    output wire led_n,                      // the green part of the state LED, on while low
    input  wire uart_rx,                    // the serial port on the board's USB-C
    output wire uart_tx,
    input  wire [8:1] uarts_rx,             // UART1 .. UART8 on the expansion header J9
    output wire [8:1] uarts_tx,
    output wire sd_clk, sd_mosi, sd_cs_n,   // the microSD card in SPI mode
    input  wire sd_miso,
    output wire spi0_clk, spi0_mosi, spi0_en_n,     // SPI bus 0 on PMOD 1
    input  wire spi0_miso,
    output wire [2:0] spi0_dev,
    output wire spi1_clk, spi1_mosi, spi1_en_n,     // SPI bus 1 on the expansion header J9
    input  wire spi1_miso,
    output wire [2:0] spi1_dev,
    output wire flash_clk, flash_mosi, flash_cs_n,  // the SPI flash; the FPGA has loaded itself from it (build.tcl)
    input  wire flash_miso,
    inout  wire i2c0_scl, i2c0_sda,         // I2C bus 0 on PMOD 2
    inout  wire i2c1_scl, i2c1_sda,         // I2C bus 1 on the expansion header J9
    input  wire [17:0] xint,                // the interrupt inputs: 0 on PMOD 1, 1 .. 6 on PMOD 2, 7 .. 17 on J9
    input  wire kbd_rx,                     // the CH9350 module on J10
    output wire kbd_tx,
    output wire [14:0] ddr_addr,            // the DDR3 on the module (../ddr3/ddr3.cst)
    output wire [2:0]  ddr_bank,
    output wire        ddr_cs, ddr_ras, ddr_cas, ddr_we, ddr_ck, ddr_ck_n, ddr_cke, ddr_odt, ddr_reset_n,
    output wire [3:0]  ddr_dm,
    inout  wire [31:0] ddr_dq,
    inout  wire [3:0]  ddr_dqs, ddr_dqs_n
);
    // reset: for 1.3 ms after loading, and while S1 is pressed and 1.3 ms longer
    wire       led;
    wire       scl0_low, sda0_low, scl1_low, sda1_low;              // open drain
    assign i2c0_scl = scl0_low ? 1'b0 : 1'bz;
    assign i2c0_sda = sda0_low ? 1'b0 : 1'bz;
    assign i2c1_scl = scl1_low ? 1'b0 : 1'bz;
    assign i2c1_sda = sda1_low ? 1'b0 : 1'bz;
    assign led_n = !led;
    reg [1:0]  s1 = 0;
    reg [16:0] count = 0;
    reg        reset = 1;
    always @(posedge clk) begin
        s1    <= {s1[0], s1_n};
        count <= !s1[1] ? 17'd0 : count[16] ? count : count + 1'b1;
        reset <= !count[16];
    end
    computer #(.VERSION(`VERSION), .CLK_HZ(50_000_000), .BAUD(115_200),
               .INIT0(`INIT0), .INIT1(`INIT1), .INIT2(`INIT2), .INIT3(`INIT3)) computer (
        .clk(clk), .reset(reset), .buttons({!s2_n, !s1_n}), .led(led), .uart_rx(uart_rx), .uart_tx(uart_tx),
        .uarts_rx(uarts_rx), .uarts_tx(uarts_tx),
        .sd_clk(sd_clk), .sd_mosi(sd_mosi), .sd_cs_n(sd_cs_n), .sd_miso(sd_miso), .spi0_clk(spi0_clk), .spi0_mosi(spi0_mosi),
        .spi0_en_n(spi0_en_n), .spi0_miso(spi0_miso), .spi0_dev(spi0_dev),
        .spi1_clk(spi1_clk), .spi1_mosi(spi1_mosi), .spi1_en_n(spi1_en_n), .spi1_miso(spi1_miso), .spi1_dev(spi1_dev),
        .flash_clk(flash_clk), .flash_mosi(flash_mosi), .flash_cs_n(flash_cs_n), .flash_miso(flash_miso),
        .i2c0_scl_low(scl0_low), .i2c0_sda_low(sda0_low), .i2c0_scl(i2c0_scl), .i2c0_sda(i2c0_sda),
        .i2c1_scl_low(scl1_low), .i2c1_sda_low(sda1_low), .i2c1_scl(i2c1_scl), .i2c1_sda(i2c1_sda),
        .xint(xint), .kbd_rx(kbd_rx), .kbd_tx(kbd_tx),
        .ddr_addr(ddr_addr), .ddr_bank(ddr_bank), .ddr_cs(ddr_cs), .ddr_ras(ddr_ras), .ddr_cas(ddr_cas), .ddr_we(ddr_we),
        .ddr_ck(ddr_ck), .ddr_ck_n(ddr_ck_n), .ddr_cke(ddr_cke), .ddr_odt(ddr_odt), .ddr_reset_n(ddr_reset_n),
        .ddr_dm(ddr_dm), .ddr_dq(ddr_dq), .ddr_dqs(ddr_dqs), .ddr_dqs_n(ddr_dqs_n));
endmodule
