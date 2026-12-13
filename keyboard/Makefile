# The keyboard and the mouse of the flo64 computer (flo32's keyboard.v).
# Rename this file first: mv Makefile.txt Makefile
#   make size          synthesize the device alone and count what it takes
#   make clean         throw away what the build made
#
# In the computer, keyboard.v goes behind io64.v and the I/O decoder (at
# 0xFFFF_FFFF_FFFF_0600, irq line 10), with the pins kbd_rx (42) and kbd_tx (41).
# The test bench is not ported from flo32 yet: no simulation here.

BUILD  ?= build

BLOCKS = keyboard.v ../uart/uart_rx.v ../uart/uart_tx.v

# Without wide muxes: a fair count of LUTs, as in flo32's notes.
size: $(BLOCKS)
	yosys -p "read_verilog $^; synth_gowin -top keyboard -nowidelut; stat"

clean:
	rm -rf $(BUILD)

.PHONY: size clean
