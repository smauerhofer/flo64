# The floating-point unit and the divider of the flo64 processor.
#
#   make -j7 test   the model fp_model.py against this computer's own floats; fpu.v and divide.v against the
#                   model, six runs side by side (SEEDS, COUNT)

PYTHON ?= python
SEEDS  ?= 1 2 3 4 5 6
COUNT  ?= 40000

.PHONY: all test test-model $(SEEDS:%=test-%)
all: test
test: test-model $(SEEDS:%=test-%)

test-model: fp_model.py
	$(PYTHON) fp_model.py

$(SEEDS:%=test-%): test-%: build/fpu_tb.vvp fp_model.py
	$(PYTHON) fp_model.py $* $(COUNT) > build/tests$*.txt
	vvp -n $< +tests=build/tests$*.txt +seed=$* > build/out$*.txt; head -12 build/out$*.txt; grep -q ' 0 wrong' build/out$*.txt

build/fpu_tb.vvp: fpu_tb.v fpu.v divide.v
	mkdir -p build
	iverilog -g2005 -Wall -DFLO64_SIM -s fpu_tb -o $@ $^
