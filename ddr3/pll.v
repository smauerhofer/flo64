// pll.v: the DDR3's clock, 400 MHz from the board's 50 MHz (50 x 16 / 2). ddr3.md.
//   PLL_INIT is Gowin's start-up of the GW5A's PLL (ipcore/PLL_ADV/data/PLL/pll_init.v): it tries the
//   filter's settings until the PLL locks. stop comes from the controller: it halts the clock for a
//   moment while it sets up its dividers.
module ddr3_pll (
    input  wire clk,                // 50 MHz
    input  wire reset,
    input  wire run,                // the controller's pll_stop: 0 stops the clock
    output wire clk400,
    output wire lock
);
    wire       pll_lock, pll_reset;
    wire [5:0] icp;
    wire [2:0] res;
    PLL_INIT #(.CLK_PERIOD(20), .MULTI_FAC(16)) init (
        .CLKIN(clk), .I_RST(reset), .O_RST(pll_reset), .PLLLOCK(pll_lock), .O_LOCK(lock), .ICPSEL(icp), .LPFRES(res));
    PLL #(
        .FCLKIN("50"), .IDIV_SEL(1), .FBDIV_SEL(1), .MDIV_SEL(16), .MDIV_FRAC_SEL(0), .ODIV2_SEL(2),
        .CLKOUT0_EN("FALSE"), .CLKOUT1_EN("FALSE"), .CLKOUT2_EN("TRUE"), .CLKOUT3_EN("FALSE"), .CLKOUT4_EN("FALSE"),
        .CLKOUT5_EN("FALSE"), .CLKOUT6_EN("FALSE"), .CLKFB_SEL("INTERNAL"), .LPF_CAP(2'b00),
        .DYN_ICP_SEL("TRUE"), .DYN_LPF_SEL("TRUE")
    ) PLL_inst (
        .CLKIN(clk), .CLKFB(1'b0), .RESET(pll_reset), .PLLPWD(1'b0), .RESET_I(1'b0), .RESET_O(1'b0),
        .LOCK(pll_lock), .CLKOUT0(), .CLKOUT1(), .CLKOUT2(clk400), .CLKOUT3(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .CLKFBOUT(),
        .FBDSEL(6'd0), .IDSEL(6'd0), .MDSEL(7'd0), .MDSEL_FRAC(3'd0), .ODSEL0(7'd0), .ODSEL0_FRAC(3'd0), .ODSEL1(7'd0),
        .ODSEL2(7'd0), .ODSEL3(7'd0), .ODSEL4(7'd0), .ODSEL5(7'd0), .ODSEL6(7'd0), .DT0(4'd0), .DT1(4'd0), .DT2(4'd0), .DT3(4'd0),
        .ICPSEL(icp), .LPFRES(res), .LPFCAP(2'b00), .PSSEL(3'd0), .PSDIR(1'b0), .PSPULSE(1'b0),
        .ENCLK0(1'b1), .ENCLK1(1'b1), .ENCLK2(run), .ENCLK3(1'b1), .ENCLK4(1'b1), .ENCLK5(1'b1), .ENCLK6(1'b1),
        .SSCPOL(1'b0), .SSCON(1'b0), .SSCMDSEL(7'd0), .SSCMDSEL_FRAC(3'd0));
endmodule
