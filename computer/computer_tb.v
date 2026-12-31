// computer_tb.v: the computer runs test.s from the boot RAM. The bench reads the serial port, waits
// for "all good", types a line and checks that it comes back; then a reset, and it must say hello again.
//   make test
`timescale 1ns/1ps
module computer_tb;
    localparam BAUD = 5_000_000;                   // 10 ticks a bit, for a short simulation
    reg  clk = 0, reset = 1, line = 1;
    wire tx;
    wire        sd_clk, sd_mosi, sd_cs_n, sd_miso, spi0_clk, spi0_mosi, spi0_en_n, spi1_clk, spi1_mosi, spi1_en_n;
    wire [2:0]  spi0_dev, spi1_dev;
    wire        flash_clk, flash_mosi, flash_cs_n, flash_miso;
    // two devices on I2C bus 0, none on bus 1
    wire        scl_low, sda_low, scl1_low, sda1_low;
    tri1        scl, sda;
    assign      scl = scl_low ? 1'b0 : 1'bz;
    assign      sda = sda_low ? 1'b0 : 1'bz;
    i2c_model #(.ADDRESS(7'h68)) clock (.scl(scl), .sda(sda));
    i2c_model #(.ADDRESS(7'h57)) eeprom (.scl(scl), .sda(sda));
    defparam dut.i2c0.DIV_INIT = 16;               // faster than any device, for a short simulation
    defparam dut.i2c1.DIV_INIT = 16;
    // the Ethernet module
    wire        eth_clk, eth_dv, eth_en, mdc, mdo, mdo_on;
    wire [1:0]  eth_rxd, eth_txd;
    tri1        mdio;
    assign      mdio = mdo_on ? mdo : 1'bz;
    phy_model #(.ADDRESS(0)) phy (.ref_clk(eth_clk), .crs_dv(eth_dv), .rxd(eth_rxd), .tx_en(eth_en), .txd(eth_txd), .mdc(mdc), .mdio(mdio));
    // the speaker: the test program's tone, read as an I2S chip does it
    wire        spk_bck, spk_ws, spk_din, spk_on;
    reg  [32:0] spk = 0;
    reg         spk_was = 0;
    integer     high = 0, low = 0, odd = 0 /* the queue's last samples are in the tone's first */, on_hdmi = 0;
    always @(posedge spk_bck) begin
        spk = {spk[31:0], spk_din};
        if (spk_ws != spk_was & spk_on) begin
            if (spk[31:17] == 15'h0FA0 >> 1) high = high + 1; else if (spk[31:17] == 15'h7830) low = low + 1; else odd = odd + 1;     // 4000, -4000
        end
        spk_was = spk_ws;
    end
    // the picture decoder and the blitter at their port of the DDR3: ticks in which both wait
    integer     jp_both = 0, jp_orders = 0;
    always @(posedge dut.v_clk) begin if (dut.jp_sel & dut.bl_sel) jp_both = jp_both + 1; if (dut.jp_take) jp_orders = jp_orders + 1; end
    // the MP3 decoder's samples: with RATE and VOL as after a reset each comes out one sample after it was taken
    reg  [31:0] mp_was = 0, mp_now = 0;
    integer     mp_heard = 0, mp_wrong = 0;
    always @(posedge clk) if (dut.mp_take & dut.mp_there) begin mp_was = mp_now; mp_now = dut.mp_sample; end
    always @(dut.snd_new) if (dut.mp_there) begin if (dut.snd_sample !== mp_was) mp_wrong = mp_wrong + 1; else if (mp_was != 0) mp_heard = mp_heard + 1; end
    always @(dut.snd_new) if (dut.snd_on & (dut.snd_sample == 32'h0FA0_0FA0 | dut.snd_sample == 32'hF060_F060)) on_hdmi = on_hdmi + 1;
    wire [8:1]  us_tx;
    integer     m, spi0_bits = 0, spi1_bits = 0;
    reg         kbd = 1;
    wire        kbd_tx, led;
    always #10 clk = !clk;
    computer #(.VERSION(32'h2026_1226), .BAUD(BAUD), .KBD_BAUD(BAUD), .INIT0("build/test0.hex"), .INIT1("build/test1.hex"),
        .FONT0("build/font0.hex"), .FONT1("build/font1.hex"), .FONT2("build/font2.hex"), .FONT3("build/font3.hex"), .PALETTE("../display/palette.hex")) dut (
        .clk(clk), .reset(reset), .buttons(2'b00), .led(led), .uart_rx(line), .uart_tx(tx),
        .uarts_rx(us_tx | 8'b0001_0010), .uarts_tx(us_tx),            // a wire from TX to RX, but not at 2 and 5
        .sd_clk(sd_clk), .sd_mosi(sd_mosi), .sd_cs_n(sd_cs_n), .sd_miso(sd_miso), .spi0_clk(spi0_clk), .spi0_mosi(spi0_mosi),
        .spi0_en_n(spi0_en_n), .spi0_miso(1'b1), .spi0_dev(spi0_dev),
        .spi1_clk(spi1_clk), .spi1_mosi(spi1_mosi), .spi1_en_n(spi1_en_n), .spi1_miso(spi1_mosi), .spi1_dev(spi1_dev),
        .flash_clk(flash_clk), .flash_mosi(flash_mosi), .flash_cs_n(flash_cs_n), .flash_miso(flash_miso),
        .i2c0_scl_low(scl_low), .i2c0_sda_low(sda_low), .i2c0_scl(scl), .i2c0_sda(sda),
        .i2c1_scl_low(scl1_low), .i2c1_sda_low(sda1_low), .i2c1_scl(!scl1_low), .i2c1_sda(!sda1_low),
        .eth_ref_clk(eth_clk), .eth_crs_dv(eth_dv), .eth_rxd(eth_rxd), .eth_tx_en(eth_en), .eth_txd(eth_txd), .eth_mdc(mdc), .eth_mdo(mdo), .eth_mdo_on(mdo_on), .eth_mdi(mdio),
        .spk_bck(spk_bck), .spk_ws(spk_ws), .spk_din(spk_din), .spk_on(spk_on), .xint(18'h2A5F7), .kbd_rx(kbd), .kbd_tx(kbd_tx));
    flash_model flash (.sclk(flash_clk), .cs_n(flash_cs_n), .mosi(flash_mosi), .miso(flash_miso));
    initial flash.asleep = 1;
    // the microSD card, and what goes out on SPI bus 0
    sd_model #(.BUSY_TRIES(1)) card (.sclk(sd_clk), .cs_n(sd_cs_n), .mosi(sd_mosi), .miso(sd_miso));
    initial for (m = 0; m < 65536; m = m + 1) card.mem[m] = m * 7 + (m >> 8) * 13 + 5;
    always @(posedge spi0_clk) if (!spi0_en_n & spi0_dev == 5) spi0_bits = spi0_bits + 1;
    always @(posedge spi1_clk) if (!spi1_en_n & spi1_dev == 5) spi1_bits = spi1_bits + 1;
    real        bit_ns = 1.0e9 / BAUD;
    // the keyboard's module: its bytes, and the last frame that it got
    integer     q, x;
    reg [7:0]   kb;
    reg [87:0]  lamp = 0;
    always begin
        @(negedge kbd_tx); #(bit_ns / 2);
        for (x = 0; x < 8; x = x + 1) begin #(bit_ns); kb[x] = kbd_tx; end
        #(bit_ns); lamp = {lamp[79:0], kb};
    end
    integer     o;
    task usb(input [87:0] f, input integer len);
        for (o = len - 1; o >= 0; o = o - 1) begin
            kbd = 0; #(bit_ns);
            for (q = 0; q < 8; q = q + 1) begin kbd = f[8 * o + q]; #(bit_ns); end
            kbd = 1; #(bit_ns);
        end
    endtask
    integer     j, k, i, c, n = 0, wrong = 0, ticks = 0, full = 0, quick = 0, taken = 0, refused = 0;
    // the picture: after the test program's frame interrupt the first 6 rows of its screen, of 16 lines each (SCALE x2)
    integer      X = 0, Y = 0, seen = 0, dots = 0, p, code, h;
    reg [31:0]   must, under;
    integer      rest, sp, sx, sy, mixed = 0;
    reg [23:0]   sum;
    reg          watch = 0, was = 0;
    reg [8*38-1:0] title = "flo64: text, graphics, sprites, copper";
    reg [7:0]    rowbits;
    // +dump: the whole frame into build/screen.hex, and that is all (make screen)
    integer      dump = 0, lines = 96;
    initial if ($test$plusargs("dump")) begin dump = $fopen("build/screen.hex", "w"); lines = 720; end
    // the pixel clock stands, to save time, until the test program sets the mode, and when enough is seen
    initial dut.video.clocks.still = 1;
    always @(posedge dut.video.again) dut.video.clocks.still = 0;
    always @(seen) if (seen == lines) dut.video.clocks.still = 1;
    always @(posedge dut.video.loaded) watch = 1;
    always @(posedge dut.video.pix) if (watch & seen < lines) begin
        if (dut.video.t_visible) begin
            // the copper: colour 32 is another one every 8 lines
            if (X == 0 & dut.video.pal.ram[32] !== 32'hFF00_0010 + Y / 8 * 32'h0001_0002) begin wrong = wrong + 1; $display("the copper, line %0d: %h   WRONG", Y, dut.video.pal.ram[32]); end
            p = X / 16; code = 32;                                  // the cell of the row
            if (Y < 16 & p < 38) code = title[8 * (37 - p) +: 8];
            if (Y >= 32 & p < 64) code = (Y / 16 - 2) * 64 + p;
            code = code * 4 + (Y / 2 % 8) / 4;
            case (Y / 2 % 4) 0: rowbits = dut.video.f0.ram[code]; 1: rowbits = dut.video.f1.ram[code]; 2: rowbits = dut.video.f2.ram[code]; default: rowbits = dut.video.f3.ram[code]; endcase
            if ((Y < 16 & p < 38) | (Y >= 32 & p < 64)) begin
                code = rowbits[7 - X / 2 % 8] ? 240 : 32; dots = dots + (code == 240); must = dut.video.pal.ram[code];
            end else begin                                          // the graphics over colour 32
                must = dut.video.pal.ram[(X / 2 % 256) ^ (Y / 2 % 64)]; code = must[31:24] + must[31]; under = dut.video.pal.ram[32];
                for (h = 0; h < 3; h = h + 1) must[8*h +: 8] = (must[8*h +: 8] * code + under[8*h +: 8] * (256 - code)) / 256;
            end
            // the 8 sprites, from the front one back: 32 x 32 at 520 + 12 n, 2 + 2 n, the graphics' first pixels, colours 32 n on, ALPHA 192
            rest = 256; sum = 0;
            for (sp = 0; sp < 8; sp = sp + 1) begin
                sx = X / 2 - 520 - 12 * sp; sy = Y / 2 - 2 - 2 * sp;
                if (sx >= 0 & sx < 32 & sy >= 0 & sy < 32 & sx != sy) begin
                    under = dut.video.pal.ram[((sx ^ sy) + 32 * sp) & 255]; code = under[31:24] * 193 / 256; code = rest * (code + code / 128) / 256;
                    for (h = 0; h < 3; h = h + 1) sum[8*h +: 8] = sum[8*h +: 8] + code * under[8*h +: 8] / 256;
                    rest = rest - code; mixed = mixed + 1;
                end
            end
            for (h = 0; h < 3; h = h + 1) must[8*h +: 8] = sum[8*h +: 8] + rest * must[8*h +: 8] / 256;
            if (dump != 0) $fwrite(dump, "%06x\n", dut.video.rgb);
            else if (dut.video.rgb !== must[23:0]) begin wrong = wrong + 1; if (wrong < 9) $display("the picture, %0d, %0d   WRONG", X, Y); end
            X = X + 1;
        end else if (was) begin X = 0; Y = Y + 1; seen = seen + 1; if (dump != 0 & seen == lines) begin $fclose(dump); $finish; end end
        was = dut.video.t_visible;
    end
    initial if ($test$plusargs("nocard")) begin card.present = 0; phy.present = 0; end       // make test-nocard
    reg [7:0]   g;
    reg [8*10-1:0] last = 0;
    reg [7:0]   got [0:4095];
    always @(posedge clk) begin ticks = ticks + 1;
        taken = taken + ((dut.cpu.ex.go & dut.cpu.ex.c_hw & !dut.cpu.ex.refuse) === 1'b1);
        refused = refused + ((dut.cpu.ex.go & dut.cpu.ex.refuse) === 1'b1); full = full + ((dut.uart0.io_ready & dut.uart0.io_full) === 1'b1);
        quick = quick + ((dut.cpu.mem.quick & dut.cpu.mem_stall & !reset) === 1'b1); end
    always begin
        @(negedge tx); #(bit_ns / 2);
        for (k = 0; k < 8; k = k + 1) begin #(bit_ns); g[k] = tx; end
        #(bit_ns);
        if (tx !== 1) begin wrong = wrong + 1; $display("no stop bit   WRONG"); end
        $write("%c", g); $fflush; got[n] = g; n = n + 1; last = {last[71:0], g};
        if (last[47:0] == "FAILED" | last == "unexpected") wrong = wrong + 1;
    end
    // the performance counters: the same counts from the processor's own wires; compared at each load while they stand still
    reg  [63:0] pc_n [0:20];
    reg  [20:0] pc_e, pc_e1;
    reg  [5:0]  pc_was = 0;
    reg  [1:0]  pc_gap = 0;
    reg         pc_own = 0, pc_l0, pc_d, pc_g, pc_g4;
    integer     pc_seen = 0, pc_still = 0;
    initial begin pc_e = 0; pc_e1 = 0; for (i = 0; i < 21; i = i + 1) pc_n[i] = 0; end
    always @(posedge clk) begin : perf_check
        integer a;
        // what CTRL says holds from the tick of the store on; so the events of a tick wait for the next one
        if (reset | (dut.counters.c.w & dut.io_wdata[1])) for (a = 0; a < 21; a = a + 1) pc_n[a] = 0;
        else for (a = 0; a < 21; a = a + 1) if (pc_e[a] & dut.counters.c.run & (a == 20 | !dut.counters.c.main | ((a == 10 | (a >= 12 & a <= 14)) ? pc_g4 : pc_g))) pc_n[a] = pc_n[a] + 1;
        pc_still = dut.counters.c.run | reset ? 0 : pc_still + 1;
        if (dut.pf_ready & !dut.io_we & dut.io_size == 3 & dut.io_addr[11:0] >= 8 & dut.io_addr[11:0] <= 12'hA8 & pc_still > 4) begin
            pc_seen = pc_seen + 1;
            if ($test$plusargs("perf")) $write("<%h: %0d>", dut.io_addr[7:0], dut.pf_rdata);
            if (dut.pf_rdata !== pc_n[dut.io_addr[7:3] - 1]) begin wrong = wrong + 1; $display("counter %h: %0d, must be %0d   WRONG", dut.io_addr[7:0], dut.pf_rdata, pc_n[dut.io_addr[7:3] - 1]); end
        end
        // ---- this tick
        pc_g = (dut.st[12:6] == 0); pc_g4 = pc_own; pc_d = !dut.cpu.mem_stall & !dut.cpu.fault; pc_e = 0;
        pc_e[0] = 1; pc_e[1] = dut.cpu.ex.go; pc_e[5] = dut.cpu.mem_stall & !dut.cpu.fault; pc_e[2] = dut.cpu.fault | (!dut.cpu.mem_stall & !dut.cpu.ex.valid);
        pc_e[3] = pc_d & dut.cpu.ex.valid & (dut.cpu.ex.fwd.a.ld | dut.cpu.ex.fwd.b.ld);
        pc_e[6] = pc_d & dut.cpu.ex.valid & dut.cpu.ex.c_wait & !dut.irq;
        pc_e[4] = !(pc_e[1] | pc_e[2] | pc_e[3] | pc_e[5] | pc_e[6]);
        pc_e[7] = pc_e[2] & pc_gap[1]; pc_gap = {pc_gap[0], !dut.cpu.fe.held & dut.cache.ic.i_sel};
        pc_l0 = (dut.cache.dc.state == 2) | (dut.cache.dc.state == 3) | (dut.cache.dc.state == 1 & dut.cache.dc.looked);
        pc_e[8] = pc_e[5] & pc_l0; pc_e[9] = pc_e[5] & dut.cpu.mem.io & !pc_l0;
        pc_e[10] = pc_d & dut.cpu.x_valid & dut.cpu.x_counts;
        pc_e[11] = dut.cpu.fe.redirect;
        pc_e[12] = pc_d & dut.cpu.x_mem & (dut.cpu.mem.hit | dut.cpu.x_stack);
        pc_e[13] = pc_d & dut.cpu.x_mem & !pc_e[12] & dut.cpu.x_load; pc_e[14] = pc_d & dut.cpu.x_mem & !pc_e[12] & dut.cpu.x_store;
        pc_e[20:15] = {pc_d & dut.cpu.x_valid & dut.cpu.x_vec & dut.cpu.x_hw, {dut.cpu.mem.spilling, dut.cpu.mem.filling, dut.cache.dc.wb_v & !dut.cache.dc.wb_wc, dut.cache.dc.state == 2, dut.cache.ic.i_sel} & ~pc_was[4:0]};
        pc_was = {1'b0, dut.cpu.mem.spilling, dut.cpu.mem.filling, dut.cache.dc.wb_v & !dut.cache.dc.wb_wc, dut.cache.dc.state == 2, dut.cache.ic.i_sel};
        if (!dut.cpu.mem_stall) pc_own = pc_g & !dut.cpu.ex.c_hw;       // for what is in stage 4 from the next tick on
    end
    task put(input [7:0] b);
        begin
            line = 0; #(bit_ns);
            for (j = 0; j < 8; j = j + 1) begin line = b[j]; #(bit_ns); end
            line = 1; #(bit_ns);
        end
    endtask
    reg [8*12-1:0] text = "Hello, flo64";
    integer     x0 = 0, y0 = 0;
    reg [8*9-1:0] ports = "1-34-678 ";
    always @(posedge clk) if (last === " to UART8 ") y0 = n;
    reg [8*9-1:0] inputs = "0002A5F7 ";
    always @(posedge clk) if (last === "t inputs: ") x0 = n;
    reg [8*17-1:0] scan = "I2C bus 0: 57 68 ";
    always @(posedge clk) if (last[8*9-1:0] === "I2C bus 0") m = n - 9;         // where it stands in got
    initial begin
        repeat (5) @(posedge clk); #1 reset = 0;
        ticks = 0; #100 if (led !== 0) begin wrong = wrong + 1; $display("the LED is on   WRONG"); end
        wait (last[63:0] == "all good");
        wait (last[15:0] == 16'h0D0A);
        $display("computer: %0d ticks, %0d stores to a full UART; %0d loads on the D-cache's short way; DDR3 %0d lines read, %0d written",
            ticks, full, quick, dut.mem.mc.reads, dut.mem.mc.writes);
        for (i = 0; i < 17; i = i + 1) if (got[m + i] !== scan[8*(16 - i) +: 8]) begin wrong = wrong + 1; $display("I2C bus 0: %c   WRONG", got[m + i]); end
        for (i = 0; i < 9; i = i + 1) if (got[y0 + i] !== ports[8*(8 - i) +: 8]) begin wrong = wrong + 1; $display("UART1 to UART8: %c   WRONG", got[y0 + i]); end
        for (i = 0; i < 9; i = i + 1) if (got[x0 + i] !== inputs[8*(8 - i) +: 8]) begin wrong = wrong + 1; $display("the interrupt inputs: %c   WRONG", got[x0 + i]); end
        if (spi0_bits != 24 | spi1_bits != 24 | card.blocks_read != card.present | card.blocks_written != 0) begin wrong = wrong + 1;
            $display("SPI bus 0: %0d bits, bus 1: %0d; the card: %0d blocks read, %0d written   WRONG", spi0_bits, spi1_bits, card.blocks_read, card.blocks_written); end
        if (phy.frames != 2 * phy.present | (phy.present & phy.regs[0] != 16'h3300)) begin wrong = wrong + 1; $display("Ethernet: %0d frames, register 0 %h   WRONG", phy.frames, phy.regs[0]); end
        if (pc_seen < 40) begin wrong = wrong + 1; $display("the counters: %0d loads   WRONG", pc_seen); end
        wrong = wrong + flash.strange + (flash.bytes_read != 0);
        if (spk_on !== 1 | high < 100 | low < 100 | odd > 40 | on_hdmi < 100) begin wrong = wrong + 1; $display("the tone: %0d, %0d, %0d, %0d   WRONG", high, low, odd, on_hdmi); end
        if (mp_heard < 30 | mp_wrong != 0) begin wrong = wrong + 1; $display("the MP3: %0d samples heard, %0d others   WRONG", mp_heard, mp_wrong); end
        if (jp_both < 10 | jp_orders < 100) begin wrong = wrong + 1; $display("the picture: %0d orders, %0d ticks beside the blitter   WRONG", jp_orders, jp_both); end
        if (led !== 1) begin wrong = wrong + 1; $display("the LED is off   WRONG"); end
        i = n;
        for (c = 11; c >= 0; c = c - 1) put(text[8*c +: 8]);
        put(13);
        #(300 * bit_ns);                                // the interrupt comes after 40 bits without a character
        if (n != i + 14) begin wrong = wrong + 1; $display("%0d characters came back   WRONG", n - i); end
        for (c = 0; c < 12; c = c + 1) if (got[i + c] !== text[8*(11 - c) +: 8]) wrong = wrong + 1;
        if (got[i + 12] !== 13 | got[i + 13] !== 10) wrong = wrong + 1;
        // left Shift and A, twice; nothing held; the mouse
        repeat (2) usb({24'h57AB01, 64'h02000400_00000000}, 11);
        #(400 * bit_ns); if (last !== {"00040102", 16'h0D0A}) begin wrong = wrong + 1; $display("the keys   WRONG"); end
        #(200 * bit_ns); if (lamp !== 88'h57AB12_00000000_02_07AC20) begin wrong = wrong + 1; $display("the LEDs: %h   WRONG", lamp); end
        usb({24'h57AB01, 64'h0}, 11);
        #(400 * bit_ns); if (last !== {"00000100", 16'h0D0A}) begin wrong = wrong + 1; $display("no keys   WRONG"); end
        usb({24'h57AB02, 32'h01_05_FE_01}, 7);
        #(400 * bit_ns); if (last !== {"FFFE0005", 16'h0D0A}) begin wrong = wrong + 1; $display("the mouse   WRONG"); end
        wrong = wrong + dut.mem.mc.wrong;
        wait (seen == lines); if (dots < 5000 | mixed < 10000) begin wrong = wrong + 1; $display("the picture is empty   WRONG"); end
        reset = 1; repeat (5) @(posedge clk); #1 reset = 0; last = 0;
        wait (last[39:0] == "flo64");
        #(20 * bit_ns);
        $display("computer: %0d interrupts taken, %0d refused; %0d wrong", taken, refused, wrong);
        $finish;
    end
    initial begin #90_000_000 $display("computer: HANGS at %h, 1 or more wrong", dut.cpu.ex.pc); $finish; end
endmodule
