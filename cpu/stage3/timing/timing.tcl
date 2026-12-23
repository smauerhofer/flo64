# timing.tcl: one part of stage 3 through synthesis, place and route (Gowin EDA)
#   cd build/timing_<part>; WHAT=<n> gw_sh ../../timing/timing.tcl      (make timing)
set_device -name GW5AST-138C GW5AST-LV138PG484AC1/I0
foreach f {alu.v shifter.v count.v cond.v flags.v mul.v forward.v sread.v stackregs.v limits.v status.v specials.v timing/path.v} { add_file ../../$f }
add_file top.v
add_file ../../timing/timing.sdc
set_option -top_module top
set_option -verilog_std v2001
set_option -output_base_name part
set_option -gen_text_timing_rpt 1
run all
