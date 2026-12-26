# build.tcl: the DDR3 test's bitstream with Gowin EDA, no GUI (make board). In build/board:
#   gw_sh ../../build.tcl
# Gowin's IP cores are in the folder ipcore beside the one of gw_sh.
set_device -name GW5AST-138C GW5AST-LV138PG484AC1/I0
set ip [file dirname [file dirname [file normalize [info nameofexecutable]]]]/ipcore
foreach f {top.v ddr3test.v ddr3.v pll.v ../uart/uart_tx.v} { add_file ../../$f }
add_file $ip/PLL_ADV/data/PLL/pll_init.v
add_file $ip/DDR3/data/ddr3_1_4code_hs/ddr3_1_4code_hs.v
add_file $ip/DDR3/data/ddr3_1_4code_hs/DDR3_TOP.v
add_file top.cst
add_file ../../top.sdc
set_option -include_path "../../ip;$ip/DDR3/data/ddr3_1_4code_hs"
set_option -top_module top
set_option -verilog_std sysv2017
set_option -output_base_name ddr3test
set_option -gen_text_timing_rpt 1
run all
