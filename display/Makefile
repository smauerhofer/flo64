# The video unit of the flo64 computer (video.md): its tests, and a test picture for the HDMI output alone.
#
#   make -j9 test  the five modes, whole frames and at the pins (Icarus Verilog, with Gowin's models of the PLL and the serializer),
#                  and the video unit with the DDR3 behind it: whole frames of text, graphics and sprites with registers at random
#                  (a screen as a picture: make screen in ../computer). For the video unit Verilator, and WSL with g++: verilate.sh;
#                  two of its runs also with Icarus Verilog, which knows undefined values
#   make -j2 blits the blitter alone (blitter.md), with the DDR3 behind it: commands at random, compared byte by byte; a minute (in make test, too)
#   make speed     how fast the blitter is, on the DDR3's model
#   make picture   one frame of mode MODE as build/mode0.png .. (make picture MODE=3)
#   make board     the test's bitstream (Gowin EDA's gw_sh): build/board/impl/pnr/hdmitest.fs
#   make load      the bitstream into the FPGA's SRAM (openFPGALoader; gone at power off)

GW_SH    ?= gw_sh
LOADER   ?= openFPGALoader
CABLE    ?= ft2232
MODE     ?= 0
BITFILE  := build/board/impl/pnr/hdmitest.fs
SRC      := hdmitest.v clocks.v raster.v pattern.v tmds.v hdmi.v packets.v ../uart/uart_tx.v
MODES    := 0 1 2 3 4
UNIT     := video.v text.v gfx.v sprites.v copper.v mix.v videofetch.v vram.v raster.v
MODEL    := model.v ../ddr3/ddr3.v ../ddr3/model.v
# mode-scale-seed-frames-lines (of the last frame), l: LATE, too; s: a slower DDR3; seed 0: a full screen without empty space, 32 sprites of 64 x 64 on every line
VIDEOS   := 0-0-3-1-480 0-1-1-2-480 0-1-2-2-480 0-3-4-2-480 1-1-7-1-600 1-0-31-2-600 2-2-6-1-768 2-0-32-1-768 3-1-5-1-720 3-2-21-1-720 3-0-22-1-720 \
            3-0-0-1-450 4-0-0-1-400 4-0-33-1-1080 4-1-34-1-1080 4-0-35-1-540 4-1-37-1-540 1-0-38-1-600
SMALLS   := $(shell for s in $$(seq 100 159); do echo 3-$$((s % 4))-$$s-4-96l; done; for s in $$(seq 200 219); do echo 0-$$((s % 4))-$$s-4-96; done; for s in $$(seq 300 319); do echo 3-$$((s % 4))-$$s-4-96s; done)
SMALL    := 11 12
BLITTER  := blitter_tb.v blitter.v blitwalk.v blitdraw.v blitport.v ../ddr3/ddr3.v ../ddr3/model.v
# seed-batches-slow: a slower DDR3 in two of three
BLITS    := $(shell for s in $$(seq 1 240); do echo $$s-100-$$((s % 3 * 8)); done)
# one operation alone, a command a batch: 4 runs of each of the 10
BLITS1   := $(shell for s in $$(seq 0 39); do echo $$((s + 2001))-300-$$((s % 3 * 8))-$$((s % 10)); done)

.PHONY: all test blits speed picture board load $(MODES:%=frame%) $(MODES:%=pins%) sounds tmds videos smalls $(SMALL:%=small%)
all: board

test: tmds $(MODES:%=frame%) $(MODES:%=pins%) sounds videos smalls $(SMALL:%=small%) blits

tmds: tmds_tb.v tmds.v
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s tmds_tb -o build/tmds_tb.vvp $^
	vvp -n build/tmds_tb.vvp > build/tmds.txt; cat build/tmds.txt; grep -q ' 0 wrong' build/tmds.txt

$(MODES:%=frame%): frame%: build/frame_tb.vvp
	vvp -n $< +mode=$* > build/frame$*.txt; cat build/frame$*.txt; grep -q ' 0 wrong' build/frame$*.txt

$(MODES:%=pins%): pins%: build/pins_tb.vvp
	vvp -n $< +mode=$* > build/pins$*.txt; cat build/pins$*.txt; grep -q ' 0 wrong' build/pins$*.txt

# HDMI with the sound in it, read as a monitor does it
sounds: build/vl_hdmi/run
	sh verilate.sh run hdmi $(MODES)

build/vl_hdmi/run: hdmi_tb.v hdmi.v packets.v tmds.v raster.v verilate.sh
	sh verilate.sh build hdmi $(filter %.v,$^)

build/frame_tb.vvp: frame_tb.v raster.v pattern.v
	mkdir -p build
	iverilog -g2005 -Wall -Wno-timescale -s frame_tb -o $@ $^

# Gowin's models stay in Gowin's folder: only what is needed is taken out of there for the build
build/parts.v:
	mkdir -p build
	awk '/^module (GSR|PLL|CLKDIV|OSER10|ELVDS_OBUF) *\(/ {p = 1} p {print} /^endmodule/ {p = 0}' \
	    "$$(dirname "$$(command -v $(GW_SH))")/../simlib/gw5a/prim_sim.v" > $@
	grep -q OSER10 $@

build/pins_tb.vvp: pins_tb.v $(SRC) build/parts.v
	iverilog -g2012 -s pins_tb -o $@ $^ 2> build/pins_tb.log || (cat build/pins_tb.log; false)

build/font0.hex: fonts.py fonts.hex
	mkdir -p build
	python fonts.py fonts.hex build

build/vl_full/run: video_tb.v $(UNIT) $(MODEL) verilate.sh
	sh verilate.sh build full $(filter %.v,$^)

build/vl_small/run: video_tb.v $(UNIT) $(MODEL) verilate.sh
	sh verilate.sh build small $(filter-out raster.v,$(filter %.v,$^))

videos: build/vl_full/run build/font0.hex palette.hex
	sh verilate.sh run full $(VIDEOS)

smalls: build/vl_small/run build/font0.hex palette.hex
	sh verilate.sh run small $(SMALLS)

build/small_tb.vvp: video_tb.v $(UNIT) $(MODEL) build/font0.hex palette.hex
	iverilog -g2005 -DFLO64_SIM -DSMALL -s video_tb -o $@ $(filter-out raster.v,$(filter %.v,$^))

$(SMALL:%=small%): small%: build/small_tb.vvp
	vvp -n $< +mode=0 +scale=$$(($* % 4)) +seed=$* +frames=1 > build/small$*.txt; cat build/small$*.txt; grep -q '; 0 wrong' build/small$*.txt

build/vl_blit/run: $(BLITTER) verilate.sh
	sh verilate.sh build blit $(filter %.v,$^)

blits: build/vl_blit/run build/blit_tb.vvp
	sh verilate.sh run blit $(BLITS) $(BLITS1)
	vvp -n build/blit_tb.vvp +seed=1000 +batches=5 > build/blit_i.txt; cat build/blit_i.txt; grep -q '; 0 wrong' build/blit_i.txt

build/blit_tb.vvp: $(BLITTER)
	mkdir -p build
	iverilog -g2005 -DFLO64_SIM -s blitter_tb -o $@ $^

speed: build/blit_tb.vvp
	vvp -n $< +speed | grep pixels

picture: build/frame_tb.vvp
	vvp -n $< +mode=$(MODE) +dump=build/mode$(MODE).hex > build/picture.txt; cat build/picture.txt
	python picture.py build/mode$(MODE).hex build/mode$(MODE).png $(MODE)

board: $(BITFILE)

$(BITFILE): $(SRC) hdmitest.cst hdmitest.sdc build.tcl
	mkdir -p build/board
	cd build/board && $(GW_SH) ../../build.tcl > log.txt 2>&1 || (grep ERROR log.txt; false)
	grep -A6 "Max Frequency Summary" build/board/impl/pnr/hdmitest.tr

load: $(BITFILE)
	$(LOADER) -c $(CABLE) $(BITFILE)
