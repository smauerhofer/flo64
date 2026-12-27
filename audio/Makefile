# The sound of the flo64 computer (audio.md).
#   make -j9 test      the test bench (Icarus Verilog): six runs with random accesses, two with whole banks, and the clock with Gowin's model of the PLL
# The HDMI side is tested in ../display (make sounds).
GW_SH ?= gw_sh
SEEDS := 1 2 3 4 5 6
WHOLE := 7 8

.PHONY: test pll $(SEEDS:%=test%) $(WHOLE:%=whole%)
test: $(SEEDS:%=test%) $(WHOLE:%=whole%) pll

$(SEEDS:%=test%): test%: build/sound_tb.vvp
	vvp -n $< +seed=$* +frames=6000 > build/sound$*.txt; cat build/sound$*.txt; grep -q ' 0 wrong' build/sound$*.txt

$(WHOLE:%=whole%): whole%: build/sound_tb.vvp
	vvp -n $< +seed=$* +full +frames=36000 > build/whole$*.txt; cat build/whole$*.txt; grep -q ' 0 wrong' build/whole$*.txt

build/sound_tb.vvp: sound_tb.v sound.v speaker.v ../uart/fifo.v
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s sound_tb -o $@ $^

pll: build/pll_tb.vvp
	vvp -n $< > build/pll.txt; cat build/pll.txt; grep -q ' 0 wrong' build/pll.txt

# Gowin's model stays in Gowin's folder: only what is needed is taken out of there for the build
build/pll_tb.vvp: pll_tb.v pll.v
	mkdir -p build
	awk '/^module (GSR|PLL) *\(/ {p = 1} p {print} /^endmodule/ {p = 0}' "$$(dirname "$$(command -v $(GW_SH))")/../simlib/gw5a/prim_sim.v" > build/parts.v
	iverilog -g2012 -s pll_tb -o $@ $^ build/parts.v 2> build/pll_tb.log || (cat build/pll_tb.log; false)
