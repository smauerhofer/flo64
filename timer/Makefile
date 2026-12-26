# The timers of the flo64 computer (timer.md).
#   make -j4 test      the test bench (Icarus Verilog), four runs with random accesses

SEEDS := 1 2 3 4

.PHONY: test $(SEEDS:%=test%)
test: $(SEEDS:%=test%)

$(SEEDS:%=test%): test%: build/timer_tb.vvp
	vvp -n $< +seed=$* > build/timer$*.txt; cat build/timer$*.txt; grep -q ' 0 wrong' build/timer$*.txt

build/timer_tb.vvp: timer_tb.v timer.v
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s timer_tb -o $@ $^
