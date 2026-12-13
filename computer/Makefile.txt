# The flo64 computer on the Tang Nano 20K.
# Rename this file first: mv Makefile.txt Makefile
#   make boot       the first program for the block RAM: build/boot.hex, made by
#                   tools/mkboot.py (a smoke test: "flo64" on the screen and over the
#                   serial port), until flo64's toolchain exists
#   make board      synthesize, place and route, pack: build/top.fs
#   make flash      send it to the board (into its SRAM: gone after power-off)
#   make burn       write it into the board's flash (stays)
#   make size       synthesize the whole computer only and count what it takes
#   make size-hdmi  the HDMI encoder with the sound in it (hdmi.v, tmds.v)
#   make size-io64  the bridge from the 64-bit I/O port to the 32-bit devices
#   make size-iodec the I/O decoder with the interrupt controller
#   make clean      throw away what the build made
#
# Everything is built in build/, where the memory files (boot.hex, startfonts4.hex,
# palette.hex) are put next to what reads them. No simulation here.

BUILD   ?= build
DEVICE   = GW2AR-LV18QN88C8/I7
FAMILY   = GW2A-18C
FREQ     = 42
PYTHON  ?= python

CPU = ../cpu/cpu.v \
      ../cpu/stage1/fetch.v ../cpu/stage1/pc.v ../cpu/stage1/irq_sequence.v \
      ../cpu/stage2/decode.v ../cpu/stage2/decoder.v ../cpu/stage2/regfile.v \
      ../cpu/stage2/sequencer.v \
      ../cpu/stage3/execute.v ../cpu/stage3/forward.v ../cpu/stage3/alu.v \
      ../cpu/stage3/mul.v ../cpu/stage3/flags.v ../cpu/stage3/cond.v \
      ../cpu/stage3/stackregs.v ../cpu/stage3/scratch.v ../cpu/stage3/tmplh.v \
      ../cpu/stage4/memaccess.v ../cpu/stage5/writeback.v
MEM = ../cpu/stage4/memsys.v ../cpu/stage4/membus.v ../cpu/stage4/bram.v \
      ../cache/cache.v ../cache/sdram.v
DEV = io64.v iodec.v irqc.v ../uart/uart.v ../uart/uart_rx.v ../uart/uart_tx.v \
      ../uart/fifo.v ../sdcard/sdcard.v ../audio/audio.v ../keyboard/keyboard.v \
      ../timer/timer.v ../rtc/i2c.v ../extint/extint.v \
      ../display/video.v ../display/sprites.v raster.v tmds.v hdmi.v \
      ../net/eth.v ../net/rmii_rx.v ../net/rmii_tx.v ../net/crc32.v
COMPUTER = computer.v $(CPU) $(MEM) $(DEV)
BOARD    = top.v pll.v serializer.v $(COMPUTER)
# fonts.hex: video.v's default FONT_FILE; yosys reads it before computer.v's
# parameter replaces it, so it must be there too
DATA     = $(BUILD)/boot.hex $(BUILD)/startfonts4.hex $(BUILD)/palette.hex $(BUILD)/fonts.hex

all: board

# ---------------------------------------------------------------- the memory files
boot: $(BUILD)/boot.hex

$(BUILD)/boot.hex: tools/mkboot.py
	mkdir -p $(BUILD)
	$(PYTHON) tools/mkboot.py $@

# the first 4 fonts of startfonts.hex (512 words each): Latin-1, PETSCII, PETSCII
# text, the book's
$(BUILD)/startfonts4.hex: ../display/startfonts.hex
	mkdir -p $(BUILD)
	head -n 2048 $< > $@

$(BUILD)/palette.hex: ../display/palette.hex
	mkdir -p $(BUILD)
	cp $< $@

$(BUILD)/fonts.hex: ../display/fonts.hex
	mkdir -p $(BUILD)
	cp $< $@

# ---------------------------------------------------------------- the board
board: $(BUILD)/top.fs

# -nowidelut: no MUX2_LUT5 .. LUT8 (flo32, 2026-12-03: with them the placer found no
# legal placement near full).
$(BUILD)/top.json: $(BOARD) $(DATA)
	cd $(BUILD) && yosys -q -l synth.log -p "read_verilog $(addprefix ../,$(BOARD)); \
		synth_gowin -top top -nowidelut -json top.json; tee -o stat.txt stat"

$(BUILD)/top_pnr.json: $(BUILD)/top.json top.cst
	nextpnr-himbaechel --json $< --write $@ --device $(DEVICE) \
		--vopt family=$(FAMILY) --vopt cst=top.cst --freq $(FREQ) \
		2>&1 | tee $(BUILD)/pnr.log | grep -E "Max frequency|ERROR|Device utilisation" -A0

$(BUILD)/top.fs: $(BUILD)/top_pnr.json
	gowin_pack -d $(FAMILY) --mspi_as_gpio -o $@ $<

flash: $(BUILD)/top.fs
	openFPGALoader -b tangnano20k $<

burn: $(BUILD)/top.fs
	openFPGALoader -b tangnano20k -f $<

# what the whole computer takes, synthesized only (no place and route)
size: $(BUILD)/top.json
	tail -n 60 $(BUILD)/stat.txt

# ---------------------------------------------------------------- parts
size-hdmi: hdmi.v tmds.v
	yosys -p "read_verilog $^; synth_gowin -top hdmi -nowidelut; stat"

size-io64: io64.v
	yosys -p "read_verilog $^; synth_gowin -top io64 -nowidelut; stat"

size-iodec: iodec.v irqc.v
	yosys -p "read_verilog $^; synth_gowin -top iodec -nowidelut; stat"

clean:
	rm -rf $(BUILD)

.PHONY: all boot board flash burn size size-hdmi size-io64 size-iodec clean
.PRECIOUS: $(BUILD)/%.json
