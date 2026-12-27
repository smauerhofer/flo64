// forth_tb.v: the whole computer starts the FORTH kernel (make test): the boot loader takes it from the card, it runs its
// tests (test.fs), then this bench types at its prompt.
//   +card=file   the image     +type=file   what is typed: a byte 1 waits for the next prompt, "> "; the end: a last prompt
// The board's register says 5 MHz, so FORTH's millisecond has 5000 ticks, a tenth of a real one.
// What the computer says goes to the output. Simulated time is limited to 0.2 s, 10 million ticks; test.py judges.
`timescale 1ns/1ps
module forth_tb;
    localparam BAUD = 5_000_000;                   // 10 ticks a bit, for a short simulation
    localparam SIZE = 262144;
    reg  clk = 0, reset = 1, line = 1;
    wire back;                                     // UART1's wires are connected
    wire [8:2] others;
    wire tx, sd_clk, sd_mosi, sd_cs_n, sd_miso;
    always #10 clk = !clk;
    computer #(.VERSION(32'h2026_1224), .BAUD(BAUD), .BRD_HZ(5_000_000), .SD_HZ(1_600_000), .INIT0("build/boot0.hex"), .INIT1("build/boot1.hex"),
        .INIT2("build/boot2.hex"), .INIT3("build/boot3.hex"),
        .FONT0("build/font0.hex"), .FONT1("build/font1.hex"), .FONT2("build/font2.hex"), .FONT3("build/font3.hex"), .PALETTE("../display/palette.hex")) dut (
        .clk(clk), .reset(reset), .buttons(2'b00), .led(), .uart_rx(line), .uart_tx(tx), .uarts_rx({7'h7F, back}), .uarts_tx({others, back}),
        .sd_clk(sd_clk), .sd_mosi(sd_mosi), .sd_cs_n(sd_cs_n), .sd_miso(sd_miso), .spi0_miso(1'b1), .spi1_miso(1'b1),
        .flash_clk(), .flash_mosi(), .flash_cs_n(), .flash_miso(1'b1), .xint(18'h3FFFF), .i2c0_scl(1'b1), .i2c0_sda(1'b1), .i2c1_scl(1'b1), .i2c1_sda(1'b1), .kbd_rx(1'b1),
        .eth_ref_clk(1'b0), .eth_crs_dv(1'b0), .eth_rxd(2'b00), .eth_mdi(1'b1));
    sd_model #(.SIZE(SIZE)) card (.sclk(sd_clk), .cs_n(sd_cs_n), .mosi(sd_mosi), .miso(sd_miso));
    initial dut.video.clocks.still = 1;            // the picture's clock stands: nobody looks

    reg [8*64-1:0] name;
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
        n = 0;
        if ($value$plusargs("type=%s", name)) begin f = $fopen(name, "rb"); n = $fread(typed, f); $fclose(f); end
        repeat (5) @(posedge clk); #1 reset = 0;
        for (at = 0; at < n; at = at + 1)
            if (typed[at] == 1) begin wait (prompts != 0); prompts = 0; #(20 * bit_ns); end
            else put(typed[at]);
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
        if (g2 == 10 && g1 == ">" && g == " ") prompts = 1;
        $fflush;
    end
    initial begin #200_000_000 done("TIME IS UP"); end
endmodule
