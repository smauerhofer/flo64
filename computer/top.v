// top.v: the flo64 computer on the Tang Nano 20K.
//
// flo64: flo32's top.v; only the computer inside (computer.v) is new. The pins,
// the clocks and the reset are flo32's.
//
//   pll.v          the clocks: 126 MHz (HDMI), 25.2 MHz (pixels), 42 MHz (processor)
//   computer.v     the computer itself
//   serializer.v   the HDMI serializers (the book's), and the chip's LVDS pairs
//
// The board:
//   S1 (btn1)      held: reset. The computer starts again from the block RAM.
//                  Unless the program has made it a button (CTRL.S1INT, 0xFFFF_FFFF_FFFF_020C,
//                  see iodec.v): then it can interrupt and resets nothing.
//   S2 (btn2)      a button the program can read (BUTTONS, bit 1), and that can
//                  interrupt (CTRL.S2IE)
//   LEDs           none left: LED0 .. LED3's pins (15 .. 18) are the four interrupt
//                  inputs (../extint/extint.v; an LED lights while its input is low),
//                  LED4's pin (19) is the RTC's SQW (LED4 lights while SQW is low),
//                  LED5's pin (20) is the second serial port's RX. There is no
//                  LEDS register any more
//   USB-C          the serial port to the PC (the BL616), 115,200 baud 8N1
//   serial port 1  a second one, 3.3 V TTL on the header: RX on pin 20 (LED5's), TX on
//                  pin 26; 115,200 baud 8N1 after reset (../uart/uart.v, uart1)
//   HDMI           640 x 480 at 60 Hz: DVI, or HDMI with the sound (hdmi.v, CTRL.HDMI)
//   microSD        in SPI mode
//   SPI flash      the 8 MB flash that holds the bitstream; read by the boot loader
//                  (pins 59 .. 62; gowin_pack --mspi_as_gpio makes them ours)
//   speaker        the MAX98357A (I2S), a 4 or 8 ohm speaker on the 2-pin header
//   keyboard       a CH9350L module (KAmod USB HID Extender, DEVICE side, state 2)
//                  with a USB keyboard and mouse: its TXD on pin 42, its RXD on 41
//   Ethernet       a LAN8720 module (RMII, 10/100 Mbit/s) on the header: REF_CLK on
//                  pin 77, see top.cst and ../net/eth.v
//   RTC            a DS3231 module (Purecrea, with an AT24C32 EEPROM) on 3.3 V: SDA on
//                  pin 48, SCL on 49, SQW on 19 (LED4's; open drain, the module's pull-ups)
//   SDRAM          the 8 MB inside the chip
//
// Reset: while the PLLs settle and while S1 is held (when S1 is the reset: s1_reset,
// which every reset makes 1 again), and 16 ticks after; synchronous to the
// processor's clock.
module top #(
    parameter CPU_PLL = 0                   // see pll.v
) (
    input  wire        clk,                 // the board's 27 MHz
    input  wire        btn1,
    input  wire        btn2,
    input  wire [3:0]  ext_in,              // the interrupt inputs on LED0 .. LED3's pins
    input  wire        uart_rx,
    output wire        uart_tx,
    input  wire        uart1_rx,            // the second serial port: pin 20 (LED5's)
    output wire        uart1_tx,            //   pin 26
    output wire        sd_clk,
    output wire        sd_mosi,
    input  wire        sd_miso,
    output wire        sd_cs_n,
    output wire        flash_clk,
    output wire        flash_mosi,
    input  wire        flash_miso,
    output wire        flash_cs_n,
    output wire        hp_bck,
    output wire        hp_ws,
    output wire        hp_din,
    output wire        pa_en,
    input  wire        kbd_rx,              // from the keyboard's module (its TXD)
    output wire        kbd_tx,              // to it (its RXD)
    inout  wire        rtc_sda,             // the real-time clock: I2C, open drain
    inout  wire        rtc_scl,
    input  wire        rtc_sqw,             // the DS3231's 1 Hz (open drain), LED4's pin
    input  wire        eth_ref_clk,         // the Ethernet module: 50 MHz, its nINT/RETCLK
    input  wire        eth_crs_dv,
    input  wire [1:0]  eth_rxd,
    output wire        eth_tx_en,
    output wire [1:0]  eth_txd,
    output wire        eth_mdc,
    inout  wire        eth_mdio,
    output wire        tmds_clk_p,
    output wire        tmds_clk_n,
    output wire [2:0]  tmds_d_p,
    output wire [2:0]  tmds_d_n,

    // the SDRAM inside the chip (these names are the ones its pins are wired to)
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_wen_n,
    output wire [3:0]  O_sdram_dqm,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    inout  wire [31:0] IO_sdram_dq
);
    // ================================================================ the clocks
    wire pixel_clk, fast_clk, cpu_clk, locked;

    pll #(.CPU_PLL(CPU_PLL)) clocks (
        .clk(clk), .pixel_clk(pixel_clk), .fast_clk(fast_clk), .cpu_clk(cpu_clk),
        .locked(locked)
    );

    // ================================================================ reset, buttons, serial ins
    // Each through two flip-flops on cpu_clk (they change when a finger decides).
    reg [1:0] s1 = 2'b11, s2 = 2'b00, rx = 2'b11, rx1 = 2'b11, krx = 2'b11;
    reg [4:0] hold = 5'd0;
    reg       reset = 1'b1;
    wire      s1_reset;                     // from the computer: S1 is the reset

    always @(posedge cpu_clk) begin
        s1 <= {s1[0], btn1};
        s2 <= {s2[0], btn2};
        rx <= {rx[0], uart_rx};
        rx1 <= {rx1[0], uart1_rx};
        krx <= {krx[0], kbd_rx};
        if (!locked | (s1[1] & s1_reset)) begin hold <= 5'd0; reset <= 1'b1; end
        else if (!hold[4])   begin hold <= hold + 5'd1; reset <= 1'b1; end
        else                 reset <= 1'b0;
    end

    // ================================================================ the computer
    wire [9:0] blue_code, green_code, red_code;
    wire       rtc_scl_low, rtc_sda_low;

    computer #(.RD_LAT(3), .RD_NEG(1)) flo64 (   // see computer.v
        .clk(cpu_clk), .pixel_clk(pixel_clk), .reset(reset),
        .buttons({s2[1], s1[1]}), .s1_reset(s1_reset),
        .uart_rx(rx[1]), .uart_tx(uart_tx),
        .uart1_rx(rx1[1]), .uart1_tx(uart1_tx),
        .sd_clk(sd_clk), .sd_mosi(sd_mosi), .sd_miso(sd_miso), .sd_cs_n(sd_cs_n),
        .flash_clk(flash_clk), .flash_mosi(flash_mosi), .flash_miso(flash_miso),
        .flash_cs_n(flash_cs_n),
        .hp_bck(hp_bck), .hp_ws(hp_ws), .hp_din(hp_din), .pa_en(pa_en),
        .kbd_rx(krx[1]), .kbd_tx(kbd_tx),
        .rtc_scl_low(rtc_scl_low), .rtc_sda_low(rtc_sda_low),
        .rtc_sda(rtc_sda), .rtc_sqw(rtc_sqw),         // on clk in i2c.v
        .ext_in(ext_in),                              // on clk in extint.v
        .eth_ref_clk(eth_ref_clk), .eth_crs_dv(eth_crs_dv), .eth_rxd(eth_rxd),
        .eth_tx_en(eth_tx_en), .eth_txd(eth_txd), .eth_mdc(eth_mdc), .eth_mdio(eth_mdio),
        .tmds_blue(blue_code), .tmds_green(green_code), .tmds_red(red_code),
        .O_sdram_clk(O_sdram_clk), .O_sdram_cke(O_sdram_cke), .O_sdram_cs_n(O_sdram_cs_n),
        .O_sdram_ras_n(O_sdram_ras_n), .O_sdram_cas_n(O_sdram_cas_n),
        .O_sdram_wen_n(O_sdram_wen_n), .O_sdram_dqm(O_sdram_dqm),
        .O_sdram_addr(O_sdram_addr), .O_sdram_ba(O_sdram_ba), .IO_sdram_dq(IO_sdram_dq),
        .pc()
    );


    // the I2C lines: pulled low, or let go (the pull-ups make them 1)
    assign rtc_scl = rtc_scl_low ? 1'b0 : 1'bz;
    assign rtc_sda = rtc_sda_low ? 1'b0 : 1'bz;

    // ================================================================ HDMI
    wire [2:0] serial;

    serializer blue_serializer (
        .pixel_clk(pixel_clk), .fast_clk(fast_clk), .reset(~locked),
        .code(blue_code), .serial(serial[0])
    );
    serializer green_serializer (
        .pixel_clk(pixel_clk), .fast_clk(fast_clk), .reset(~locked),
        .code(green_code), .serial(serial[1])
    );
    serializer red_serializer (
        .pixel_clk(pixel_clk), .fast_clk(fast_clk), .reset(~locked),
        .code(red_code), .serial(serial[2])
    );

    TLVDS_OBUF blue_pair  (.I(serial[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
    TLVDS_OBUF green_pair (.I(serial[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
    TLVDS_OBUF red_pair   (.I(serial[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
    TLVDS_OBUF clock_pair (.I(pixel_clk), .O(tmds_clk_p),  .OB(tmds_clk_n));
endmodule
