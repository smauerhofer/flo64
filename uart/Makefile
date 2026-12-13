# The serial port of the flo64 computer (flo32's uart.v), on the USB-C cable.
# Rename this file first: mv Makefile.txt Makefile
#   make size          synthesize it alone and count what it takes
#   make clean         throw away what the build made
#
# In the computer it goes behind io64.v and the I/O decoder (../computer/iodec.v).
# The test bench is not ported from flo32 yet: no simulation here.

BUILD ?= build

BLOCKS = uart.v fifo.v uart_rx.v uart_tx.v

# Without wide muxes: a fair count of LUTs, as in flo32's notes.
size: $(BLOCKS)
	yosys -p "read_verilog $^; synth_gowin -top uart -nowidelut; stat"

clean:
	rm -rf $(BUILD)

.PHONY: size clean
