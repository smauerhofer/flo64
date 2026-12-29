// clocks.v: the pixel clock and five times it, for the five output modes, from the board's 50 MHz. video.md, "The clocks".
//   A new mode: the PLL is held in reset, gets its dividers from outside, and starts again. locked = 0 meanwhile, some 20 ms.
//   The serializers (hdmi.v) and the divider must leave their reset in the same tick of the fast clock, and a reset cannot reach them all within
//   2.7 ns. So the fast clock stands meanwhile: the PLL locks, clear ends, and 16 ticks later the PLL lets its clock out (ENCLK0).
//   PLL_INIT is Gowin's start-up of the PLL (ipcore/PLL_ADV/data/PLL/pll_init.v), as in ../ddr3/pll.v: it tries the filter's settings.
//   Its MULTI_FAC is right for a multiplier of 17 to 34; all modes have such a one.
module video_clocks (
    input  wire       clk,                  // 50 MHz
    input  wire       reset,
    input  wire [2:0] mode,                 // 0 .. 4; may change at any time
    output reg  [2:0] pix_mode,             // the mode the clocks have; stands while locked = 1
    output wire       fast,                 // 5 x the pixel clock
    output wire       pix,
    output reg        clear,                // 1: the serializers' reset. It ends while fast stands
    output wire       locked                // the clocks run
);
    // 50 MHz * (mul + part / 8) / div
    reg  [6:0] mul, div;
    reg  [2:0] part;
    always @(*)
        case (pix_mode)                     // fast         pixel clock     wanted
            3'd0:    begin mul = 7'd30; part = 3'd2; div = 7'd12; end   // 126.04       25.208          25.2
            3'd1:    begin mul = 7'd24; part = 3'd0; div = 7'd6;  end   // 200          40              40
            3'd2:    begin mul = 7'd26; part = 3'd0; div = 7'd4;  end   // 325          65              65
            default: begin mul = 7'd22; part = 3'd2; div = 7'd3;  end   // 370.83       74.167          74.25
        endcase
    // the PLL takes them the other way round: 128 - n, 7 - n
    reg  [6:0] mdsel, odsel;
    reg  [2:0] mfrac;
    reg  [6:0] hold = 0;                    // 64 ticks of reset, the dividers stand from the second on
    initial pix_mode = 3'd0;
    always @(posedge clk) begin
        if (reset | (mode != pix_mode)) hold <= 7'd0;
        else if (!hold[6])              hold <= hold + 1'b1;
        pix_mode <= mode;
        mdsel    <= 7'd0 - mul;
        odsel    <= 7'd0 - div;
        mfrac    <= ~part;
    end
    wire       pll_reset, pll_lock, lock;
    wire [5:0] icp;
    wire [2:0] res;
    PLL_INIT #(.CLK_PERIOD(20), .MULTI_FAC(24)) init (
        .CLKIN(clk), .I_RST(!hold[6]), .O_RST(pll_reset), .PLLLOCK(pll_lock), .O_LOCK(lock), .ICPSEL(icp), .LPFRES(res));
    reg  [5:0] step = 0;                    // since the PLL has locked: 16 ticks of clear, 16 of rest, the clock runs, locked
    reg        run  = 0;
    initial clear = 1;
    always @(posedge clk) begin
        if (!(lock & hold[6])) step <= 6'd0;
        else if (step != 6'd48) step <= step + 1'b1;
        clear <= (step < 6'd16);
        run   <= (step >= 6'd32);
    end
    assign locked = lock & hold[6] & (step == 6'd48);
    PLL #(
        .FCLKIN("50"), .IDIV_SEL(1), .FBDIV_SEL(1), .MDIV_SEL(22), .MDIV_FRAC_SEL(2), .ODIV0_SEL(3), .ODIV0_FRAC_SEL(0),
        .DYN_MDIV_SEL("TRUE"), .DYN_ODIV0_SEL("TRUE"),
        .CLKOUT0_EN("TRUE"), .CLKOUT1_EN("FALSE"), .CLKOUT2_EN("FALSE"), .CLKOUT3_EN("FALSE"), .CLKOUT4_EN("FALSE"),
        .CLKOUT5_EN("FALSE"), .CLKOUT6_EN("FALSE"), .CLKFB_SEL("INTERNAL"), .LPF_CAP(2'b00),
        .DYN_ICP_SEL("TRUE"), .DYN_LPF_SEL("TRUE")
    ) pll (
        .CLKIN(clk), .CLKFB(1'b0), .RESET(pll_reset), .PLLPWD(1'b0), .RESET_I(1'b0), .RESET_O(1'b0),
        .LOCK(pll_lock), .CLKOUT0(fast), .CLKOUT1(), .CLKOUT2(), .CLKOUT3(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .CLKFBOUT(),
        .FBDSEL(6'd0), .IDSEL(6'd0), .MDSEL(mdsel), .MDSEL_FRAC(mfrac), .ODSEL0(odsel), .ODSEL0_FRAC(3'd7), .ODSEL1(7'd0),
        .ODSEL2(7'd0), .ODSEL3(7'd0), .ODSEL4(7'd0), .ODSEL5(7'd0), .ODSEL6(7'd0), .DT0(4'd0), .DT1(4'd0), .DT2(4'd0), .DT3(4'd0),
        .ICPSEL(icp), .LPFRES(res), .LPFCAP(2'b00), .PSSEL(3'd0), .PSDIR(1'b0), .PSPULSE(1'b0),
        .ENCLK0(run), .ENCLK1(1'b1), .ENCLK2(1'b1), .ENCLK3(1'b1), .ENCLK4(1'b1), .ENCLK5(1'b1), .ENCLK6(1'b1),
        .SSCPOL(1'b0), .SSCON(1'b0), .SSCMDSEL(7'd0), .SSCMDSEL_FRAC(3'd0));
    CLKDIV #(.DIV_MODE("5")) fifth (.HCLKIN(fast), .RESETN(!clear), .CALIB(1'b0), .CLKOUT(pix));
endmodule
