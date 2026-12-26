# The serial ports of the flo64 computer (uart.md).
#   make -j2 test  the test benches (Icarus Verilog): one port, uart.v, and UART1 .. UART8, uarts.v
#   make clean

SRC := uart.v uart_rx.v uart_tx.v fifo.v

.PHONY: test test1 test8 clean
test: test1 test8

test1: build/uart_tb.vvp
	vvp -n $< > build/uart.txt; cat build/uart.txt; grep -q ' 0 wrong' build/uart.txt

build/uart_tb.vvp: uart_tb.v $(SRC)
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s uart_tb -o $@ $^

test8: build/uarts_tb.vvp
	vvp -n $< > build/uarts.txt; cat build/uarts.txt; grep -q ' 0 wrong' build/uarts.txt

build/uarts_tb.vvp: uarts_tb.v uarts.v $(SRC)
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s uarts_tb -o $@ $^

clean:
	rm -rf build
