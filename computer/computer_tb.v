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
    wire [8:1]  us_tx;
    integer     m, spi0_bits = 0, spi1_bits = 0;
    reg         kbd = 1;
    wire        kbd_tx, led;
    always #10 clk = !clk;
    computer #(.VERSION(32'h2026_1226), .BAUD(BAUD), .KBD_BAUD(BAUD), .INIT0("build/test0.hex"), .INIT1("build/test1.hex"),
        .INIT2("build/test2.hex"), .INIT3("build/test3.hex")) dut (
        .clk(clk), .reset(reset), .buttons(2'b00), .led(led), .uart_rx(line), .uart_tx(tx),
        .uarts_rx(us_tx | 8'b0001_0010), .uarts_tx(us_tx),            // a wire from TX to RX, but not at 2 and 5
        .sd_clk(sd_clk), .sd_mosi(sd_mosi), .sd_cs_n(sd_cs_n), .sd_miso(sd_miso), .spi0_clk(spi0_clk), .spi0_mosi(spi0_mosi),
        .spi0_en_n(spi0_en_n), .spi0_miso(1'b1), .spi0_dev(spi0_dev),
        .spi1_clk(spi1_clk), .spi1_mosi(spi1_mosi), .spi1_en_n(spi1_en_n), .spi1_miso(spi1_mosi), .spi1_dev(spi1_dev),
        .flash_clk(flash_clk), .flash_mosi(flash_mosi), .flash_cs_n(flash_cs_n), .flash_miso(flash_miso),
        .i2c0_scl_low(scl_low), .i2c0_sda_low(sda_low), .i2c0_scl(scl), .i2c0_sda(sda),
        .i2c1_scl_low(scl1_low), .i2c1_sda_low(sda1_low), .i2c1_scl(!scl1_low), .i2c1_sda(!sda1_low),
        .xint(18'h2A5F7), .kbd_rx(kbd), .kbd_tx(kbd_tx));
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
    initial if ($test$plusargs("nocard")) card.present = 0;       // make test-nocard
    integer     j, k, i, c, n = 0, wrong = 0, ticks = 0, full = 0, quick = 0, taken = 0, refused = 0;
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
        wrong = wrong + flash.strange + (flash.bytes_read != 0);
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
        reset = 1; repeat (5) @(posedge clk); #1 reset = 0; last = 0;
        wait (last[39:0] == "flo64");
        #(20 * bit_ns);
        $display("computer: %0d interrupts taken, %0d refused; %0d wrong", taken, refused, wrong);
        $finish;
    end
    initial begin #90_000_000 $display("computer: HANGS at %h, 1 or more wrong", dut.cpu.ex.pc); $finish; end
endmodule
