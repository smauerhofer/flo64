// The board's clock, and the fastest the PLL makes: 370.83 MHz and a fifth of it (asked for a little more).
create_clock -name clk -period 20 [get_ports {clk}]
create_clock -name fast -period 2.69 [get_pins {clocks/pll/CLKOUT0}]
create_clock -name pix -period 13.45 [get_pins {clocks/fifth/CLKOUT}]
set_clock_groups -asynchronous -group [get_clocks {clk}] -group [get_clocks {fast pix}]
