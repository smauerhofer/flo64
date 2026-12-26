# The interrupt inputs of the flo64 computer (extint.md).
#   make -j4 test      the test bench (Icarus Verilog), with the interrupt controller for the edges: four runs

SEEDS := 1 2 3 4

.PHONY: test $(SEEDS:%=test%)
test: $(SEEDS:%=test%)

$(SEEDS:%=test%): test%: build/extint_tb.vvp
	vvp -n $< +seed=$* > build/extint$*.txt; cat build/extint$*.txt; grep -q ' 0 wrong' build/extint$*.txt

build/extint_tb.vvp: extint_tb.v extint.v ../cpu/irqc.v
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s extint_tb -o $@ $^
