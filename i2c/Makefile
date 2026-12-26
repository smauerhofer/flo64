# The I2C master of the flo64 computer (i2c.md).
#   make -j4 test      the test bench (Icarus Verilog): four runs with random transfers against two devices

SRC   := i2c.v ../uart/fifo.v
SEEDS := 1 2 3 4

.PHONY: test $(SEEDS:%=test%)
test: $(SEEDS:%=test%)

$(SEEDS:%=test%): test%: build/i2c_tb.vvp
	vvp -n $< +seed=$* > build/i2c$*.txt; cat build/i2c$*.txt; grep -q ' 0 wrong' build/i2c$*.txt

build/i2c_tb.vvp: i2c_tb.v i2c_model.v $(SRC)
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s i2c_tb -o $@ i2c_tb.v i2c_model.v $(SRC)
