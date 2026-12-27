// boot_tb.v: the computer starts with the boot loader; one run, as boot_test.py asks for it with plusargs:
//   +card=file      an image on the card from block 8 on     +nocard     +sdsc: a card that counts bytes
//   +bad=b +times=n block b fails n times (+mute: silently)  +reset=n    S1 in the middle of the n-th block that is read
//   +flash=file     an image in the flash     +noflash     +sleeps     +busy=n: it is busy for n looks     +flreset=n: S1 at its byte n
//   +s2             S2 is held                               +ser0=file .. +ser3=file   what the serial port gets each time
//   +noddr          the DDR3 never gets ready                +ddrerr     a line does not come       it is asked for
// What the computer says goes to the output; it ends when hello.s has sent back an x, or nothing more can come.
`timescale 1ns/1ps
module boot_tb;
    localparam BAUD = 5_000_000;                   // 10 ticks a bit, for a short simulation
    localparam SIZE = 131072;
    reg  clk = 0, reset = 1, line = 1, s2 = 0;
    wire flash_clk, flash_mosi, flash_cs_n, flash_miso;
    wire tx, sd_clk, sd_mosi, sd_cs_n, sd_miso;
    always #10 clk = !clk;
    // the loader's second lasts 1.2 ms, and the card starts at 12.5 MHz, not 400 kHz
    computer #(.VERSION(32'h2026_1224), .BAUD(BAUD), .BRD_HZ(60_000), .SD_HZ(1_600_000), .INIT0("build/boot0.hex"), .INIT1("build/boot1.hex"),
        .INIT2("build/boot2.hex"), .INIT3("build/boot3.hex"),
        .FONT0("build/font0.hex"), .FONT1("build/font1.hex"), .FONT2("build/font2.hex"), .FONT3("build/font3.hex"), .PALETTE("../display/palette.hex")) dut (
        .clk(clk), .reset(reset), .buttons({s2, 1'b0}), .led(), .uart_rx(line), .uart_tx(tx), .uarts_rx(8'hFF),
        .sd_clk(sd_clk), .sd_mosi(sd_mosi), .sd_cs_n(sd_cs_n), .sd_miso(sd_miso), .spi0_miso(1'b1), .spi1_miso(1'b1),
        .flash_clk(flash_clk), .flash_mosi(flash_mosi), .flash_cs_n(flash_cs_n), .flash_miso(flash_miso), .xint(18'h3FFFF), .i2c0_scl(1'b1), .i2c0_sda(1'b1), .i2c1_scl(1'b1), .i2c1_sda(1'b1), .kbd_rx(1'b1),
        .eth_ref_clk(1'b0), .eth_crs_dv(1'b0), .eth_rxd(2'b00), .eth_mdi(1'b1));
    sd_model #(.SIZE(SIZE)) card (.sclk(sd_clk), .cs_n(sd_cs_n), .mosi(sd_mosi), .miso(sd_miso));

    initial dut.video.clocks.still = 1;            // the picture's clock stands: nobody looks
    flash_model flash (.sclk(flash_clk), .cs_n(flash_cs_n), .mosi(flash_mosi), .miso(flash_miso));

    reg [8*64-1:0] name;
    reg [7:0]      s [0:SIZE-1], g;
    reg [8*14-1:0] last = 0;
    integer        f, n, i, j, k, at, asked = 0, fast = 0;
    real           bit_ns = 1.0e9 / BAUD;
    initial begin
        for (i = 0; i < SIZE; i = i + 1) card.mem[i] = 0;
        if ($value$plusargs("card=%s", name)) begin f = $fopen(name, "rb"); n = $fread(card.mem, f, 4096); $fclose(f); end
        #1 if ($value$plusargs("flash=%s", name)) begin f = $fopen(name, "rb"); n = $fread(flash.mem, f); $fclose(f); end
        if ($test$plusargs("noflash")) flash.present = 0;
        if ($test$plusargs("sleeps")) begin flash.asleep = 1; flash.wake = 4500; end
        if ($value$plusargs("busy=%d", i)) flash.polls = i;
        if ($test$plusargs("nocard")) card.present = 0;
        if ($test$plusargs("sdsc")) card.sdhc = 0;
        if ($value$plusargs("bad=%d", i)) card.bad_block = i;
        if ($value$plusargs("times=%d", i)) card.bad_times = i;
        if ($test$plusargs("mute")) card.mute = 1;
        if ($test$plusargs("s2")) s2 = 1;
        if ($test$plusargs("noddr")) force dut.mem_ok = 0;
        repeat (5) @(posedge clk); #1 reset = 0;
        if ($value$plusargs("reset=%d", at)) begin
            wait (card.blocks_read == at); #50_000 reset = 1; repeat (5) @(posedge clk); #1 reset = 0;
            $display("\n<S1>");
        end
        if ($value$plusargs("flreset=%d", at)) begin
            wait (flash.bytes_read == at); #70 reset = 1; repeat (5) @(posedge clk); #1 reset = 0;
            $display("\n<S1>");
        end
        if ($test$plusargs("ddrerr")) begin
            wait (card.blocks_read == 3); @(posedge clk); #1 force dut.mem_error = 1; @(posedge clk); #1 release dut.mem_error;
        end
    end
    // the flash sleeps: the loader waits 1/8192 second for it, only 140 ns here. So in that run it reads a CLK_HZ that
    // makes it 5 us; without the wait the next command comes too early
    wire clk_hz = dut.io_sel & dut.is_brd & (dut.io_addr[11:0] == 12'h004);
    always @(clk_hz) if ($test$plusargs("sleeps")) begin
        if (clk_hz === 1'b1) force dut.brd_rdata = 8192 * 250; else release dut.brd_rdata;
    end
    // SCLK: 25 MHz at most
    time t0 = 0;
    always @(posedge sd_clk) begin if ($time - t0 < 40) fast = fast + 1; t0 = $time; end

    task put(input [7:0] b);
        begin
            line = 0; #(bit_ns);
            for (j = 0; j < 8; j = j + 1) begin line = b[j]; #(bit_ns); end
            line = 1; #(bit_ns);
        end
    endtask
    always begin
        @(negedge tx); #(bit_ns / 2);
        for (k = 0; k < 8; k = k + 1) begin #(bit_ns); g[k] = tx; end
        #(bit_ns);
        if (tx !== 1) $display("<no stop bit>");
        if (g != 13) $write("%c", g);
        $fflush; last = {last[8*13-1:0], g};
    end
    task done(input [8*20-1:0] why);
        begin
            #(200 * bit_ns);
            $display("\n<%0s; %0d blocks read, %0d written>", why, card.blocks_read, card.blocks_written);
            if (fast != 0) $display("<SCLK is too fast>");
            if (flash.strange != 0) $display("<the flash: %0d strange things>", flash.strange);
            if (dut.mem.mc.wrong != 0) $display("<the DDR3 was used wrongly>");
            $finish;
        end
    endtask
    always @(last) begin
        if (last[8*6-1:0] == "type: ") begin #(20 * bit_ns) put("x"); #(40 * bit_ns) done("end"); end
        if (last[8*7-1:0] == "Stopped") done("end");
    end
    always begin
        wait (last[8*11-1:0] == {"the image", 16'h0D0A});
        case (asked)
            0: i = $value$plusargs("ser0=%s", name);
            1: i = $value$plusargs("ser1=%s", name);
            2: i = $value$plusargs("ser2=%s", name);
            default: i = $value$plusargs("ser3=%s", name);
        endcase
        asked = asked + 1;
        if (i == 0) done("it waits");
        f = $fopen(name, "rb"); n = $fread(s, f); $fclose(f);
        #(20 * bit_ns);
        for (at = 0; at < n; at = at + 1) put(s[at]);
        wait (last[8*11-1:0] != {"the image", 16'h0D0A});
    end
    // nothing on any wire for 4 ms: it hangs. (The longest pause is the loader's 2 seconds for the DDR3, 2.4 ms)
    time    alive = 0;
    always begin @(tx or line or sd_clk or flash_clk or reset); alive = $time; end       // (so Verilator waits; "always @(..)" it takes for logic)
    always begin #100_000 if ($time - alive > 4_000_000) done("HANGS"); end
    // the longest image here has 70 blocks: a loader that reads on and on is wrong too
    always @(card.blocks_read) if (card.blocks_read > 100) done("READS ON AND ON");
    // (in the flash: 5 blocks)
    always @(flash.bytes_read) if (flash.bytes_read > 10240) done("READS ON AND ON");
endmodule
