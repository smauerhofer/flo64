// computer.v: the flo64 computer, without the board: the processor, its memory, the
// I/O devices and the picture.
//
// flo64: flo32's computer.v with the 64-bit processor (../cpu/cpu.v), the memory
// system with 32-byte lines (../cpu/stage4/memsys.v), and io64.v between the
// memory system's 64-bit I/O port and the I/O decoder, which with every device stays
// flo32's, 32 bits wide. 4 fonts (FONT_BITS = 2) and 2 Ethernet receive slots
// (ETH_SLOTS = 1): the chip's 46 block RAMs are all in use.
//
//   ../cpu/cpu.v                 the processor (the five stages)
//   ../cpu/stage4/memsys.v       the memory system: the bus, the block RAM with the
//                                boot loader, the cache, the SDRAM controller
//   io64.v                       the 64-bit I/O port to the 32-bit devices
//   iodec.v                      the I/O decoder (the address map of the devices),
//                                with the interrupt controller (irqc.v)
//   ../uart/uart.v               the serial port (to the PC, over the USB-C cable),
//                                and a second one (uart1: pins 20 and 26)
//   ../sdcard/sdcard.v           the microSD card, and (a second one) the SPI flash
//   ../audio/audio.v             the sound: I2S to the board's MAX98357A, and HDMI
//   ../keyboard/keyboard.v       the keyboard and the mouse: a CH9350L module on a
//                                serial line both ways (reports in, the LEDs out)
//   ../timer/timer.v             two timers: regular interrupts, fast and slow
//   ../rtc/i2c.v                 the I2C bus of the real-time clock (a DS3231 module,
//                                with an AT24C32 EEPROM), and the DS3231's 1 Hz
//   ../extint/extint.v           four interrupt inputs, on the pins of LED0 .. LED3
//   ../net/eth.v                 Ethernet: a MAC of our own for a LAN8720 module (RMII)
//   ../display/video.v          the picture: text and graphics from the SDRAM
//   raster.v, tmds.v             the raster and the HDMI encoders (the book's)
//   hdmi.v                       HDMI around the encoders: the sound in the blanking
//                                (with the sound's CTRL.HDMI; else DVI, as the book)
//
// Three clocks:
//   clk        the processor's, 42 MHz (126 / 3). The memory system, the I/O devices
//              and the video unit's processor side tick with it.
//   pixel_clk  25.2 MHz: the raster, the video unit's display side, the encoders.
//              The video unit hands over between the two (see video.v).
//   eth_ref_clk 50 MHz from the Ethernet module: the RMII side of eth.v, which hands
//              over to clk (see eth.v).
//
// The HDMI codes come out on pixel_clk; top.v serializes them onto the pins. The
// SDRAM pins go straight out: their names are those the chip's SDRAM is wired to.
//
// The memory files: BOOT, the block RAM's contents (boot.hex, one 32-byte line per
// row, 64 hex digits; tools/mkboot.py makes it until flo64's toolchain exists),
// FONT_FILE (4 fonts, 2,048 words) and PALETTE_FILE for the video unit.

module computer #(
    parameter        CLK_MHZ      = 42,
    parameter        BOOT         = "boot.hex",
    parameter        FONT_FILE    = "startfonts4.hex", // 0 Latin-1, 1 PETSCII, 2 PETSCII text, 3 the book's
                                                      // (the first 4 fonts of startfonts.hex)
    parameter        FONT_BITS    = 2,                // 2^2 = 4 fonts of 2 KB in the font RAM
    parameter        PALETTE_FILE = "palette.hex",
    parameter [15:0] UART_DIV     = 16'd365,       // 115,200 baud at 42 MHz
    parameter [15:0] UART1_DIV    = 16'd365,       // the second serial port: the same
    parameter [7:0]  AUDIO_DIV    = 8'd7,          // 46,875 Hz at 42 MHz
    parameter [15:0] KBD_DIV      = 16'd365,       // the keyboard's module: 115,200 baud
    // when the SDRAM's read data is taken, see ../cache/sdram.v: RD_LAT = 3 (CAS + 1)
    // and RD_NEG = 0 for the simulation's model; on the board (top.v) RD_NEG = 1,
    // 2 1/2 ticks (at 3 every word came one late, at 2 the bits flickered)
    parameter        RD_LAT       = 3,
    parameter        RD_NEG       = 0,
    parameter        ETH_SLOTS    = 1              // Ethernet: 2 ** 1 receive slots of 2 KB
) (
    input  wire        clk,
    input  wire        pixel_clk,
    input  wire        reset,           // synchronous to clk, active high

    // ---- the board
    input  wire [1:0]  buttons,         // 1 = pressed, already on clk
    output wire        s1_reset,        // 1: S1 is the reset (iodec.v, CTRL.S1INT = 0)
    input  wire        uart_rx,
    output wire        uart_tx,
    input  wire        uart1_rx,        // the second serial port, already on clk
    output wire        uart1_tx,
    output wire        sd_clk,
    output wire        sd_mosi,
    input  wire        sd_miso,
    output wire        sd_cs_n,
    output wire        flash_clk,       // the SPI flash (the one with the bitstream)
    output wire        flash_mosi,
    input  wire        flash_miso,
    output wire        flash_cs_n,
    output wire        hp_bck,          // the sound: I2S to the MAX98357A
    output wire        hp_ws,
    output wire        hp_din,
    output wire        pa_en,           // its amplifier on
    input  wire        kbd_rx,          // the keyboard's module: its TXD, already on clk
    output wire        kbd_tx,          // to its RXD
    output wire        rtc_scl_low,     // the real-time clock's I2C: 1 = pull SCL low
    output wire        rtc_sda_low,     //   1 = pull SDA low
    input  wire        rtc_sda,         //   SDA as it is on the pin
    input  wire        rtc_sqw,         //   the DS3231's 1 Hz square wave (SQW)
    input  wire [3:0]  ext_in,          // the four interrupt inputs (LED0 .. LED3's pins)
    input  wire        eth_ref_clk,     // Ethernet: the LAN8720 module (RMII)
    input  wire        eth_crs_dv,
    input  wire [1:0]  eth_rxd,
    output wire        eth_tx_en,
    output wire [1:0]  eth_txd,
    output wire        eth_mdc,
    inout  wire        eth_mdio,

    // ---- the picture: the three HDMI codes, on pixel_clk
    output wire [9:0]  tmds_blue,
    output wire [9:0]  tmds_green,
    output wire [9:0]  tmds_red,

    // ---- the SDRAM
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_wen_n,
    output wire [3:0]  O_sdram_dqm,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    inout  wire [31:0] IO_sdram_dq,

    // ---- to look at (a test bench)
    output wire [63:0] pc
);
    // ================================================================ the processor
    wire         line_sel, line_ready;
    wire [31:5]  line_addr;
    wire [255:0] line_data;
    wire         data_sel, data_we, data_ready;
    wire [7:0]   data_be;
    wire [31:0]  data_addr;
    wire [63:0]  data_wdata, data_rdata;

    wire         irq, irq_ack;      // the interrupt controller (in iodec.v) and back
    wire [7:0]   irq_num, irq_ack_num;

    cpu #(.RESET_PC(64'hFFFF_FFFF_F000_0000), .VEC_RESET(64'hFFFF_FFFF_F000_0000)) processor (
        .clk(clk), .reset(reset), .irq(irq), .irq_num(irq_num),
        .irq_ack(irq_ack), .irq_ack_num(irq_ack_num),
        .line_sel(line_sel), .line_addr(line_addr), .line_data(line_data),
        .line_ready(line_ready),
        .data_sel(data_sel), .data_we(data_we), .data_be(data_be), .data_addr(data_addr),
        .data_wdata(data_wdata), .data_rdata(data_rdata), .data_ready(data_ready),
        .pc(pc), .t(), .s(), .r(), .l(), .psp(), .rsp(), .fp(), .flags(), .ie(), .ii()
    );

    // ================================================================ the memory system
    // its I/O port: 64 bits (m_io_*), to io64.v
    wire        m_io_sel, m_io_we, m_io_ready;
    wire [7:0]  m_io_be;
    wire [15:0] m_io_addr;
    wire [63:0] m_io_wdata, m_io_rdata;

    wire         vmem_req, vmem_valid, vmem_ack;
    wire [22:5]  vmem_addr;
    wire [5:0]   vmem_count;
    wire [31:0]  vmem_word;

    memsys #(.CLK_MHZ(CLK_MHZ), .EXT_CLK(0), .RD_LAT(RD_LAT), .RD_NEG(RD_NEG),
             .BRAM_INIT(BOOT)) memory (
        .clk(clk), .clk_sdram(1'b0), .reset(reset),
        .d_sel(data_sel), .d_we(data_we), .d_be(data_be), .d_addr(data_addr),
        .d_wdata(data_wdata), .d_rdata(data_rdata), .d_ready(data_ready),
        .line_sel(line_sel), .line_addr(line_addr), .line_data(line_data),
        .line_ready(line_ready),
        .io_sel(m_io_sel), .io_we(m_io_we), .io_be(m_io_be), .io_addr(m_io_addr),
        .io_wdata(m_io_wdata), .io_rdata(m_io_rdata), .io_ready(m_io_ready),
        .vid_req(vmem_req), .vid_addr(vmem_addr), .vid_count(vmem_count),
        .vid_word(vmem_word), .vid_valid(vmem_valid), .vid_ack(vmem_ack),
        .O_sdram_clk(O_sdram_clk), .O_sdram_cke(O_sdram_cke), .O_sdram_cs_n(O_sdram_cs_n),
        .O_sdram_ras_n(O_sdram_ras_n), .O_sdram_cas_n(O_sdram_cas_n),
        .O_sdram_wen_n(O_sdram_wen_n), .O_sdram_dqm(O_sdram_dqm),
        .O_sdram_addr(O_sdram_addr), .O_sdram_ba(O_sdram_ba), .IO_sdram_dq(IO_sdram_dq)
    );

    // ================================================================ 64 bits to 32
    // The I/O port as flo32's (io_*): a cell access becomes two word accesses.
    wire        io_sel, io_we, io_ready;
    wire [3:0]  io_be;
    wire [15:0] io_addr;
    wire [31:0] io_wdata, io_rdata;

    io64 bridge (
        .clk(clk), .reset(reset),
        .io_sel(m_io_sel), .io_we(m_io_we), .io_be(m_io_be), .io_addr(m_io_addr),
        .io_wdata(m_io_wdata), .io_rdata(m_io_rdata), .io_ready(m_io_ready),
        .w_sel(io_sel), .w_we(io_we), .w_be(io_be), .w_addr(io_addr),
        .w_wdata(io_wdata), .w_rdata(io_rdata), .w_ready(io_ready)
    );

    // ================================================================ the I/O devices
    wire        uart_sel, uart_ready, sd_sel, sd_ready, vid_sel, vid_ready;
    wire        flash_sel, flash_ready;
    wire        audio_sel, audio_ready;
    wire        kbd_sel, kbd_ready;
    wire        kbd_irq;            // the keyboard: a report waits, or the mouse moved
    wire        timer_sel, timer_ready;
    wire        timer0_irq, timer1_irq; // the timers: the fast one, the slow one
    wire [13:0] audio_addr;
    wire        uart_irq;           // the serial port: a byte came, or room to send
    wire        uart1_sel, uart1_ready, uart1_irq;  // the second serial port
    wire [31:0] uart1_rdata;
    wire        audio_irq;          // the sound: the queue half empty, or a bank played
    wire        hdmi_on, hdmi_tick, hdmi_new;   // the sound to the HDMI (hdmi.v)
    wire [31:0] hdmi_sample;            // right 31..16, left 15..0
    wire        line_irq, frame_irq;    // the display: a line, the vertical blank
    wire [31:0] uart_rdata, sd_rdata, flash_rdata, vid_rdata, audio_rdata, kbd_rdata;
    wire [31:0] timer_rdata;
    wire        i2c_sel, i2c_ready;
    wire [31:0] i2c_rdata;
    wire [17:0] vid_addr;
    wire        eth_sel, eth_ready, eth_irq;
    wire        rtc_irq;            // the real-time clock: SQW fell (the DS3231's second)
    wire        ext_sel, ext_ready;
    wire [31:0] ext_rdata;
    wire [3:0]  ext_irq;            // the four interrupt inputs
    wire [12:0] eth_addr;
    wire [31:0] eth_rdata;

    iodec io (
        .clk(clk), .reset(reset),
        .io_sel(io_sel), .io_we(io_we), .io_be(io_be), .io_addr(io_addr),
        .io_wdata(io_wdata), .io_rdata(io_rdata), .io_ready(io_ready),
        .uart_sel(uart_sel), .uart_rdata(uart_rdata), .uart_ready(uart_ready),
        .uart1_sel(uart1_sel), .uart1_rdata(uart1_rdata), .uart1_ready(uart1_ready),
        .sd_sel(sd_sel), .sd_rdata(sd_rdata), .sd_ready(sd_ready),
        .flash_sel(flash_sel), .flash_rdata(flash_rdata), .flash_ready(flash_ready),
        .kbd_sel(kbd_sel), .kbd_rdata(kbd_rdata), .kbd_ready(kbd_ready),
        .timer_sel(timer_sel), .timer_rdata(timer_rdata), .timer_ready(timer_ready),
        .i2c_sel(i2c_sel), .i2c_rdata(i2c_rdata), .i2c_ready(i2c_ready),
        .ext_sel(ext_sel), .ext_rdata(ext_rdata), .ext_ready(ext_ready),
        .audio_sel(audio_sel), .audio_addr(audio_addr), .audio_rdata(audio_rdata), .audio_ready(audio_ready),
        .vid_sel(vid_sel), .vid_addr(vid_addr), .vid_rdata(vid_rdata), .vid_ready(vid_ready),
        .eth_sel(eth_sel), .eth_addr(eth_addr), .eth_rdata(eth_rdata), .eth_ready(eth_ready),
        .buttons(buttons), .s1_reset(s1_reset),
        // line 14, the buttons, is made in iodec.v; line 5 is free
        .irq_lines({rtc_irq, 1'b0, ext_irq[3], timer1_irq, ext_irq[2], kbd_irq, ext_irq[1],
                    uart1_irq, ext_irq[0], uart_irq, 1'b0, eth_irq, timer0_irq, audio_irq,
                    frame_irq, line_irq}),
        .irq(irq), .irq_num(irq_num), .irq_ack(irq_ack), .irq_ack_num(irq_ack_num)
    );

    uart #(.DIV_INIT(UART_DIV)) serial (
        .clk(clk), .reset(reset),
        .io_sel(uart_sel), .io_we(io_we), .io_be(io_be), .io_addr(io_addr[3:2]),
        .io_wdata(io_wdata), .io_rdata(uart_rdata), .io_ready(uart_ready),
        .irq(uart_irq),                                    // line 6: vector 22
        .uart_rx(uart_rx), .uart_tx(uart_tx)
    );

    // the second serial port: the same device, at 0xFFFF_0100 (next to the first)
    uart #(.DIV_INIT(UART1_DIV)) uart1 (
        .clk(clk), .reset(reset),
        .io_sel(uart1_sel), .io_we(io_we), .io_be(io_be), .io_addr(io_addr[3:2]),
        .io_wdata(io_wdata), .io_rdata(uart1_rdata), .io_ready(uart1_ready),
        .irq(uart1_irq),                                   // line 8: vector 24
        .uart_rx(uart1_rx), .uart_tx(uart1_tx)
    );

    sdcard card (
        .clk(clk), .reset(reset),
        .io_sel(sd_sel), .io_we(io_we), .io_be(io_be), .io_addr(io_addr[3:2]),
        .io_wdata(io_wdata), .io_rdata(sd_rdata), .io_ready(sd_ready),
        .sd_clk(sd_clk), .sd_mosi(sd_mosi), .sd_miso(sd_miso), .sd_cs_n(sd_cs_n)
    );

    // The SPI flash: the same SPI master as the card, at 21 MHz from the start (DIV 0;
    // its READ, 0x03, goes up to 50 MHz).
    sdcard #(.DIV_INIT(8'd0)) flash (
        .clk(clk), .reset(reset),
        .io_sel(flash_sel), .io_we(io_we), .io_be(io_be), .io_addr(io_addr[3:2]),
        .io_wdata(io_wdata), .io_rdata(flash_rdata), .io_ready(flash_ready),
        .sd_clk(flash_clk), .sd_mosi(flash_mosi), .sd_miso(flash_miso), .sd_cs_n(flash_cs_n)
    );

    audio #(.DIV_INIT(AUDIO_DIV)) sound (
        .clk(clk), .reset(reset),
        .io_sel(audio_sel), .io_we(io_we), .io_be(io_be), .io_addr(audio_addr[13:2]),
        .io_wdata(io_wdata), .io_rdata(audio_rdata), .io_ready(audio_ready),
        .irq(audio_irq),                                   // line 2: vector 18
        .hp_bck(hp_bck), .hp_ws(hp_ws), .hp_din(hp_din), .pa_en(pa_en),
        .hdmi_on(hdmi_on), .hdmi_tick(hdmi_tick),           // hdmi.v's, on pixel_clk
        .hdmi_sample(hdmi_sample), .hdmi_new(hdmi_new)
    );

    keyboard #(.DIV(KBD_DIV)) keys (
        .clk(clk), .reset(reset),
        .io_sel(kbd_sel), .io_we(io_we), .io_be(io_be), .io_addr(io_addr[4:2]),
        .io_wdata(io_wdata), .io_rdata(kbd_rdata), .io_ready(kbd_ready),
        .irq(kbd_irq),                                     // line 10: vector 26
        .kbd_rx(kbd_rx), .kbd_tx(kbd_tx)
    );

    timer #(.CLK_HZ(CLK_MHZ * 1_000_000)) timers (
        .clk(clk), .reset(reset),
        .io_sel(timer_sel), .io_we(io_we), .io_be(io_be), .io_addr(io_addr[5:2]),
        .io_wdata(io_wdata), .io_rdata(timer_rdata), .io_ready(timer_ready),
        .irq0(timer0_irq),                                 // line 3: vector 19
        .irq1(timer1_irq)                                  // line 12: vector 28
    );

    // line 15: SQW fell (SECF), with CTRL.SECIE
    i2c #(.CLK_HZ(CLK_MHZ * 1_000_000)) rtc (
        .clk(clk), .reset(reset),
        .io_sel(i2c_sel), .io_we(io_we), .io_be(io_be), .io_addr(io_addr[4:2]),
        .io_wdata(io_wdata), .io_rdata(i2c_rdata), .io_ready(i2c_ready),
        .irq(rtc_irq),                                     // line 15: vector 31
        .scl_low(rtc_scl_low), .sda_low(rtc_sda_low), .sda_in(rtc_sda), .sqw_in(rtc_sqw)
    );

    // lines 7, 9, 11, 13: the interrupt inputs 0 .. 3
    extint inputs (
        .clk(clk), .reset(reset),
        .io_sel(ext_sel), .io_we(io_we), .io_be(io_be), .io_addr(io_addr[4:2]),
        .io_wdata(io_wdata), .io_rdata(ext_rdata), .io_ready(ext_ready),
        .pins(ext_in), .irq(ext_irq)                   // vectors 23, 25, 27, 29
    );

    eth #(.SLOT_BITS(ETH_SLOTS)) net (
        .clk(clk), .reset(reset),
        .io_sel(eth_sel), .io_we(io_we), .io_be(io_be), .io_addr(eth_addr[12:2]),
        .io_wdata(io_wdata), .io_rdata(eth_rdata), .io_ready(eth_ready),
        .irq(eth_irq),                                     // line 4: vector 20
        .eth_ref_clk(eth_ref_clk), .eth_crs_dv(eth_crs_dv), .eth_rxd(eth_rxd),
        .eth_tx_en(eth_tx_en), .eth_txd(eth_txd), .eth_mdc(eth_mdc), .eth_mdio(eth_mdio)
    );

    // ================================================================ the picture
    wire [9:0] x, y;
    wire       hsync, vsync, visible;

    raster scan (
        .clk(pixel_clk), .x(x), .y(y), .hsync(hsync), .vsync(vsync), .visible(visible)
    );

    wire [7:0] red, green, blue;
    wire       visible_d, hsync_d, vsync_d;

    video #(.FONT_BITS(FONT_BITS), .FONT_FILE(FONT_FILE), .PALETTE_FILE(PALETTE_FILE), .MODE_FILE("")) picture (
        .clk(pixel_clk), .x(x), .y(y), .visible(visible), .hsync(hsync), .vsync(vsync),
        .red(red), .green(green), .blue(blue),
        .visible_delayed(visible_d), .hsync_delayed(hsync_d), .vsync_delayed(vsync_d),
        .cpu_clk(clk), .cpu_sel(vid_sel), .cpu_we(io_we), .cpu_be(io_be),
        .cpu_addr(vid_addr), .cpu_wdata(io_wdata), .cpu_rdata(vid_rdata),
        .cpu_ready(vid_ready),
        .irq_line(line_irq), .irq_frame(frame_irq),            // lines 0, 1: vectors 16, 17
        .mem_req(vmem_req), .mem_addr(vmem_addr), .mem_count(vmem_count),
        .mem_word(vmem_word), .mem_valid(vmem_valid), .mem_ack(vmem_ack)
    );

    // While reset is held (S1), the picture is black. The video unit has no reset: it
    // would go on showing the last screen, its blinking cursor (BLINK) and its sprites,
    // as if the processor were still running. reset comes over from clk through two
    // flip-flops; HSYNC and VSYNC go on, so the monitor keeps its lock.
    reg  [1:0] pix_reset = 2'b11;
    always @(posedge pixel_clk) pix_reset <= {pix_reset[0], reset};
    wire       dark = pix_reset[1];
    wire [7:0] red_o   = dark ? 8'h00 : red;
    wire [7:0] green_o = dark ? 8'h00 : green;
    wire [7:0] blue_o  = dark ? 8'h00 : blue;

    // The three encoders, as HDMI with the sound (the sound's CTRL.HDMI) or as DVI.
    hdmi #(.DELAY(9)) out (                         // 9: the video unit's delay
        .clk(pixel_clk), .x(x), .y(y),
        .red(red_o), .green(green_o), .blue(blue_o),
        .visible(visible_d), .hsync(hsync_d), .vsync(vsync_d),
        .hdmi_on(hdmi_on), .tick(hdmi_tick),
        .sample(hdmi_sample), .sample_new(hdmi_new),
        .code_blue(tmds_blue), .code_green(tmds_green), .code_red(tmds_red)
    );
endmodule
