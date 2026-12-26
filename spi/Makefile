# The SPI master of the flo64 computer (spi.md).
#   make -j4 test      the test bench (Icarus Verilog), four runs with random programs

SEEDS := 1 2 3 4

.PHONY: test $(SEEDS:%=test%)
test: $(SEEDS:%=test%)

$(SEEDS:%=test%): test%: build/spi_tb.vvp
	vvp -n $< +seed=$* > build/spi$*.txt; cat build/spi$*.txt; grep -q ' 0 wrong' build/spi$*.txt

build/spi_tb.vvp: spi_tb.v spi.v ../uart/fifo.v
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s spi_tb -o $@ $^
