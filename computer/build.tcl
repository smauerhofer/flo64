# build.tcl: synthesis, place and route and the bitstream with Gowin EDA, no GUI. place.py runs it:
#   gw_sh build.tcl <the .cst> <the .sdc> <the include path> <the sources>
# For a board from before July 2025 (chip version B) change 138C to 138B.
set_device -name GW5AST-138C GW5AST-LV138PG484AC1/I0
foreach f [lrange $argv 3 end] { add_file $f }
add_file [lindex $argv 0]
add_file [lindex $argv 1]
set_option -include_path [lindex $argv 2]
set_option -top_module top
set_option -verilog_std sysv2017
set_option -output_base_name flo64
set_option -gen_text_timing_rpt 1
set_option -place_option 3
set_option -route_option 2
set_option -replicate_resources 1
# after loading, the flash's pins are ours; Gowin counts them to the parallel port (CPU), too
set_option -use_mspi_as_gpio 1
set_option -use_cpu_as_gpio 1
run all
