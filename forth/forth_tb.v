// forth_tb.v: the whole computer starts the FORTH kernel (make test): the boot loader takes it from the card, it runs its
// tests (test.fs), then this bench types at its prompt.
//   +blocks=file goes on the card at block 1024 (4 KB each); +bad=n: the card's block n fails 4 times
//   +card=file   the image     +type=file   what is typed (test.py makes it), pairs of bytes: 0 and a byte to send;
//   1 and 0: wait for the next prompt, "> "; 2 and 1, 2 or 3: press or release S2, take the card out or put it in, change between SDHC and
//   SDSC; 3 and a byte: from the keyboard's module; 4 and n: wait n milliseconds of FORTH; 5 and 0: the picture's clock starts, and the next
//   whole picture goes into the file of +picture=, a line rrggbb for each dot. The end: a last prompt
// The board's register says 5 MHz, so FORTH's millisecond has 5000 ticks, a tenth of a real one.
//   +sound=file: the samples that go out
// What the computer says goes to the output. Simulated time is limited to 1.2 s, 60 million ticks; test.py judges.
`timescale 1ns/1ps
module forth_tb;
    localparam BAUD = 5_000_000;                   // 10 ticks a bit, for a short simulation
    localparam SIZE = 8388608;                 // 8 MB: the ranges BOOT .. SOURCE
    reg  clk = 0, reset = 1, line = 1, s2 = 0, kbd = 1;
    wire back;                                     // UART1's wires are connected
    wire [8:2] others;
    wire tx, sd_clk, sd_mosi, sd_cs_n, sd_miso;
    always #10 clk = !clk;
    computer #(.VERSION(32'h2026_1224), .BAUD(BAUD), .KBD_BAUD(BAUD), .BRD_HZ(5_000_000), .SD_HZ(1_600_000), .INIT0("build/boot0.hex"), .INIT1("build/boot1.hex"),
        .INIT2("build/boot2.hex"), .INIT3("build/boot3.hex"),
        .FONT0("build/font0.hex"), .FONT1("build/font1.hex"), .FONT2("build/font2.hex"), .FONT3("build/font3.hex"), .PALETTE("../display/palette.hex")) dut (
        .clk(clk), .reset(reset), .buttons({s2, 1'b0}), .led(), .uart_rx(line), .uart_tx(tx), .uarts_rx({7'h7F, back}), .uarts_tx({others, back}),
        .sd_clk(sd_clk), .sd_mosi(sd_mosi), .sd_cs_n(sd_cs_n), .sd_miso(sd_miso), .spi0_miso(1'b1), .spi1_miso(1'b1),
        .flash_clk(), .flash_mosi(), .flash_cs_n(), .flash_miso(1'b1), .xint(18'h3FFFF), .i2c0_scl(1'b1), .i2c0_sda(1'b1), .i2c1_scl(1'b1), .i2c1_sda(1'b1), .kbd_rx(kbd),
        .eth_ref_clk(1'b0), .eth_crs_dv(1'b0), .eth_rxd(2'b00), .eth_mdi(1'b1));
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
        if (X == 1280 * 720) begin $fclose(picture); whole = 0; picture = 0; end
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
            else if (typed[at] == 5) begin
                if ($value$plusargs("picture=%s", name)) picture = $fopen(name, "w");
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
        if (g2 == 10 && g1 == ">" && g == " ") prompts = 1;
        $fflush;
    end
    initial begin #1_200_000_000 done("TIME IS UP"); end
endmodule
