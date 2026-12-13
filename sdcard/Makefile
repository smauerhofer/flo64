# The microSD card of the flo64 computer, in SPI mode (flo32's sdcard.v).
# Rename this file first: mv Makefile.txt Makefile
#   make size          synthesize it alone and count what it takes
#   make clean         throw away what the build made
#
# In the computer, sdcard.v goes behind io64.v and the I/O decoder (the card at
# 0xFFFF_FFFF_FFFF_0B00, the SPI flash at 0xFFFF_FFFF_FFFF_0500), with the pins from
# sdcard.cst. The test bench is not ported from flo32 yet (sd_model.v is its model of
# a card): no simulation here.

BUILD ?= build

BLOCKS = sdcard.v

# Without wide muxes: a fair count of LUTs, as in flo32's notes.
size: $(BLOCKS)
	yosys -p "read_verilog $^; synth_gowin -top sdcard -nowidelut; stat"

clean:
	rm -rf $(BUILD)

.PHONY: size clean
