# The video unit of flo64 (flo32's, with 32-byte units on the SDRAM side).
# Rename this file first: mv Makefile.txt Makefile
#   make size          synthesize the video unit alone (with its sprites, sprites.v)
#                      and count what it takes, with 4 fonts (FONT_BITS = 2)
#   make size-8fonts   the same with 8 fonts (FONT_BITS = 3, as flo32's computer)
#   make data          make palette.hex, fonts.hex and startfonts.hex again
#   make clean
#
# The test benches are not ported from flo32 yet: no simulation here.

BUILD ?= build

BLOCKS = video.v sprites.v

palette.hex: tools/make_palette.py
	python3 tools/make_palette.py $@

fonts.hex: font.hex tools/make_fonts.py
	python3 tools/make_fonts.py font.hex $@

startfonts.hex: font.hex font8x8_ext_latin.h tools/make_startfonts.py
	python3 tools/make_startfonts.py font.hex font8x8_ext_latin.h $@

data: palette.hex fonts.hex startfonts.hex

# Without wide muxes: a fair count of LUTs, as in flo32's notes.
size: $(BLOCKS)
	yosys -p "read_verilog $^; synth_gowin -top video -nowidelut; stat"

size-8fonts: $(BLOCKS)
	yosys -p "read_verilog $^; chparam -set FONT_BITS 3 -set FONT_FILE \"startfonts.hex\" video; synth_gowin -top video -nowidelut; stat"

clean:
	rm -rf $(BUILD)

.PHONY: size size-8fonts data clean
