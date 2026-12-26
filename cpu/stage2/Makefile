# Stage 2 of the flo64 processor: decode, and with it all of stage 3 connected
# (../stage3/execute.v) and the checks of stage 4 (../stage4/check.v).
#
#   make -j4 test   random machine code through decode, execute and the checks; four runs
#                   side by side (SEEDS, COUNT). check_trace.py does the same instructions
#                   one after the other, as ../isa.md says, and compares. And the predecoder
#                   against the decoder, all opcodes, in eight parts.
#   make timing     size and speed on the chip (Gowin EDA's gw_sh); build/timing_pipe
#   make clean

PYTHON ?= python
GW_SH  ?= gw_sh
SEEDS  ?= 1 2 3 4
COUNT  ?= 40000
SRC    := decode.v predecode.v constants.v decoder.v sequencer.v regfile.v \
          $(addprefix ../stage3/,execute.v forward.v sread.v alu.v shifter.v count.v mul.v cond.v \
          flags.v stackregs.v limits.v status.v specials.v) $(addprefix ../fpu/,fpu.v divide.v) ../stage4/check.v

PARTS  := pre-0 pre-1 pre-2 pre-3 pre-4 pre-5 pre-6 pre-7

.PHONY: all test timing clean $(SEEDS:%=test-%) $(PARTS)
all: test
test: $(SEEDS:%=test-%) $(PARTS)

$(SEEDS:%=test-%): test-%: build/pipe_tb.vvp code.py check_trace.py ../stage3/alu_model.py ../fpu/fp_model.py
	$(PYTHON) code.py $* $(COUNT) > build/code$*.txt
	vvp -n build/pipe_tb.vvp +code=build/code$*.txt +trace=build/trace$*.txt +seed=$* > build/out$*.txt
	$(PYTHON) check_trace.py build/trace$*.txt build/out$*.txt

build/pipe_tb.vvp: pipe_tb.v ../control.vh ../selectors.vh $(SRC)
	mkdir -p build
	iverilog -g2005 -DFLO64_SIM -I.. -s pipe_tb -o $@ pipe_tb.v $(SRC)

# the predecoder against the decoder, 32 opcodes in each part
$(PARTS): pre-%: build/predecode_tb.vvp
	vvp -n $< +part=$* +count=3000 > build/pre$*.txt; head -3 build/pre$*.txt; grep -q ' 0 wrong' build/pre$*.txt

build/predecode_tb.vvp: predecode_tb.v predecode.v constants.v decoder.v ../control.vh ../selectors.vh ../stage3/alu.v
	mkdir -p build
	iverilog -g2005 -DFLO64_SIM -I.. -s predecode_tb -o $@ predecode_tb.v predecode.v constants.v decoder.v \
	    ../stage3/alu.v ../stage3/shifter.v ../stage3/count.v

timing: timing/pipe.v timing/timing.tcl timing/timing.sdc ../control.vh $(SRC)
	mkdir -p build/timing_pipe
	cd build/timing_pipe && $(GW_SH) ../../timing/timing.tcl > log.txt 2>&1 || (tail -5 log.txt; false)
	$(PYTHON) ../stage3/timing/report.py build/timing_pipe

clean:
	rm -rf build
