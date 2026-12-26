# timing.tcl: decode, execute and the checks through Gowin's synthesis, place and route
#   cd build/timing_pipe; gw_sh ../../timing/timing.tcl      (make timing)
set_device -name GW5AST-138C GW5AST-LV138PG484AC1/I0
foreach f {decode predecode constants decoder sequencer regfile} { add_file ../../$f.v }
foreach f {execute forward sread alu shifter count mul cond flags stackregs limits status specials} {
    add_file ../../../stage3/$f.v
}
foreach f {fpu divide} { add_file ../../../fpu/$f.v }
add_file ../../../stage4/check.v
add_file ../../timing/pipe.v
add_file ../../timing/timing.sdc
set_option -include_path {../../..}
set_option -top_module top
set_option -verilog_std v2001
set_option -output_base_name part
set_option -gen_text_timing_rpt 1
set_option -place_option 1
run all
