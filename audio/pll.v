// pll.v: the sound's clock, 50 MHz / 2 * 29 / 59 = 12.28814 MHz, 256 * 48,000 but for 11 millionths (audio.md, "The clock").
//   Inside the PLL runs at 725 MHz; it must be 650 to 1300.
//   PLL_INIT is Gowin's start-up of the PLL, as in ../ddr3/pll.v.
module sound_clock (
    input  wire clk,                        // 50 MHz
    input  wire reset,
    output wire snd
);
    wire       pll_lock, pll_reset;
    wire [5:0] icp;
    wire [2:0] res;
    PLL_INIT #(.CLK_PERIOD(20), .MULTI_FAC(29)) init (
        .CLKIN(clk), .I_RST(reset), .O_RST(pll_reset), .PLLLOCK(pll_lock), .O_LOCK(), .ICPSEL(icp), .LPFRES(res));
    PLL #(
        .FCLKIN("50"), .IDIV_SEL(2), .FBDIV_SEL(1), .MDIV_SEL(29), .MDIV_FRAC_SEL(0), .ODIV0_SEL(59), .ODIV0_FRAC_SEL(0),
        .CLKOUT0_EN("TRUE"), .CLKOUT1_EN("FALSE"), .CLKOUT2_EN("FALSE"), .CLKOUT3_EN("FALSE"), .CLKOUT4_EN("FALSE"),
        .CLKOUT5_EN("FALSE"), .CLKOUT6_EN("FALSE"), .CLKFB_SEL("INTERNAL"), .LPF_CAP(2'b00),
        .DYN_ICP_SEL("TRUE"), .DYN_LPF_SEL("TRUE")
    ) pll (
        .CLKIN(clk), .CLKFB(1'b0), .RESET(pll_reset), .PLLPWD(1'b0), .RESET_I(1'b0), .RESET_O(1'b0),
        .LOCK(pll_lock), .CLKOUT0(snd), .CLKOUT1(), .CLKOUT2(), .CLKOUT3(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .CLKFBOUT(),
        .FBDSEL(6'd0), .IDSEL(6'd0), .MDSEL(7'd0), .MDSEL_FRAC(3'd0), .ODSEL0(7'd0), .ODSEL0_FRAC(3'd0), .ODSEL1(7'd0),
        .ODSEL2(7'd0), .ODSEL3(7'd0), .ODSEL4(7'd0), .ODSEL5(7'd0), .ODSEL6(7'd0), .DT0(4'd0), .DT1(4'd0), .DT2(4'd0), .DT3(4'd0),
        .ICPSEL(icp), .LPFRES(res), .LPFCAP(2'b00), .PSSEL(3'd0), .PSDIR(1'b0), .PSPULSE(1'b0),
        .ENCLK0(1'b1), .ENCLK1(1'b1), .ENCLK2(1'b1), .ENCLK3(1'b1), .ENCLK4(1'b1), .ENCLK5(1'b1), .ENCLK6(1'b1),
        .SSCPOL(1'b0), .SSCON(1'b0), .SSCMDSEL(7'd0), .SSCMDSEL_FRAC(3'd0));
endmodule
