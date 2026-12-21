# build.tcl: synthesis, place and route and the bitstream with Gowin EDA, no GUI.
#   gw_sh build.tcl            ->  impl/pnr/hello.fs
#
# The chip: GW5AST-138C (boards sold since July 2025). For an older board with the
# B version, change 138C to 138B.

set_device -name GW5AST-138C GW5AST-LV138PG484AC1/I0

add_file top.v
add_file hello.v
add_file top.cst
add_file top.sdc

set_option -top_module top
set_option -verilog_std v2001
set_option -output_base_name hello

run all
