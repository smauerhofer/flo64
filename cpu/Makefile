# The flo64 processor: the five stages of the pipeline (stage1 .. stage5) and cpu.v.
# Rename this file first: mv Makefile.txt Makefile
#   make size           what the whole core takes on the chip (yosys, synth_gowin)
#   make size-memsys    what the memory system takes: bus, block RAM, cache, SDRAM
#   make clean          throw away what the build made
#
# The test benches are not ported from flo32 yet: no simulation here.
BUILD ?= build

CORE = cpu.v \
       stage1/fetch.v stage1/pc.v stage1/irq_sequence.v \
       stage2/decode.v stage2/decoder.v stage2/regfile.v stage2/sequencer.v \
       stage3/execute.v stage3/forward.v stage3/alu.v stage3/mul.v stage3/flags.v \
       stage3/cond.v stage3/stackregs.v stage3/scratch.v stage3/tmplh.v \
       stage4/memaccess.v stage5/writeback.v

MEMSYS = stage4/memsys.v stage4/membus.v stage4/bram.v ../cache/cache.v ../cache/sdram.v

# Without wide muxes: a fair count of LUTs, as in flo32's notes.
size: $(CORE)
	yosys -p "read_verilog $^; synth_gowin -top cpu -nowidelut; stat"

size-memsys: $(MEMSYS)
	yosys -p "read_verilog $^; synth_gowin -top memsys -nowidelut; stat"

clean:
	rm -rf $(BUILD)

.PHONY: size size-memsys clean
