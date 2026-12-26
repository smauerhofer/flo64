// The board's clock, the DDR3's, and the controller's (a quarter of that). Between them only ddr3.v's
// crossing, which needs no relation of the two.
create_clock -name clk -period 20 [get_ports {clk}]
create_clock -name clk400 -period 2.5 [get_nets {mem/clk400}]
create_clock -name d_clk -period 10 [get_pins {mem/mc/gw3_top/u_ddr_phy_top/fclkdiv/CLKOUT}]
set_clock_groups -asynchronous -group [get_clocks {clk}] -group [get_clocks {clk400}] -group [get_clocks {d_clk}]
