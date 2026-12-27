// pll_tb.v: the sound's clock, with Gowin's own model of the PLL (the Makefile takes it out of prim_sim.v).
`timescale 1ns/1ps
module PLL_INIT #(parameter CLK_PERIOD = 20, MULTI_FAC = 24) (          // in place of Gowin's: only the PLL's reset and lock
    input CLKIN, I_RST, PLLLOCK, output O_RST, output [5:0] ICPSEL, output [2:0] LPFRES, output O_LOCK);
    reg [4:0] n = 0;
    always @(posedge CLKIN or posedge I_RST) if (I_RST) n <= 0; else if (!(&n)) n <= n + 1'b1;
    assign O_RST = !n[3] & !n[4], O_LOCK = PLLLOCK & (&n), ICPSEL = 0, LPFRES = 0;
endmodule
module pll_tb;
    GSR GSR (.GSRI(1'b1));
    reg  clk = 0, reset = 1;
    always #10 clk = !clk;
    wire snd;
    sound_clock dut (.clk(clk), .reset(reset), .snd(snd));
    real t0, mhz;
    integer wrong = 0;
    real    vco;                         // Gowin's model takes any; the chip 650 to 1300 MHz
    initial begin
        #200 reset = 0; #100_000 @(posedge snd); t0 = $realtime; repeat (2000) @(posedge snd); mhz = 2.0e6 / ($realtime - t0);
        vco = 50.0 * dut.pll.FBDIV_SEL * dut.pll.MDIV_SEL / dut.pll.IDIV_SEL;
        if (vco < 650 | vco > 1300) begin wrong = wrong + 1; $display("%0.0f MHz inside the PLL   WRONG", vco); end
        if (mhz < 12.2868 | mhz > 12.2892) wrong = wrong + 1;
        $display("the sound's clock: %0.5f MHz, %0.2f samples a second; %0d wrong", mhz, mhz * 1.0e6 / 256, wrong); $finish;
    end
    initial begin #2_000_000 $display("the sound's clock: none; 1 wrong"); $finish; end
endmodule
