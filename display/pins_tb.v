// pins_tb.v: hdmitest.v whole, with Gowin's own models of PLL, CLKDIV, OSER10 and ELVDS_OBUF (the Makefile takes them out of prim_sim.v).
// S2 is pressed +mode=n times. Then the bits are read from the four pairs of pins, in step with the clock wire as a monitor does it,
// and the first lines are checked, the pixel clock is measured, and the line on the serial port read. A "millisecond" is 1 us here, a "second" 200 us.
`timescale 1ns/1ps
module PLL_INIT #(parameter CLK_PERIOD = 20, MULTI_FAC = 24) (          // in place of Gowin's: no search, only the PLL's reset and lock
    input CLKIN, I_RST, PLLLOCK, output O_RST, output [5:0] ICPSEL, output [2:0] LPFRES, output O_LOCK);
    reg [4:0] n = 0;
    always @(posedge CLKIN or posedge I_RST) if (I_RST) n <= 0; else if (!(&n)) n <= n + 1'b1;
    assign O_RST = !n[3] & !n[4], O_LOCK = PLLLOCK & (&n), ICPSEL = 0, LPFRES = 0;
endmodule
module pins_tb;
    GSR GSR (.GSRI(1'b1));
    reg         clk = 0, s1_n = 1, s2_n = 1;
    always #10 clk = !clk;
    wire        tx, psv;
    wire [3:0]  p, n;
    hdmitest #(.MS(50), .SECOND(200), .DIV(256)) dut (.clk(clk), .s1_n(s1_n), .s2_n(s2_n), .uart_tx(tx), .tmds_p(p), .tmds_n(n), .hdmi_psv(psv), .hdmi_hpd(1'b1));
    integer     band, mode = 0, wrong = 0, i, j, W, HS, HT, lines, pixels, total, wide;
    real        t0, t1, period, MHz;
    task bad(input [8*30-1:0] what); begin wrong = wrong + 1; if (wrong < 20) $display("mode %0d: %0s   WRONG", mode, what); end endtask
    reg  [9:0]  w [0:3];
    task word;                                                          // the ten bits after a rising clock wire
        begin
            @(posedge p[3]); #(period / 20.0);
            for (i = 0; i < 10; i = i + 1) begin
                for (j = 0; j < 4; j = j + 1) w[j][i] = p[j];
                if (n !== ~p) bad("a pair not opposite");
                if (i != 9) #(period / 10.0);
            end
            if (w[3] !== 10'b0000011111) bad("the clock wire");
        end
    endtask
    function control(input [9:0] c); control = (c == 10'h354) | (c == 10'h0AB) | (c == 10'h154) | (c == 10'h2AB); endfunction
    function [7:0] decode(input [9:0] c);
        reg [7:0] q; begin q = c[7:0] ^ {8{c[9]}}; decode = {q[7:1] ^ q[6:0] ^ {7{!c[8]}}, q[0]}; end
    endfunction
    reg  [23:0] got, want;
    reg         h, h_was;
    always @(dut.pix_mode) begin #200 if (dut.locked | !dut.clocks.pll_reset) bad("a new mode without a new start of the PLL"); end
    // ---- the serializers' reset: it ends while the fast clock stands, long after its last edge and long before the next; and all four
    //      load a word in the same tick, not at the pixel clock's edge
    real        t_fast = 0, t_clear = 0, t_pix = 0, t_near = 1000, t_after = 1000, t_load = 0, gap_b, gap_a;
    integer     n_clear = 0;
    always @(dut.fast) begin
        if (n_clear > 0 && t_clear > t_fast && $realtime - t_clear < 100) bad("the reset ends, and the clock runs at once");
        t_fast = $realtime;
    end
    always @(negedge dut.hdmi.clear) begin
        t_clear = $realtime; n_clear = n_clear + 1;
        if (t_fast > 0 && t_clear - t_fast < 100) bad("the reset ends while the clock runs");
        if (dut.locked) bad("a reset while locked");
    end
    wire [3:0]  up = {dut.hdmi.pair[3].ser.d_up0, dut.hdmi.pair[2].ser.d_up0, dut.hdmi.pair[1].ser.d_up0, dut.hdmi.pair[0].ser.d_up0};
    always @(posedge dut.pix) begin #0.01 if (dut.locked) begin gap_b = $realtime - 0.01 - t_load; if (gap_b < t_near) t_near = gap_b; end t_pix = $realtime - 0.01; end
    always @(posedge dut.fast) begin
        if (dut.locked && up != 4'h0 && up != 4'hF) bad("the four do not load together");
        if (up == 4'hF) begin t_load = $realtime; gap_a = $realtime - t_pix; if (dut.locked && gap_a < t_after) t_after = gap_a; end
    end
    // ---- the serial port
    integer     j_tx, khz, n_said = 0;
    reg  [8*60-1:0] text = 0, said = 0;
    reg  [7:0]  c;
    always @(negedge tx) begin
        #160; for (j_tx = 0; j_tx < 8; j_tx = j_tx + 1) begin #320 c[j_tx] = tx; end
        #320; if (!tx) bad("no stop bit");
        if (c == 10) begin said = text; text = 0; n_said = n_said + 1; end else if (c != 13) text = {text[8*59-1:0], c};
    end
    reg  [8*46-1:0] expected;
    initial begin
        if ($value$plusargs("mode=%d", mode)) ;
        case (mode)
            0: begin W = 640;  HS = 96;  HT = 800;  MHz = 25.2083; expected = "mode 0   640 x  480  00025 kHz  .. Hz  monitor"; end
            1: begin W = 800;  HS = 128; HT = 1056; MHz = 40.0;    expected = "mode 1   800 x  600  00040 kHz  .. Hz  monitor"; end
            2: begin W = 1024; HS = 136; HT = 1344; MHz = 65.0;    expected = "mode 2  1024 x  768  00065 kHz  .. Hz  monitor"; end
            3: begin W = 1280; HS = 40;  HT = 1650; MHz = 74.1667; expected = "mode 3  1280 x  720  00074 kHz  .. Hz  monitor"; end
            4: begin W = 1920; HS = 44;  HT = 2200; MHz = 74.1667; expected = "mode 4  1920 x 1080  00074 kHz  .. Hz  monitor"; end
        endcase
        #120_000;
        for (i = 0; i < mode; i = i + 1) begin                          // each press bounces
            s2_n = 0; #300 s2_n = 1; #3400 s2_n = 0; #9000 s2_n = 1; #200 s2_n = 0; #150 s2_n = 1; #50_000;
        end
        if (dut.pix_mode !== mode) bad("the mode");
        if (psv !== 1) bad("PSV");
        if (!dut.locked) bad("not locked");
        @(posedge p[3]); t0 = $realtime; repeat (1000) @(posedge p[3]); t1 = $realtime; period = (t1 - t0) / 1000;
        if (1000.0 / period > MHz * 1.0005 || 1000.0 / period < MHz * 0.9995) bad("the pixel clock");
        for (band = 0; band < 2; band = band + 1) begin
        dut.raster.y = band ? 12'd258 : 12'd2;                          // the band of greys: all values of a colour; the eight colours
        h_was = 0; lines = -1; total = 0; pixels = 0; wide = 0;
        while (lines < 4) begin
            word;
            if (control(w[0])) begin
                h = (w[0] == 10'h0AB || w[0] == 10'h2AB) ^ (mode == 0 || mode == 2);
                if (h & !h_was) begin
                    if (lines > 0) begin
                        if (total != HT) bad("the length of a line");
                        if (pixels != W && pixels != 0) bad("the pixels of a line");
                        if (wide != HS) bad("the length of HSYNC");
                    end
                    total = 0; pixels = 0; wide = 0; lines = lines + 1;
                end
                wide = wide + h; h_was = h;
            end else if (lines >= 0) begin                              // but for the frame and the walking line
                got  = {decode(w[2]), decode(w[1]), decode(w[0])};
                want = band ? (pixels % 256) * 65793
                    : {(pixels / 128) % 2 ? 8'd0 : 8'hFF, (pixels / 256) % 2 ? 8'd0 : 8'hFF, (pixels / 64) % 2 ? 8'd0 : 8'hFF};
                if (got !== want && !(got === 24'hFFFFFF && (pixels == 0 || pixels == W - 1 || pixels == dut.pattern.walk))) bad("another colour");
                pixels = pixels + 1;
            end
            total = total + 1;
        end
        end
        @(n_said); @(n_said);                                               // the second line has a whole measurement
        khz = said[8*21 +: 4] * 10 + said[8*20 +: 4] - expected[8*21 +: 4] * 10 - expected[8*20 +: 4];
        if (khz > 1 || khz < -1) bad("the kHz on the serial port");     // 8 us are short: one more or less
        for (i = 45; i >= 0; i = i - 1)
            if (expected[8*i +: 8] != "." && i != 20 && i != 21 && said[8*i +: 8] !== expected[8*i +: 8]) begin bad("the line on the serial port"); i = -1; end
        force dut.ms = 0; force dut.one = 1; force dut.frame = 0;       // the counters of decimal digits
        @(negedge clk) dut.khz = 0; dut.frames = 0; repeat (10995) @(negedge clk);
        if (dut.khz !== 20'h10995) bad("counting in decimal digits");
        force dut.frame = 1; repeat (37) @(negedge clk); force dut.frame = 0;
        if (dut.frames !== 8'h37) bad("counting frames");
        if (n_clear != mode + 1) bad("one reset for each mode");
        if (t_near < period / 6 || t_after < period / 6) bad("a word is loaded at the pixel clock's edge");
        $display("pins, mode %0d: %0.3f MHz, a word loaded %0.1f ns after the pixel clock, %0.1f before; \"%0s\"; %0d wrong", mode, 1000.0 / period, t_after, t_near, said[8*46-1:0], wrong);
        $finish;
    end
    initial begin #3_000_000 $display("pins, mode %0d: no end; 1 or more wrong", mode); $finish; end
endmodule
