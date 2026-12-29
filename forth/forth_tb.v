// forth_tb.v: the whole computer starts the FORTH kernel (make test): the boot loader takes it from the card, it runs its
// tests (test.fs), then this bench types at its prompt.
//   +blocks=file goes on the card at block 1024 (4 KB each); +bad=n: the card's block n fails 4 times
//   +card=file   the image     +type=file   what is typed (test.py makes it), pairs of bytes: 0 and a byte to send;
//   1 and 0: wait for the next prompt, "> "; 2 and 1, 2 or 3: press or release S2, take the card out or put it in, change between SDHC and
//   SDSC; 3 and a byte: from the keyboard's module; 4 and n: wait n milliseconds of FORTH; 5 and n: the picture's clock starts, and the next
//   whole picture goes into the file of +picture= (n: with .n behind its name), a line rrggbb for each dot; n = 255: only the clock, but not before
//   the screen has 640 x 480 dots; 6 and n: wait for n pictures. The end: a last prompt
// The board's register says 5 MHz, so FORTH's millisecond has 5000 ticks, a tenth of a real one.
//   With LIVE defined all that comes from a pipe instead (live.cpp, cardcheck.py), and the card has 48 MB.
//   +long=n: it stops after n ms, not 1200; one second is 50 million ticks
//   +sound=file: the samples that go out     +net: the Ethernet module is there     +frames=file: the frames that go out, a line of hex each
// What the computer says goes to the output. Simulated time is limited to 1.2 s, 60 million ticks, but for +long; test.py judges.
`timescale 1ns/1ps
module forth_tb;
    localparam BAUD = 5_000_000;                   // 10 ticks a bit, for a short simulation
`ifdef LIVE
    localparam SIZE = 50331648;                // 48 MB: LCARS and LEDIT, too
    import "DPI-C" function int live_get();    // live.cpp
    integer    live = -1, pause = 0;
`else
    localparam SIZE = 8388608;                 // 8 MB: the ranges BOOT .. SOURCE
`endif
    reg  clk = 0, reset = 1, line = 1, s2 = 0, kbd = 1;
    // what is connected (devtest.fs): UART1 to itself, 2 and 3 to each other; the sending wires of 4 and 5 to the interrupt inputs 1 and 2;
    // SPI bus 0: a flash is device 5; bus 1: MOSI to MISO, its other wires to the interrupt inputs 10 .. 14; I2C: devices $68 (a clock whose
    // time is lost) and $57 on bus 0, $50 on bus 1
    wire [8:1] ut;
    wire       s0_clk, s0_mosi, s0_en_n, s0_miso, s1_clk, s1_mosi, s1_en_n, c0_low, d0_low, c1_low, d1_low;
    wire [2:0] s0_dev, s1_dev;
    tri1       c0, d0, c1, d1;
    assign c0 = c0_low ? 1'b0 : 1'bz;
    assign d0 = d0_low ? 1'b0 : 1'bz;
    assign c1 = c1_low ? 1'b0 : 1'bz;
    assign d1 = d1_low ? 1'b0 : 1'bz;
    i2c_model #(.ADDRESS(7'h68)) rtc (.scl(c0), .sda(d0));
    i2c_model #(.ADDRESS(7'h57)) eeprom (.scl(c0), .sda(d0));
    i2c_model #(.ADDRESS(7'h50)) other (.scl(c1), .sda(d1));
    flash_model #(.SIZE(256)) flash (.sclk(s0_clk), .cs_n(s0_en_n | s0_dev != 5), .mosi(s0_mosi), .miso(s0_miso));
    wire       e_clk, e_dv, e_en, e_mdc, e_mdo, e_on;
    wire [1:0] e_rxd, e_txd;
    tri1       e_mdio;
    assign     e_mdio = e_on ? e_mdo : 1'bz;
    phy_model #(.ADDRESS(1)) phy (.ref_clk(e_clk), .crs_dv(e_dv), .rxd(e_rxd), .tx_en(e_en), .txd(e_txd), .mdc(e_mdc), .mdio(e_mdio));
    initial phy.present = $test$plusargs("net") != 0;
    integer    frames = 0, e_n = 0;
    reg [7:0]  e_b = 0;
    reg [8*64-1:0] name4;
    initial if ($value$plusargs("frames=%s", name4)) frames = $fopen(name4, "w");
    always @(posedge e_clk) if (frames != 0) begin
        if (e_en) begin
            e_b = {e_txd, e_b[7:2]}; e_n = e_n + 1;
            if (e_n % 4 == 0) $fwrite(frames, "%02x", e_b);
        end else if (e_n != 0) begin $fwrite(frames, "\n"); e_n = 0; $fflush; end
    end
    integer q;
    initial begin rtc.mem[15] = 8'h80; #1 for (q = 0; q < 256; q = q + 1) flash.mem[q] = q * 7 + 3; end
    wire tx, sd_clk, sd_mosi, sd_cs_n, sd_miso;
    always #10 clk = !clk;
    computer #(.VERSION(32'h2026_1224), .BAUD(BAUD), .KBD_BAUD(BAUD), .BRD_HZ(5_000_000), .SD_HZ(1_600_000), .INIT0("build/boot0.hex"), .INIT1("build/boot1.hex"),
        .INIT2("build/boot2.hex"), .INIT3("build/boot3.hex"),
        .FONT0("build/font0.hex"), .FONT1("build/font1.hex"), .FONT2("build/font2.hex"), .FONT3("build/font3.hex"), .PALETTE("../display/palette.hex")) dut (
        .clk(clk), .reset(reset), .buttons({s2, 1'b0}), .led(), .uart_rx(line), .uart_tx(tx), .uarts_rx({5'h1F, ut[2], ut[3], ut[1]}), .uarts_tx(ut),
        .sd_clk(sd_clk), .sd_mosi(sd_mosi), .sd_cs_n(sd_cs_n), .sd_miso(sd_miso), .spi0_miso(s0_miso), .spi1_miso(s1_mosi),
        .spi0_clk(s0_clk), .spi0_mosi(s0_mosi), .spi0_en_n(s0_en_n), .spi0_dev(s0_dev), .spi1_clk(s1_clk), .spi1_mosi(s1_mosi), .spi1_en_n(s1_en_n), .spi1_dev(s1_dev),
        .flash_clk(), .flash_mosi(), .flash_cs_n(), .flash_miso(1'b1), .xint({3'h7, s1_clk, s1_en_n, s1_dev, 7'h7F, ut[5], ut[4], 1'b1}),
        .i2c0_scl(c0), .i2c0_sda(d0), .i2c1_scl(c1), .i2c1_sda(d1), .i2c0_scl_low(c0_low), .i2c0_sda_low(d0_low), .i2c1_scl_low(c1_low), .i2c1_sda_low(d1_low), .kbd_rx(kbd),
        .eth_ref_clk(e_clk), .eth_crs_dv(e_dv), .eth_rxd(e_rxd), .eth_tx_en(e_en), .eth_txd(e_txd), .eth_mdc(e_mdc), .eth_mdo(e_mdo), .eth_mdo_on(e_on), .eth_mdi(e_mdio));
    sd_model #(.SIZE(SIZE)) card (.sclk(sd_clk), .cs_n(sd_cs_n), .mosi(sd_mosi), .miso(sd_miso));
    initial dut.video.clocks.still = 1;            // the picture's clock stands: nobody looks yet

    reg [8*64-1:0] name, name3;
    reg [7:0]      typed [0:65535], g = 0, g1 = 0, g2 = 0;
    integer        f, n, i, j, k, at, prompts = 0;
    real           bit_ns = 1.0e9 / BAUD;
    task put(input [7:0] b);
        begin
            line = 0; #(bit_ns);
            for (j = 0; j < 8; j = j + 1) begin line = b[j]; #(bit_ns); end
            line = 1; #(bit_ns);
        end
    endtask
    integer picture = 0, X = 0;
    reg     whole = 0;
    always @(posedge dut.video.loaded) if (picture != 0) whole = 1;
    always @(posedge dut.video.pix) if (whole & dut.video.t_visible) begin
        $fwrite(picture, "%06x\n", dut.video.rgb);
        X = X + 1;
        if (X == ((dut.video.clocks.pix_mode == 0) ? 640 * 480 : 1280 * 720)) begin $fclose(picture); whole = 0; picture = 0; end
    end
    // +sound=file: every sample that goes out (right, left), a line of 8 digits, from the first that is not 0 on
    integer heard = 0;
    reg     loud = 0;
    initial if ($value$plusargs("sound=%s", name3)) heard = $fopen(name3, "w");
    always @(dut.sound.sample_new) if (heard != 0) begin
        if (dut.sound.sample != 0) loud = 1;
        if (loud) $fwrite(heard, "%08x\n", dut.sound.sample);
    end
    task done(input [8*20-1:0] why);
        begin
            #(200 * bit_ns);
            $display("\n<%0s; %0d ticks%0s>", why, $time / 20, (dut.mem.mc.wrong != 0) ? "; the DDR3 was used wrongly" : "");
            $finish;
        end
    endtask
    initial begin
        for (i = 0; i < SIZE; i = i + 1) card.mem[i] = 0;
        if ($value$plusargs("card=%s", name)) begin f = $fopen(name, "rb"); i = $fread(card.mem, f, 4096); $fclose(f); end
        if ($value$plusargs("blocks=%s", name)) begin f = $fopen(name, "rb"); i = $fread(card.mem, f, 4194304); $fclose(f); end
        if ($value$plusargs("bad=%d", card.bad_block)) card.bad_times = 4;
        n = 0;
        if ($value$plusargs("type=%s", name)) begin f = $fopen(name, "rb"); n = $fread(typed, f); $fclose(f); end
        repeat (5) @(posedge clk); #1 reset = 0;
`ifdef LIVE
        while (live != -2) begin
            live = live_get();
            if (live == -1) #20_000;
            else if (live[15:8] == 0) begin put(live[7:0]); #(pause * 200); end
            else if (live[15:8] == 7) begin reset = 1; repeat (5) @(posedge clk); #1 reset = 0; end
            else if (live[15:8] == 8) pause = live[7:0];
        end
        done("end");
`endif
        for (at = 0; at < n; at = at + 2)
            if (typed[at] == 1) begin wait (prompts != 0); prompts = 0; #(20 * bit_ns); end
            else if (typed[at] == 2)
                case (typed[at + 1]) 1: s2 = !s2; 2: card.present = !card.present; default: card.sdhc = !card.sdhc; endcase
            else if (typed[at] == 3) begin
                kbd = 0; #(bit_ns);
                for (j = 0; j < 8; j = j + 1) begin kbd = typed[at + 1][j]; #(bit_ns); end
                kbd = 1; #(bit_ns);
            end
            else if (typed[at] == 4) repeat (typed[at + 1]) #100_000;
            else if (typed[at] == 6) repeat (typed[at + 1]) @(posedge dut.video.loaded);
            else if (typed[at] == 5) begin
                if (typed[at + 1] == 255) wait (dut.video.clocks.pix_mode == 0);
                if (typed[at + 1] != 255 && $value$plusargs("picture=%s", name)) begin
                    wait (picture == 0); X = 0;
                    if (typed[at + 1] == 0) picture = $fopen(name, "w"); else begin $sformat(name3, "%0s.%0d", name, typed[at + 1]); picture = $fopen(name3, "w"); end
                end
                dut.video.clocks.still = 0;
            end
            else put(typed[at + 1]);
        wait (prompts != 0);
        done("end");
    end
    always begin
        @(negedge tx); #(bit_ns / 2);
        g2 = g1; g1 = g;
        for (k = 0; k < 8; k = k + 1) begin #(bit_ns); g[k] = tx; end
        #(bit_ns);
        if (tx !== 1) $display("<no stop bit>");
        if (g != 13) $write("%c", g);
        if ((g2 == 10 || g2 == "e") && g1 == ">" && g == " ") prompts = 1;       // "> ", and Scheme's "scheme> "
        $fflush;
    end
    integer long = 1200;
    initial begin if ($value$plusargs("long=%d", long)) ; repeat (long) #1_000_000; done("TIME IS UP"); end
endmodule
