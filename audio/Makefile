# The sound of the flo64 computer (flo32's audio.v).
# Rename this file first: mv Makefile.txt Makefile
#   make size          synthesize the sound alone and count what it takes
#   make clean
#
# In the computer, audio.v goes behind io64.v and the I/O decoder (at
# 0xFFFF_FFFF_FFFF_0300), with the pins of flo32's ../computer/top.cst.
# The test bench is not ported from flo32 yet: no simulation here.

BUILD ?= build

BLOCKS = audio.v

size: $(BLOCKS)
	yosys -p "read_verilog $^; synth_gowin -top audio -nowidelut; stat"

clean:
	rm -rf $(BUILD)

.PHONY: size clean
