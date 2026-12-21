# hello: the first test on the Tang Console 138K. Rename to Makefile first:
#   mv Makefile.txt Makefile
#
#   make sim       the test bench (Icarus Verilog)
#   make board     synthesis, place and route, bitstream (Gowin EDA's gw_sh)
#   make load      the bitstream into the FPGA's SRAM (openFPGALoader; gone at power off)
#   make clean

GW_SH    ?= gw_sh
LOADER   ?= openFPGALoader
CABLE    ?= ft2232
BITFILE  := impl/pnr/hello.fs

SRC      := top.v hello.v
CONSTR   := top.cst top.sdc

.PHONY: all sim board load clean

all: board

sim: build/hello_tb.vvp
	vvp -n build/hello_tb.vvp

build/hello_tb.vvp: hello_tb.v hello.v
	mkdir -p build
	iverilog -g2005 -Wall -o $@ hello_tb.v hello.v

board: $(BITFILE)

$(BITFILE): $(SRC) $(CONSTR) build.tcl
	$(GW_SH) build.tcl

load: $(BITFILE)
	$(LOADER) -c $(CABLE) $(BITFILE)

clean:
	rm -rf build impl
