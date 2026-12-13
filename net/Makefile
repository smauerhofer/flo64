# Ethernet for the flo64 computer (flo32's eth.v, 2 receive slots).
# Rename this file first: mv Makefile.txt Makefile
#   make size          synthesize the device alone and count what it takes
#   make clean         throw away what the build made
#
# In the computer, eth.v goes behind io64.v and the I/O decoder (registers at
# 0xFFFF_FFFF_FFFF_0800, windows at 0xFFFF_FFFF_FFFF_1000, irq line 4).
# No test bench: no simulation here.

BUILD  ?= build

BLOCKS = eth.v rmii_rx.v rmii_tx.v crc32.v

# Without wide muxes: a fair count of LUTs, as in flo32's notes.
size: $(BLOCKS)
	yosys -p "read_verilog $^; synth_gowin -top eth -nowidelut; stat"

clean:
	rm -rf $(BUILD)

.PHONY: size clean
