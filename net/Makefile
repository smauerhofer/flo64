# Ethernet of the flo64 computer (net.md).
#   make -j8 test      the test bench (Icarus Verilog): six runs at 100 Mbit/s, two at 10
FAST := 1 2 3 4 5 6
SLOW := 7 8

.PHONY: test $(FAST:%=fast%) $(SLOW:%=slow%)
test: $(FAST:%=fast%) $(SLOW:%=slow%)

$(FAST:%=fast%): fast%: build/eth_tb.vvp
	vvp -n $< +seed=$* +frames=150 > build/fast$*.txt; cat build/fast$*.txt; grep -q ' 0 wrong' build/fast$*.txt

$(SLOW:%=slow%): slow%: build/eth_tb.vvp
	vvp -n $< +seed=$* +ten=1 +frames=60 > build/slow$*.txt; cat build/slow$*.txt; grep -q ' 0 wrong' build/slow$*.txt

build/eth_tb.vvp: eth_tb.v eth.v rmii_rx.v rmii_tx.v crc32.v
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s eth_tb -o $@ $^
