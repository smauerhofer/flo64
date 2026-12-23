# Stage 3 of the flo64 processor: execute. So far its parts: the ALU with the shifter
# and the counters, the conditions, the flags, the multiplier; forwarding, and execute's
# registers: the stack pointers and their limits, ST, TMPL and the others.
#
#   make test      test-alu, test-forward, test-registers (make -j3 test: side by side):
#                  the ALU and mul against model.py, the others against models in
#                  regs_tb.v (Icarus Verilog, Python)
#   make timing    size and speed on the chip, each part on its own (Gowin EDA's gw_sh):
#                  timing-alu, timing-mul (the multiplier test, multest), timing-shifter,
#                  timing-count, timing-path (all of execute's long paths together); the results in build/timing_<part>/impl/pnr
#   make clean

PYTHON   ?= python
GW_SH    ?= gw_sh
SRC      := alu.v shifter.v count.v cond.v flags.v mul.v
REGS     := forward.v sread.v stackregs.v limits.v status.v specials.v flags.v
PARTS    := alu mul shifter count path
WHAT_alu := 0
WHAT_mul := 1
WHAT_shifter := 2
WHAT_count   := 3
WHAT_path    := 4

.PHONY: all test test-alu test-forward test-registers timing clean $(PARTS:%=timing-%)

all: test

test: test-alu test-forward test-registers

test-alu: build/stage3_tb.vvp build/alu.txt
	vvp -n build/stage3_tb.vvp

test-forward test-registers: test-%: build/regs_tb.vvp
	vvp -n $< +$*

build/regs_tb.vvp: regs_tb.v $(REGS)
	mkdir -p build
	iverilog -g2005 -Wall -s regs_tb -o $@ regs_tb.v $(REGS)

build/alu.txt: model.py
	mkdir -p build
	$(PYTHON) model.py

build/stage3_tb.vvp: stage3_tb.v $(SRC)
	mkdir -p build
	iverilog -g2005 -Wall -s stage3_tb -o $@ stage3_tb.v $(SRC)

timing: $(PARTS:%=timing-%)

$(PARTS:%=timing-%): timing-%: $(SRC) $(REGS) timing/timing.v timing/path.v timing/timing.tcl timing/timing.sdc
	mkdir -p build/timing_$*
	sed -e 's/module timing /module top /' -e 's/WHAT = 0) (/WHAT = $(WHAT_$*)) (/' timing/timing.v > build/timing_$*/top.v
	cd build/timing_$* && $(GW_SH) ../../timing/timing.tcl > log.txt 2>&1 || (tail -5 log.txt; false)
	$(PYTHON) timing/report.py build/timing_$*

clean:
	rm -rf build
