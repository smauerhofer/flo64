# Stage 2 of the flo64 processor: decode. flo32's stage 2, widened to 64 bits, with the
# register file in block RAM.
# Rename this file first: mv Makefile.txt Makefile
#   make size           what the whole stage takes (look for SDPX9: the register file
#                       in block RAM, 4 blocks)
#   make clean          throw away what the build made
#
# The test benches of flo32's stage 2 are not ported yet: no simulation here.
BUILD ?= build

BLOCKS = $(wildcard decode.v decoder.v regfile.v sequencer.v)

size: $(BLOCKS)
	yosys -p "read_verilog $^; synth_gowin -top decode -nowidelut; stat"

clean:
	rm -rf $(BUILD)

.PHONY: size clean
