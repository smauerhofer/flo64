# The keyboard and the mouse of the flo64 computer (keyboard.md).
#   make -j5 test      the test bench (Icarus Verilog): four runs with random frames and accesses, the module's clock
#                      0, 2 % slow and 2 % fast, and a short one at 115,200 baud

SRC := keyboard.v ../uart/uart_rx.v ../uart/uart_tx.v
RUNS := 1 2 3 4 5
P1 :=
P2 := -Pkeyboard_tb.SLOW=1020
P3 := -Pkeyboard_tb.SLOW=980
P4 :=
P5 := -Pkeyboard_tb.BAUD=115200 -Pkeyboard_tb.TIMEOUT=50000 -Pkeyboard_tb.KEEP=100000
N1 := 700
N2 := 700
N3 := 700
N4 := 700
N5 := 15

.PHONY: test $(RUNS:%=test%)
test: $(RUNS:%=test%)

$(RUNS:%=test%): test%: build/keyboard%.vvp
	vvp -n $< +seed=$* +n=$(N$*) > build/keyboard$*.txt; cat build/keyboard$*.txt; grep -q ' 0 wrong' build/keyboard$*.txt

build/keyboard%.vvp: keyboard_tb.v $(SRC)
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale $(P$*) -s keyboard_tb -o $@ keyboard_tb.v $(SRC)
