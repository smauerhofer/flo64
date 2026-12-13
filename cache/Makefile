# The cache of flo64 (32-byte lines) and the SDRAM controller (bursts of 8).
# Rename this file first: mv Makefile.txt Makefile
#   make size          synthesize the cache alone and count what it takes
#   make clean
#
# There is no circuit for the board here: the cache goes there inside the computer.
# The test bench is not ported from flo32 yet: no simulation here.

BUILD ?= build

BLOCKS = cache.v sdram.v

# Without wide muxes: a fair count of LUTs, as in flo32's notes.
size: $(BLOCKS)
	yosys -p "read_verilog $^; synth_gowin -top cache -nowidelut; stat"

clean:
	rm -rf $(BUILD)

.PHONY: size clean
