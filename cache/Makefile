# The caches of the flo64 computer (cache.md).
#
#   make -j8 test   random accesses on the DDR3's model, eight runs side by side (SEEDS, COUNT); half a minute
#   make speed      how many ticks an access takes, on the model

SEEDS  ?= 1 2 3 4 5 6 7 8
COUNT  ?= 200000
SRC    := cache.v dcache.v icache.v ram.v ../ddr3/ddr3.v ../ddr3/model.v

.PHONY: all test speed $(SEEDS:%=test-%)
all: test
test: $(SEEDS:%=test-%)

$(SEEDS:%=test-%): test-%: build/cache_tb.vvp
	vvp -n $< +seed=$* +count=$(COUNT) > build/out$*.txt; grep "wrong\|WRONG" build/out$*.txt; grep -q ' 0 wrong' build/out$*.txt

speed: build/speed_tb.vvp
	vvp -n $<

build/%_tb.vvp: %_tb.v $(SRC)
	mkdir -p build
	iverilog -g2005 -DFLO64_SIM -s $*_tb -o $@ $^
