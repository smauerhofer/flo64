# Stage 3 of the flo64 processor: execute. So far its parts: the ALU with the shifter
# and the counters, the conditions, the flags, the multiplier.
#
#   make test      the test bench against model.py (Icarus Verilog, Python)
#   make timing    size and speed on the chip, each part on its own (Gowin EDA's gw_sh):
#                  timing-alu, timing-mul (the multiplier test, multest), timing-shifter,
#                  timing-count; the results in build/timing_<part>/impl/pnr
#   make clean

PYTHON   ?= python
GW_SH    ?= gw_sh
SRC      := alu.v shifter.v count.v cond.v flags.v mul.v
PARTS    := alu mul shifter count
WHAT_alu := 0
WHAT_mul := 1
WHAT_shifter := 2
WHAT_count   := 3

.PHONY: all test timing clean $(PARTS:%=timing-%)

all: test

test: build/stage3_tb.vvp build/alu.txt
	vvp -n build/stage3_tb.vvp

build/alu.txt: model.py
	mkdir -p build
	$(PYTHON) model.py

build/stage3_tb.vvp: stage3_tb.v $(SRC)
	mkdir -p build
	iverilog -g2005 -Wall -s stage3_tb -o $@ stage3_tb.v $(SRC)

timing: $(PARTS:%=timing-%)

$(PARTS:%=timing-%): timing-%: $(SRC) timing/timing.v timing/timing.tcl timing/timing.sdc
	mkdir -p build/timing_$*
	sed -e 's/module timing /module top /' -e 's/WHAT = 0) (/WHAT = $(WHAT_$*)) (/' timing/timing.v > build/timing_$*/top.v
	cd build/timing_$* && $(GW_SH) ../../timing/timing.tcl > log.txt 2>&1 || (tail -5 log.txt; false)
	$(PYTHON) timing/report.py build/timing_$*

clean:
	rm -rf build
