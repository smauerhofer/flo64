# The flo64 computer (computer.md): the processor, its memory and UART0 on the Tang Console 138K.
#
#   make test      the computer runs test.s in simulation: with Verilator and WSL (../display/verilate.sh), 1 minute to build, 10 s to run
#   make test-icarus  the same with Icarus Verilog, which knows undefined values; it is ended after 29 minutes
#   make test-boot the boot loader (boot.s, boot.md) in simulation: 38 cards, flashes and serial ports (Verilator, too);
#                  one alone, after that: python boot_test.py card
#   make test-asm  the assembler asm.py against bytes worked out by hand, and flo32's word lists, 1 second
#   make screen    the test program's screen as a picture, build/screen.png
#   make hello     build/hello.img, a small program for the boot loader
#   make board     the bitstream (Gowin EDA's gw_sh, about 15 minutes): build/flo64.fs with the
#                  boot loader; PROG=test: build/flo64_test.fs with the test program. An error
#                  if it is slower than the board's 50 MHz. Then:
#   make tries     looks for a faster area of the chip, six tries side by side (30 minutes, 13 GB)
#   make load      the bitstream into the FPGA's SRAM (openFPGALoader; gone at power off); PROG=test: the other one
#   make burn      the bitstream into the board's flash, where it stays: loaded at every power on. PROG=test: the other one
#   make burn-image  IMAGE, or build/hello.img, into the flash at $60_0000, where the boot loader looks after the card
#   make send      build/hello.img to the boot loader over the serial port, then a terminal: PORT=COM4 IMAGE=file

PYTHON   ?= python
GW_SH    ?= gw_sh
LOADER   ?= openFPGALoader
CABLE    ?= ft2232
PORT     ?= COM4
# the program in the boot RAM: the boot loader, or PROG=test, the test program (then all names below begin with flo64_test)
PROG     ?= boot
NAME     := $(if $(filter boot,$(PROG)),flo64,flo64_$(PROG))
CPU      := ../cpu
SRC      := computer.v board.v memregs.v $(addprefix ../cache/,cache.v dcache.v icache.v ram.v) ../ddr3/ddr3.v ../ddr3/share.v \
            ../uart/uart.v ../uart/uarts.v ../uart/uart_rx.v ../uart/uart_tx.v ../uart/fifo.v ../timer/timer.v ../spi/spi.v ../keyboard/keyboard.v ../i2c/i2c.v ../extint/extint.v ../audio/sound.v ../audio/speaker.v \
            $(addprefix ../audio/,mp3.v mp3stream.v mp3filter.v) \
            $(addprefix ../picture/,jpeg.v jpegstream.v transform.v pixels.v jpegwrite.v) \
            $(addprefix ../net/,eth.v rmii_rx.v rmii_tx.v crc32.v) \
            $(addprefix ../display/,video.v text.v gfx.v sprites.v copper.v mix.v videofetch.v vram.v raster.v blitter.v blitwalk.v blitdraw.v blitport.v) \
            $(CPU)/cpu.v $(CPU)/perf.v $(CPU)/irqc.v $(CPU)/bus.v $(CPU)/stage1/fetch.v \
            $(addprefix $(CPU)/stage2/,decode.v predecode.v constants.v decoder.v sequencer.v regfile.v) \
            $(addprefix $(CPU)/stage3/,execute.v forward.v sread.v alu.v shifter.v count.v mul.v cond.v \
            flags.v stackregs.v limits.v status.v specials.v) $(CPU)/fpu/fpu.v $(CPU)/fpu/divide.v \
            $(addprefix $(CPU)/stage4/,check.v memaccess.v stackcache.v bootram.v)
# in the simulation, for Gowin's DDR3 controller and pll.v, and the microSD card:
MODEL    := ../ddr3/model.v ../spi/sd_model.v ../spi/flash_model.v ../i2c/i2c_model.v
# and for the picture's clocks and the HDMI's pins
MODEL    += ../display/model.v ../audio/model.v ../net/phy_model.v
PINS     := $(addprefix ../display/,clocks.v hdmi.v packets.v tmds.v) ../audio/pll.v
FONTS    := build/font0.hex
# a run in WSL, 15 minutes at most
# seconds for one run
LIMIT    ?= 900
VRUN     := MSYS_NO_PATHCONV=1 wsl -- timeout $(LIMIT)
BITFILE  := build/$(NAME).fs

.PHONY: all test test-asm test-icarus screen test-nocard test-boot run-forth hello board tries load burn burn-image send
all: board

# the program: the boot RAM's two banks
build/%1.hex: %.s asm.py image.py
	mkdir -p build
	$(PYTHON) asm.py $*.s build/$*

# the MP3 decoder's tables, build/mp3_*.hex: here for the simulation; Gowin EDA looks for them beside the source, in ../audio/build
build/mp3_num.hex: ../audio/mp3tables.py
	mkdir -p build
	$(PYTHON) $<

../audio/build/mp3_num.hex: ../audio/mp3tables.py
	cd ../audio && $(PYTHON) mp3tables.py

$(FONTS): | build/mp3_num.hex
$(FONTS): ../display/fonts.py ../display/fonts.hex
	mkdir -p build
	$(PYTHON) $^ build

build/test0.hex build/test1.hex: test.mp3 test.jpg

# a program for the boot loader
build/%.img: %.s asm.py image.py
	mkdir -p build
	$(PYTHON) asm.py $*.s build/$* --image

hello: build/hello.img

test-asm:
	mkdir -p build
	$(PYTHON) asm_test.py

test: build/vl_computer/run build/test1.hex $(FONTS)
	$(VRUN) build/vl_computer/run > build/computer.txt; cat build/computer.txt; grep -q ' 0 wrong' build/computer.txt

test-icarus: build/computer_tb.vvp build/test1.hex $(FONTS)
	timeout 1740 vvp -n $< > build/icarus.txt; cat build/icarus.txt; grep -q ' 0 wrong' build/icarus.txt

build/vl_computer/run: computer_tb.v $(CPU)/control.vh $(CPU)/selectors.vh $(SRC) $(MODEL)
	mkdir -p build
	sh ../display/verilate.sh build computer $(filter %.v,$^)

build/vl_boot/run: boot_tb.v $(CPU)/control.vh $(CPU)/selectors.vh $(SRC) $(MODEL)
	mkdir -p build
	sh ../display/verilate.sh build boot $(filter %.v,$^)

# what the test program puts on the screen, as build/screen.png
screen: build/vl_computer/run build/test1.hex $(FONTS)
	$(VRUN) build/vl_computer/run +dump > build/screen.txt
	$(PYTHON) ../display/picture.py build/screen.hex build/screen.png 3

# the same without a card in the slot
test-nocard: build/vl_computer/run build/test1.hex $(FONTS)
	$(VRUN) build/vl_computer/run +nocard > build/nocard.txt; cat build/nocard.txt; grep -q 'no card' build/nocard.txt && grep -q ' 0 wrong' build/nocard.txt

build/computer_tb.vvp: computer_tb.v $(CPU)/control.vh $(CPU)/selectors.vh $(SRC) $(MODEL)
	mkdir -p build
	iverilog -g2005 -DFLO64_SIM -I$(CPU) -s computer_tb -o $@ computer_tb.v $(SRC) $(MODEL)

# the FORTH kernel (../forth/Makefile): RUN=test or bench
RUN      ?= test
build/vl_forth/run: ../forth/forth_tb.v $(CPU)/control.vh $(CPU)/selectors.vh $(SRC) $(MODEL)
	mkdir -p build
	sh ../display/verilate.sh build forth $(filter %.v,$^)

# the same, for a program on the PC that talks with it (../forth/cardcheck.py)
build/vl_forthlive/run: ../forth/forth_tb.v ../forth/live.cpp $(CPU)/control.vh $(CPU)/selectors.vh $(SRC) $(MODEL)
	mkdir -p build
	sh ../display/verilate.sh build forthlive $(filter %.v,$^) ../../../forth/live.cpp

run-forth: build/vl_forth/run $(FONTS) build/boot1.hex
	$(VRUN) build/vl_forth/run +card=../forth/build/$(RUN).img +type=../forth/build/$(RUN).bin $(PLUS) > ../forth/build/$(RUN).txt || true

test-boot: build/vl_boot/run $(FONTS) build/boot1.hex build/hello.img boot_test.py
	$(PYTHON) boot_test.py

board: $(BITFILE)

# version.py writes version.vh for top.v: VERSION, and where the program's files are
$(BITFILE): top.v top.cst ../ddr3/pll.v ../ddr3/ddr3.cst ../ddr3/top.sdc $(wildcard ../ddr3/ip/*.v) build.tcl place.py version.py version.txt build/$(PROG)1.hex $(CPU)/control.vh $(CPU)/selectors.vh $(SRC) $(PINS) $(FONTS) ../audio/build/mp3_num.hex ../display/palette.hex
	$(PYTHON) version.py build/$(PROG) > build/$(NAME).vh
	$(PYTHON) place.py board $(GW_SH) $(NAME) top.v $(SRC) $(PINS) ../ddr3/pll.v

tries: build/$(PROG)1.hex $(FONTS) ../audio/build/mp3_num.hex
	$(PYTHON) version.py build/$(PROG) > build/$(NAME).vh
	$(PYTHON) place.py tries $(GW_SH) $(NAME) top.v $(SRC) $(PINS) ../ddr3/pll.v

load: $(BITFILE)
	$(LOADER) -c $(CABLE) $(BITFILE)

IMAGE    ?= build/hello.img
# the flash is written only here, never by the computer; FLBASE in boot.s
burn: $(BITFILE)
	$(LOADER) -c $(CABLE) -f --external-flash --verify $(BITFILE)

burn-image: $(IMAGE)
	$(PYTHON) image.py --info $(IMAGE)
	$(LOADER) -c $(CABLE) -f --external-flash --verify -o 0x600000 --file-type bin $(IMAGE)

send: $(IMAGE)
	$(PYTHON) send.py --port $(PORT) $(IMAGE)
