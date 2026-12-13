# Stage 3 of the flo64 processor: execute. flo32's stage 3, widened to 64 bits.
# Rename this file first: mv Makefile.txt Makefile
#   make size           what the ALU takes on the chip (and that MUL uses the
#                       on-chip multipliers: four MULT36X36)
#   make size-execute   what the whole stage takes
#   make clean          throw away what the build made
#
# The test benches of flo32's stage 3 are not ported yet: no simulation here.
BUILD ?= build

# The building blocks of this stage.
BLOCKS = $(wildcard stackregs.v forward.v scratch.v alu.v mul.v flags.v cond.v tmplh.v execute.v)

# What the chip makes of the ALU (without wide muxes: a fair count of LUTs). yosys
# knows the Gowin cells (MULT36X36 too) by itself: no extra cell library is read.
size: alu.v mul.v
	yosys -p "read_verilog $^; synth_gowin -top alu -nowidelut; stat"

size-execute: $(BLOCKS)
	yosys -p "read_verilog $^; synth_gowin -top execute -nowidelut; stat"

clean:
	rm -rf $(BUILD)

.PHONY: size size-execute clean
