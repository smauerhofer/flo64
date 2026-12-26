# The clock to reach: 52.6 MHz, a little above the 50 MHz of the board. (Asked for 100, Gowin
# holds every path for urgent and ends up slower.)
create_clock -name clk -period 19.000 [get_ports {clk}]
