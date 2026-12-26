# The DDR3 on the Tang Mega 138K module, and its test on its own (ddr3.md).
#
#   make test      ddr3.v and the test on a model of the controller (Icarus Verilog)
#   make board     the test's bitstream (Gowin EDA's gw_sh, 2 minutes): build/board/impl/pnr/ddr3test.fs
#   make load      the bitstream into the FPGA's SRAM (openFPGALoader; gone at power off)

GW_SH    ?= gw_sh
LOADER   ?= openFPGALoader
CABLE    ?= ft2232
BITFILE  := build/board/impl/pnr/ddr3test.fs
SRC      := ddr3test.v ddr3.v ../uart/uart_tx.v

.PHONY: all test board load
all: board

test: build/test_tb.vvp
	vvp -n $< > build/test.txt; cat build/test.txt; grep -q ' 0 wrong' build/test.txt

build/test_tb.vvp: test_tb.v $(SRC) model.v
	mkdir -p build
	iverilog -g2005 -DFLO64_SIM -s test_tb -o $@ $^

board: $(BITFILE)

$(BITFILE): top.v pll.v $(SRC) $(wildcard ip/*.v) test.cst ddr3.cst top.sdc build.tcl
	mkdir -p build/board
	sed 's/MEM\//mem\//' test.cst ddr3.cst > build/board/top.cst
	cd build/board && $(GW_SH) ../../build.tcl > log.txt 2>&1 || (grep ERROR log.txt; false)
	grep -A6 "Max Frequency Summary" build/board/impl/pnr/ddr3test.tr

load: $(BITFILE)
	$(LOADER) -c $(CABLE) $(BITFILE)
