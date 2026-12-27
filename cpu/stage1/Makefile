# Stage 1 of the flo64 processor: fetch, and the tests of the whole processor
# (../cpu.v).
#
#   make -j8 test   random machine code out of a memory of lines, six runs side by side
#                   (SEEDS, COUNT), checked by ../stage2/check_trace.py; and ticks_tb.v: what
#                   jumps cost, and code that a program writes; and the boot RAM, the stack caches and the performance counters alone
#   make timing     size and speed on the chip (Gowin EDA's gw_sh); build/timing_cpu
#   make clean

PYTHON ?= python
GW_SH  ?= gw_sh
SEEDS  ?= 1 2 3 4 5 6
COUNT  ?= 40000
S2     := ../stage2
IRQC   := test-irqc1 test-irqc2 test-irqc3 test-irqc4
PERF   := test-perf1 test-perf2 test-perf3 test-perf4
STACKS := test-stacks1 test-stacks2 test-stacks3 test-stacks4
SRC    := ../cpu.v fetch.v $(addprefix $(S2)/,decode.v predecode.v constants.v decoder.v sequencer.v regfile.v) \
          $(addprefix ../stage3/,execute.v forward.v sread.v alu.v shifter.v count.v mul.v cond.v \
          flags.v stackregs.v limits.v status.v specials.v) $(addprefix ../fpu/,fpu.v divide.v) $(addprefix ../stage4/,check.v memaccess.v stackcache.v bootram.v) ../bus.v

.PHONY: all test test-ticks test-boot $(IRQC) $(PERF) $(STACKS) timing clean $(SEEDS:%=test-%)
all: test
test: test-ticks test-boot $(IRQC) $(PERF) $(STACKS) $(SEEDS:%=test-%)

$(SEEDS:%=test-%): test-%: build/cpu_tb.vvp $(S2)/code.py $(S2)/check_trace.py ../stage3/alu_model.py ../fpu/fp_model.py
	$(PYTHON) $(S2)/code.py $* $(COUNT) with-fetch > build/code$*.txt
	vvp -n build/cpu_tb.vvp +code=build/code$*.txt +trace=build/trace$*.txt +seed=$* > build/out$*.txt
	$(PYTHON) $(S2)/check_trace.py build/trace$*.txt build/out$*.txt with-fetch

test-ticks: build/ticks_tb.vvp
	vvp -n $< > build/ticks.txt; cat build/ticks.txt; grep -q ' 0 wrong' build/ticks.txt

test-boot: ../stage4/bootram_tb.v ../stage4/bootram.v
	mkdir -p build
	iverilog -g2005 -DFLO64_SIM -o build/bootram_tb.vvp $^
	vvp -n build/bootram_tb.vvp > build/boot.txt; cat build/boot.txt; grep -q ' 0 wrong' build/boot.txt

build/irqc_tb.vvp: ../irqc_tb.v ../irqc.v
	mkdir -p build
	iverilog -g2005 -s irqc_tb -o $@ $^

$(IRQC): test-irqc%: build/irqc_tb.vvp
	vvp -n $< +seed=$* > build/irqc$*.txt; cat build/irqc$*.txt; grep -q ' 0 wrong' build/irqc$*.txt

build/perf_tb.vvp: ../perf_tb.v ../perf.v
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s perf_tb -o $@ $^

$(PERF): test-perf%: build/perf_tb.vvp
	vvp -n $< +seed=$* > build/perf$*.txt; cat build/perf$*.txt; grep -q '; 0 wrong' build/perf$*.txt

build/stackcache_tb.vvp: ../stage4/stackcache_tb.v ../stage4/stackcache.v ../stage4/memaccess.v
	mkdir -p build
	iverilog -g2005 -DFLO64_SIM -s stackcache_tb -o $@ ../stage4/stackcache_tb.v ../stage4/stackcache.v ../stage4/memaccess.v

$(STACKS): test-stacks%: build/stackcache_tb.vvp
	vvp -n $< +seed=$* > build/stacks$*.txt; cat build/stacks$*.txt; grep -q '; 0 wrong' build/stacks$*.txt

build/%_tb.vvp: %_tb.v ../control.vh ../selectors.vh $(SRC)
	mkdir -p build
	iverilog -g2005 -DFLO64_SIM -I.. -s $*_tb -o $@ $*_tb.v $(SRC)

timing: timing/top.v timing/timing.tcl timing/timing.sdc ../control.vh ../selectors.vh $(SRC)
	mkdir -p build/timing_cpu
	cd build/timing_cpu && $(GW_SH) ../../timing/timing.tcl > log.txt 2>&1 || (tail -5 log.txt; false)
	$(PYTHON) ../stage3/timing/report.py build/timing_cpu

clean:
	rm -rf build
