// computer.v: the flo64 computer, so far: the processor, the boot RAM, the DDR3 with its caches, the
// board's and the memory's registers, the interrupt controller, the timers, the microSD card, SPI buses 0 and 1,
// the SPI flash, I2C buses 0 and 1, the interrupt inputs, the keyboard with the mouse, UART0 and UART1 to 8, and
// the video unit, the blitter, the sound, the MP3 decoder, the picture decoder, Ethernet and the performance counters. Pages with nothing behind them read as 0.
module computer #(
    parameter [31:0] VERSION = 32'h0,
    parameter        CLK_HZ  = 50_000_000,
    parameter        BAUD    = 115_200,
    parameter        KBD_BAUD = 115_200,
    parameter        PERF = 1,                      // 0: without the performance counters
    parameter        BRD_HZ = CLK_HZ, parameter SD_HZ = CLK_HZ,     // others only in boot_tb.v, for a short simulation
    parameter INIT0 = "", parameter INIT1 = "",
    parameter FONT0 = "", parameter FONT1 = "", parameter FONT2 = "", parameter FONT3 = "", parameter PALETTE = ""
) (
    input  wire       clk,
    input  wire       reset,
    input  wire [1:0] buttons,
    output wire       led,                          // 1: the green LED is on (board.md)
    input  wire       uart_rx,
    output wire       uart_tx,
    input  wire [8:1] uarts_rx,                     // UART1 .. UART8 on the expansion header
    output wire [8:1] uarts_tx,
    // ---- the microSD card in SPI mode, SPI bus 0 with its 74HC138 (../spi/spi.md)
    output wire       sd_clk, sd_mosi, sd_cs_n,
    input  wire       sd_miso,
    output wire       spi0_clk, spi0_mosi, spi0_en_n,
    input  wire       spi0_miso,
    output wire [2:0] spi0_dev,
    output wire       spi1_clk, spi1_mosi, spi1_en_n,           // SPI bus 1, the same on the expansion header
    input  wire       spi1_miso,
    output wire [2:0] spi1_dev,
    output wire       flash_clk, flash_mosi, flash_cs_n,        // the flash the FPGA loads itself from
    input  wire       flash_miso,
    // ---- I2C buses 0 and 1 (../i2c/i2c.md): 1 in _low pulls the line low; the pins as they are
    output wire       i2c0_scl_low, i2c0_sda_low, i2c1_scl_low, i2c1_sda_low,
    input  wire       i2c0_scl, i2c0_sda, i2c1_scl, i2c1_sda,
    input  wire [17:0] xint,                                    // the interrupt inputs (../extint/extint.md)
    // ---- the CH9350 module: USB keyboard and mouse (../keyboard/keyboard.md)
    input  wire       kbd_rx,
    output wire       kbd_tx,
    // ---- HDMI (../display/hdmi.v): 0 blue, 1 green, 2 red, 3 the clock
    output wire [3:0]  tmds_p, tmds_n,
    output wire        hdmi_psv,
    // ---- the speaker's amplifier (../audio/speaker.v)
    output wire        spk_bck, spk_ws, spk_din, spk_on,
    // ---- the LAN8720 module (../net/eth.v)
    input  wire        eth_ref_clk, eth_crs_dv,
    input  wire [1:0]  eth_rxd,
    output wire        eth_tx_en,
    output wire [1:0]  eth_txd,
    output wire        eth_mdc, eth_mdo, eth_mdo_on,    // MDIO: put out while eth_mdo_on
    input  wire        eth_mdi,
    // ---- the DDR3 chips (../ddr3/ddr3.v)
    output wire [14:0] ddr_addr,
    output wire [2:0]  ddr_bank,
    output wire        ddr_cs, ddr_ras, ddr_cas, ddr_we, ddr_ck, ddr_ck_n, ddr_cke, ddr_odt, ddr_reset_n,
    output wire [3:0]  ddr_dm,
    inout  wire [31:0] ddr_dq,
    inout  wire [3:0]  ddr_dqs, ddr_dqs_n
);
    // ================================================================ the processor and its memory
    wire         line_sel, line_ready, b_sel, b_we, b_line, b_ready, io_sel, io_we, io_ready, io_full;
    wire [31:5]  line_addr, next_line;
    wire [255:0] line_data, b_wdata, b_rdata, ra_rdata, rb_rdata, l_rdata, m_rdata;
    wire [31:3]  b_addr, q_addr;
    wire [13:5]  q_index;
    wire [63:0]  q_cell;
    wire [7:0]   b_be;
    wire [1:0]   io_size;
    wire [20:0]  io_addr;
    wire [63:0]  io_wdata, io_rdata;
    wire         ra_sel, rb_sel, ra_ready, rb_ready, l_sel, m_sel, l_ready, m_ready;
    wire         boot_lock, q_hit, snoop, irq, irq_live, wt_old;
    wire [5:0]   irq_num;
    wire [12:0]  st;
    wire [17:0]  e_perf;                               // for the performance counters
    wire [5:0]   m_event;
    cpu cpu (
        .clk(clk), .reset(reset), .line_sel(line_sel), .line_addr(line_addr), .line_data(line_data),
        .line_ready(line_ready), .next_line(next_line), .irq(irq), .irq_num(irq_num), .irq_live(irq_live),
        .boot_lock(boot_lock), .b_sel(b_sel), .b_we(b_we), .b_line(b_line), .b_addr(b_addr), .b_be(b_be),
        .b_wdata(b_wdata), .b_rdata(b_rdata), .b_ready(b_ready), .q_index(q_index), .q_addr(q_addr), .q_hit(q_hit), .q_cell(q_cell),
        .snoop(snoop), .io_sel(io_sel), .io_we(io_we),
        .io_size(io_size), .io_addr(io_addr), .io_wdata(io_wdata), .io_rdata(io_rdata), .io_ready(io_ready),
        .io_full(io_full), .perf(e_perf), .m_perf(m_event[5:4]), .st(st));
    bus bus (
        .line_sel(line_sel), .line_addr(line_addr), .line_data(line_data), .line_ready(line_ready),
        .b_sel(b_sel), .b_addr(b_addr), .b_rdata(b_rdata), .b_ready(b_ready),
        .ra_sel(ra_sel), .ra_rdata(ra_rdata), .ra_ready(ra_ready), .rb_sel(rb_sel), .rb_rdata(rb_rdata), .rb_ready(rb_ready),
        .l_sel(l_sel), .l_rdata(l_rdata), .l_ready(l_ready), .m_sel(m_sel), .m_rdata(m_rdata), .m_ready(m_ready));
    bootram #(.INIT0(INIT0), .INIT1(INIT1)) boot (
        .clk(clk), .reset(reset), .a_sel(ra_sel), .a_addr(line_addr[13:5]), .a_rdata(ra_rdata), .a_ready(ra_ready),
        .b_sel(rb_sel), .b_we(b_we), .b_line(b_line), .b_addr(b_addr[13:3]), .b_be(b_be), .b_wdata(b_wdata),
        .b_rdata(rb_rdata), .b_ready(rb_ready));

    // ---- the caches and the DDR3
    wire         d_sel, d_we, d_take, d_rvalid, mem_ok, mem_error, mem_irq, wt_on;
    wire [29:5]  d_addr;
    wire [255:0] d_wdata, d_rdata;
    wire [31:0]  d_bytes;
    wire [29:12] wt_base, wt_mask;
    cache cache (
        .clk(clk), .reset(reset), .next_line(next_line[29:5]), .l_sel(l_sel), .l_addr(line_addr[29:5]), .l_rdata(l_rdata), .l_ready(l_ready),
        .snoop(snoop), .snoop_line(q_addr[29:5]), .m_sel(m_sel), .b_we(b_we), .b_line(b_line), .b_addr(b_addr[29:3]), .b_be(b_be),
        .b_wdata(b_wdata), .m_rdata(m_rdata), .m_ready(m_ready), .q_index(q_index), .x_addr(q_addr[29:3]), .q_hit(q_hit),
        .q_cell(q_cell), .wt_base(wt_base), .wt_mask(wt_mask), .wt_on(wt_on), .flush(io_sel), .old(wt_old), .perf(m_event[3:0]), .d_sel(d_sel), .d_we(d_we),
        .d_addr(d_addr), .d_wdata(d_wdata), .d_bytes(d_bytes), .d_take(d_take), .d_rvalid(d_rvalid), .d_rdata(d_rdata));
    wire         v_clk, v_sel, v_take, v_valid;         // the video unit's port
    wire [29:5]  v_addr;
    wire [255:0] v_data;
    wire         mem_busy, bl_sel, bl_we, bl_take, bl_valid;    // the blitter's, and the picture decoder's: they share a port
    wire         jp_sel, jp_take, sh_sel, sh_we, sh_take;
    wire [29:5]  bl_addr, jp_addr, sh_addr;
    wire [255:0] bl_wdata, jp_wdata, sh_wdata;
    wire [31:0]  bl_bytes, jp_bytes, sh_bytes;
    share share (
        .d_clk(v_clk), .g_sel(bl_sel), .g_we(bl_we), .g_addr(bl_addr), .g_wdata(bl_wdata), .g_bytes(bl_bytes), .g_take(bl_take),
        .j_sel(jp_sel), .j_addr(jp_addr), .j_wdata(jp_wdata), .j_bytes(jp_bytes), .j_take(jp_take),
        .b_sel(sh_sel), .b_we(sh_we), .b_addr(sh_addr), .b_wdata(sh_wdata), .b_bytes(sh_bytes), .b_take(sh_take));
    ddr3 mem (
        .b_sel(sh_sel), .b_we(sh_we), .b_addr(sh_addr), .b_wdata(sh_wdata), .b_bytes(sh_bytes), .b_take(sh_take), .b_valid(bl_valid), .busy(mem_busy),
        .v_clk(v_clk), .v_sel(v_sel), .v_addr(v_addr), .v_take(v_take), .v_valid(v_valid), .v_data(v_data),
        .clk(clk), .reset(reset), .sel(d_sel), .we(d_we), .addr(d_addr), .wdata(d_wdata), .bytes(d_bytes), .take(d_take),
        .rvalid(d_rvalid), .rdata(d_rdata), .ready(mem_ok), .error(mem_error), .ddr_addr(ddr_addr), .ddr_bank(ddr_bank),
        .ddr_cs(ddr_cs), .ddr_ras(ddr_ras), .ddr_cas(ddr_cas), .ddr_we(ddr_we), .ddr_ck(ddr_ck), .ddr_ck_n(ddr_ck_n),
        .ddr_cke(ddr_cke), .ddr_odt(ddr_odt), .ddr_reset_n(ddr_reset_n), .ddr_dm(ddr_dm), .ddr_dq(ddr_dq),
        .ddr_dqs(ddr_dqs), .ddr_dqs_n(ddr_dqs_n));

    // ================================================================ the devices
    // A page of 4 KB each. A device answers with its ready in a register, its data only then.
    wire [8:0]  page   = io_addr[20:12];
    wire        is_brd = (page == 9'h000), is_mem = (page == 9'h003), is_u0 = (page == 9'h010), is_irq = (page == 9'h001);
    wire        is_tm  = (page == 9'h002), is_sd = (page == 9'h007), is_s0 = (page == 9'h008), is_fl = (page == 9'h00D);
    wire        is_kb  = (page == 9'h006), is_s1 = (page == 9'h009);
    wire        is_us  = (page[8:4] == 5'h01) & (page[3:0] != 4'd0) & (page[3:0] <= 4'd8);
    wire        is_vid = (page[8:5] == 4'b1000);                // 7010_0000 .. 7011_FFFF
    wire        vid_ready, line_irq, frame_irq;
    wire        is_bl  = (page == 9'h00F);
    wire        bl_ready, bl_full, bl_irq, now_blank;
    wire [11:0] now_line;
    wire [31:0] bl_rdata;
    wire [31:0] vid_rdata;
    wire        is_so  = (page == 9'h005), is_bank = (page[8:3] == 6'b000110);      // the sound; its banks, 7003_0000 .. 7003_7FFF
    wire        so_ready, so_full, so_irq, snd, snd_tick, snd_on, snd_new;
    wire [31:0] so_rdata, snd_sample;
    wire [15:0] snd_mono;
    wire        is_mp  = (page[8:2] == 7'b0010000);            // the MP3 decoder, 7004_0000 .. 7004_3FFF
    wire        mp_ready, mp_full, mp_irq, mp_there, mp_take;
    wire [31:0] mp_rdata, mp_sample;
    wire        is_jp  = (page[8:1] == 8'b00101000);           // the picture decoder, 7005_0000 .. 7005_1FFF
    wire        jp_ready, jp_full, jp_irq;
    wire [31:0] jp_rdata;
    wire        is_et  = (page == 9'h00E), is_erx = (page == 9'h020) & !io_addr[11], is_etx = (page == 9'h021) & !io_addr[11];     // Ethernet; its two windows
    wire        et_ready, et_full, et_irq;
    wire [63:0] et_rdata;
    wire        is_pf  = (page == 9'h004);                      // the performance counters
    wire        pf_ready;
    wire [63:0] pf_rdata;
    wire        us_ready, us_full;
    wire [8:1]  us_irq;
    wire [31:0] us_rdata;
    wire        is_xi  = (page == 9'h00C);
    wire        xi_ready;
    wire [17:0] xi_rdata, xi_lines;
    wire        is_i0  = (page == 9'h00A), is_i1 = (page == 9'h00B);
    wire        i0_ready, i0_full, i0_irq, i1_ready, i1_full, i1_irq;
    wire [31:0] i0_rdata, i1_rdata;
    wire        s1_ready, s1_full, s1_irq;
    wire [63:0] s1_rdata;
    wire        kb_ready, kb_irq;
    wire [63:0] kb_rdata;
    wire        sd_ready, sd_full, sd_irq, s0_ready, s0_full, s0_irq, fl_ready, fl_full, u0_full;
    wire [63:0] sd_rdata, s0_rdata, fl_rdata;
    wire        brd_ready, u0_ready, u0_irq, mr_ready, ic_ready, tm_ready;
    wire [3:0]  tm_irq;
    wire [31:0] brd_rdata, u0_rdata, mr_rdata;
    wire [63:0] ic_rdata, tm_rdata;
    reg         other_ready;                       // the pages with nothing behind
    board #(.VERSION(VERSION), .CLK_HZ(BRD_HZ)) brd (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_brd), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]), .io_led(io_wdata[0]), .led(led),
        .io_rdata(brd_rdata), .io_ready(brd_ready), .buttons(buttons));
    uart #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) uart0 (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_u0), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]),
        .io_wdata(io_wdata[31:0]), .io_rdata(u0_rdata), .io_ready(u0_ready), .io_full(u0_full), .irq(u0_irq),
        .uart_rx(uart_rx), .uart_tx(uart_tx));
    uarts #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) uarts (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_us), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[15:0]),
        .io_wdata(io_wdata[31:0]), .io_rdata(us_rdata), .io_ready(us_ready), .io_full(us_full), .irq(us_irq),
        .rx(uarts_rx), .tx(uarts_tx));
    video #(.FONT0(FONT0), .FONT1(FONT1), .FONT2(FONT2), .FONT3(FONT3), .PALETTE(PALETTE)) video (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_vid), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[16:0]),
        .io_wdata(io_wdata[31:0]), .io_rdata(vid_rdata), .io_ready(vid_ready), .irq_line(line_irq), .irq_frame(frame_irq), .now_line(now_line), .now_blank(now_blank),
        .v_clk(v_clk), .v_sel(v_sel), .v_addr(v_addr), .v_take(v_take), .v_valid(v_valid), .v_data(v_data),
        .snd_on(snd_on), .snd_sample(snd_sample), .snd_new(snd_new), .tmds_p(tmds_p), .tmds_n(tmds_n), .hdmi_psv(hdmi_psv));
    sound sound (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_so), .io_bank(io_sel & is_bank), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[14:0]),
        .io_wdata(io_wdata), .io_rdata(so_rdata), .io_ready(so_ready), .io_full(so_full), .irq(so_irq),
        .tick(snd_tick), .mp3_ready(mp_there), .mp3(mp_sample), .mp3_take(mp_take), .pa_en(spk_on), .hdmi_on(snd_on), .sample(snd_sample), .sample_new(snd_new), .mono(snd_mono));
    mp3 mp3 (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_mp), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[13:0]),
        .io_wdata(io_wdata), .io_rdata(mp_rdata), .io_ready(mp_ready), .io_full(mp_full), .irq(mp_irq),
        .snd_ready(mp_there), .snd(mp_sample), .snd_take(mp_take));
    jpeg jpeg (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_jp), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[12:0]),
        .io_wdata(io_wdata), .io_rdata(jp_rdata), .io_ready(jp_ready), .io_full(jp_full), .irq(jp_irq),
        .d_clk(v_clk), .b_sel(jp_sel), .b_addr(jp_addr), .b_wdata(jp_wdata), .b_bytes(jp_bytes), .b_take(jp_take));
    sound_clock snd_clock (.clk(clk), .reset(1'b0), .snd(snd));
    speaker speaker (.snd(snd), .mono(snd_mono), .tick(snd_tick), .bck(spk_bck), .ws(spk_ws), .din(spk_din));
    eth eth (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_et), .io_rx(io_sel & is_erx), .io_tx(io_sel & is_etx), .io_we(io_we), .io_size(io_size),
        .io_addr(io_addr[11:0]), .io_wdata(io_wdata), .io_rdata(et_rdata), .io_ready(et_ready), .io_full(et_full), .irq(et_irq),
        .eth_ref_clk(eth_ref_clk), .eth_crs_dv(eth_crs_dv), .eth_rxd(eth_rxd), .eth_tx_en(eth_tx_en), .eth_txd(eth_txd),
        .eth_mdc(eth_mdc), .eth_mdo(eth_mdo), .eth_mdo_on(eth_mdo_on), .eth_mdi(eth_mdi));
    perf #(.ON(PERF)) counters (
        .clk(clk), .reset(reset), .e_perf(e_perf), .m_event(m_event), .io_sel(io_sel & is_pf), .io_we(io_we), .io_size(io_size),
        .io_addr(io_addr[11:0]), .io_wdata(io_wdata[2:0]), .io_rdata(pf_rdata), .io_ready(pf_ready));
    blitter blit (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_bl), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]),
        .io_wdata(io_wdata[31:0]), .io_rdata(bl_rdata), .io_ready(bl_ready), .io_full(bl_full), .irq(bl_irq),
        .wt_base(wt_base), .wt_mask(wt_mask), .wt_on(wt_on), .old(wt_old), .mem_busy(mem_busy), .line(now_line), .blank(now_blank),
        .d_clk(v_clk), .b_sel(bl_sel), .b_we(bl_we), .b_addr(bl_addr), .b_wdata(bl_wdata), .b_bytes(bl_bytes), .b_take(bl_take),
        .b_valid(bl_valid), .b_data(v_data));
    memregs mr (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_mem), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]),
        .io_wdata(io_wdata[31:0]), .io_rdata(mr_rdata), .io_ready(mr_ready), .ready(mem_ok), .error(mem_error),
        .irq(mem_irq), .boot_lock(boot_lock), .wt_base(wt_base), .wt_mask(wt_mask), .wt_on(wt_on));
    timer tm (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_tm), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]),
        .io_wdata(io_wdata[31:0]), .io_rdata(tm_rdata), .io_ready(tm_ready), .irq(tm_irq));
    spi #(.CLK_HZ(SD_HZ), .DEVS(1)) sd (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_sd), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]),
        .io_wdata(io_wdata), .io_rdata(sd_rdata), .io_ready(sd_ready), .io_full(sd_full), .irq(sd_irq),
        .sclk(sd_clk), .mosi(sd_mosi), .miso(sd_miso), .cs_n(sd_cs_n), .dev());
    spi #(.CLK_HZ(CLK_HZ)) spi0 (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_s0), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]),
        .io_wdata(io_wdata), .io_rdata(s0_rdata), .io_ready(s0_ready), .io_full(s0_full), .irq(s0_irq),
        .sclk(spi0_clk), .mosi(spi0_mosi), .miso(spi0_miso), .cs_n(spi0_en_n), .dev(spi0_dev));
    spi #(.CLK_HZ(CLK_HZ)) spi1 (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_s1), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]),
        .io_wdata(io_wdata), .io_rdata(s1_rdata), .io_ready(s1_ready), .io_full(s1_full), .irq(s1_irq),
        .sclk(spi1_clk), .mosi(spi1_mosi), .miso(spi1_miso), .cs_n(spi1_en_n), .dev(spi1_dev));
    spi #(.CLK_HZ(CLK_HZ), .DEVS(1)) flash (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_fl), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]),
        .io_wdata(io_wdata), .io_rdata(fl_rdata), .io_ready(fl_ready), .io_full(fl_full), .irq(),
        .sclk(flash_clk), .mosi(flash_mosi), .miso(flash_miso), .cs_n(flash_cs_n), .dev());
    keyboard #(.CLK_HZ(CLK_HZ), .BAUD(KBD_BAUD)) kbd (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_kb), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]),
        .io_wdata(io_wdata[31:0]), .io_rdata(kb_rdata), .io_ready(kb_ready), .irq(kb_irq), .kbd_rx(kbd_rx), .kbd_tx(kbd_tx));
    i2c #(.CLK_HZ(CLK_HZ)) i2c0 (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_i0), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]),
        .io_wdata(io_wdata[31:0]), .io_rdata(i0_rdata), .io_ready(i0_ready), .io_full(i0_full), .irq(i0_irq),
        .scl_low(i2c0_scl_low), .sda_low(i2c0_sda_low), .scl_in(i2c0_scl), .sda_in(i2c0_sda));
    i2c #(.CLK_HZ(CLK_HZ)) i2c1 (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_i1), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]),
        .io_wdata(io_wdata[31:0]), .io_rdata(i1_rdata), .io_ready(i1_ready), .io_full(i1_full), .irq(i1_irq),
        .scl_low(i2c1_scl_low), .sda_low(i2c1_sda_low), .scl_in(i2c1_scl), .sda_in(i2c1_sda));
    extint #(.CLK_HZ(CLK_HZ)) xi (
        .clk(clk), .reset(reset), .io_sel(io_sel & is_xi), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]),
        .io_wdata(io_wdata[17:0]), .io_rdata(xi_rdata), .io_ready(xi_ready), .pins(xint), .lines(xi_lines));
    assign io_full = jp_full | mp_full | et_full | so_full | us_full | i0_full | i1_full | u0_full | sd_full | s0_full | s1_full | fl_full | bl_full;
    // the interrupts' numbers: ../docs/plan.md, step 5
    wire [63:0] lines = {14'd0, xi_lines, 4'd0, jp_irq, mp_irq, 1'b0, tm_irq[3:2], us_irq, u0_irq, i1_irq, i0_irq, s1_irq, s0_irq, sd_irq, kb_irq, bl_irq, et_irq, so_irq, frame_irq, tm_irq[1:0], line_irq, mem_irq};
    irqc ic (
        .clk(clk), .reset(reset), .lines(lines), .level(st[12:6]), .irq(irq), .irq_num(irq_num), .irq_live(irq_live),
        .io_busy(io_sel), .io_sel(io_sel & is_irq), .io_we(io_we), .io_size(io_size), .io_addr(io_addr[11:0]), .io_wdata(io_wdata),
        .io_rdata(ic_rdata), .io_ready(ic_ready));
    always @(posedge clk) other_ready <= !reset & io_sel & !is_brd & !is_u0 & !is_mem & !is_irq & !is_tm & !is_sd & !is_s0 & !is_s1 & !is_fl & !is_kb & !is_i0 & !is_i1 & !is_xi & !is_us & !is_vid & !is_bl & !is_so & !is_bank & !is_et & !is_erx & !is_etx & !is_pf & !is_mp & !is_jp & !other_ready;
    assign io_ready = jp_ready | mp_ready | pf_ready | et_ready | so_ready | brd_ready | u0_ready | mr_ready | ic_ready | tm_ready | sd_ready | s0_ready | s1_ready | fl_ready | kb_ready | i0_ready | i1_ready | xi_ready | us_ready | vid_ready | bl_ready | other_ready;
    // whose data it is: from flip-flops. (io_addr stands still from before io_sel until the end, and an answer comes a tick after io_sel at the earliest.)
    reg  [20:0] from;
    always @(posedge clk) from <= {is_jp, is_mp, is_pf, is_et | is_erx, is_so | is_bank, is_bl, is_vid, is_us, is_xi, is_i1, is_i0, is_mem, is_u0, is_brd, is_kb, is_fl, is_s1, is_s0, is_sd, is_tm, is_irq};
    assign io_rdata =
          ({64{from[0]}} & ic_rdata)
        | ({64{from[1]}} & tm_rdata)
        | ({64{from[2]}} & sd_rdata)
        | ({64{from[3]}} & s0_rdata)
        | ({64{from[4]}} & s1_rdata)
        | ({64{from[5]}} & fl_rdata)
        | ({64{from[6]}} & kb_rdata)
        | ({64{from[17]}} & et_rdata)
        | ({64{from[18]}} & pf_rdata)
        | {32'd0, ({32{from[7]}} & brd_rdata)
              | ({32{from[8]}} & u0_rdata)
              | ({32{from[9]}} & mr_rdata)
              | ({32{from[10]}} & i0_rdata)
              | ({32{from[11]}} & i1_rdata)
              | ({32{from[12]}} & {14'd0, xi_rdata})
              | ({32{from[13]}} & us_rdata)
              | ({32{from[14]}} & vid_rdata)
              | ({32{from[15]}} & bl_rdata)
              | ({32{from[16]}} & so_rdata)
              | ({32{from[19]}} & mp_rdata)
              | ({32{from[20]}} & jp_rdata)};
endmodule
