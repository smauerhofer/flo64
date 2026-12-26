# timing.tcl: the processor with the boot RAM through Gowin's synthesis, place and route
#   cd build/timing_cpu; gw_sh ../../timing/timing.tcl      (make timing)
set_device -name GW5AST-138C GW5AST-LV138PG484AC1/I0
add_file ../../../cpu.v
add_file ../../fetch.v
foreach f {decode predecode constants decoder sequencer regfile} { add_file ../../../stage2/$f.v }
foreach f {execute forward sread alu shifter count mul cond flags stackregs limits status specials} {
    add_file ../../../stage3/$f.v
}
foreach f {fpu divide} { add_file ../../../fpu/$f.v }
foreach f {check memaccess stackcache bootram} { add_file ../../../stage4/$f.v }
add_file ../../../bus.v
add_file ../../timing/top.v
add_file ../../timing/timing.sdc
set_option -include_path {../../..}
set_option -top_module top
set_option -verilog_std v2001
set_option -output_base_name part
set_option -gen_text_timing_rpt 1
set_option -place_option 1
run all
