# build.tcl: the HDMI test's bitstream with Gowin EDA, no GUI (make board). In build/board:
#   gw_sh ../../build.tcl
# PLL_INIT is read from Gowin's folder ipcore beside the one of gw_sh.
set_device -name GW5AST-138C GW5AST-LV138PG484AC1/I0
set ip [file dirname [file dirname [file normalize [info nameofexecutable]]]]/ipcore
foreach f {hdmitest.v clocks.v raster.v pattern.v tmds.v hdmi.v packets.v ../uart/uart_tx.v} { add_file ../../$f }
add_file $ip/PLL_ADV/data/PLL/pll_init.v
add_file ../../hdmitest.cst
add_file ../../hdmitest.sdc
set_option -top_module hdmitest
set_option -verilog_std sysv2017
set_option -output_base_name hdmitest
set_option -gen_text_timing_rpt 1
run all
