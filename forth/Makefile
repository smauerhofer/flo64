# The FORTH kernel of the flo64 computer (forth.md).
#
#   make           build/forth.img, for the boot loader
#   make test      the whole computer boots the kernel with its tests (test.fs, tasktest.fs, cardtest.fs, loadtest.fs, screentest.fs, filetest.fs, roomtest.fs, dirtest.fs, asmtest.fs, edittest.fs, pairtest.fs, floattest.fs, gfxtest.fs, soundtest.fs, playtest.fs, mousetest.fs, devtest.fs, nettest.fs, inettest.fs, pictest.fs) from a card and types at its prompt (typed.txt,
#                  cardtyped.txt, screentyped.txt, roomtyped.txt, gfxtyped.txt, mousetyped.txt, pictyped.txt), in simulation: Verilator and WSL, 1 minute to build it once, then about 28 minutes
#                  Beside it 200 random programs, compiled and interpreted: SEED=2 for others; and every instruction of asm.fs against ../computer/asm.py; and the floats against exact results
#   make bench     the ticks and instructions of small programs (bench.fs)
#   make send      build/forth.img to the boot loader over the serial port, then a terminal: PORT=COM4
#   make install   the same terminal; type INSTALL: build/forth.img goes onto the card, from where it starts then
#   make blocks FB=demo.fb FIRST=1024      source blocks for the card; type 1024 RECEIVE
#   make system    source/file.fb, the directories, for the range SYSTEM; type 512 RECEIVE. COLD loads it then at every start
#   make netblocks FB=demo.fb FIRST=1024 BOARD=192.168.1.50   the same over the network (net.md); type 1024 NET-RECEIVE first
#   make netinstall BOARD=192.168.1.50     build/forth.img over the network; type NET-INSTALL first
#   make inettest  only the tests of names, time, files and TCP (inettest.fs), in simulation
#   make jpegtest  only the tests of the JPEG pictures (pictest.fs), in simulation: 7 minutes
#   make file FILE=song.mp3                any file for the directories; type 0 RECEIVE-FILE song.mp3
#   make card      a new card in one go (card.py, apps.md): the bitstream into the FPGA, then the kernel, the fonts, the directories and all apps
#                  over the serial port onto the card, IN PLACE OF ALL THAT IS ON IT. Nothing to type on the board. KEEP=1: the card's other blocks stay;
#                  PRESS=1: no bitstream, press S1 when asked; BURN=1: the bitstream into the flash, too; SLIDES=0: without the slideshows' letters
#                  and photos; YES=1: it does not ask first. It never builds a bitstream
#   make cardcheck its tests, without a board; make cardcheck-sim: with the real kernel in simulation
#   make slides    the slideshows' letters and photos, build/entris.fnt, grenchen.fnt, grenchen.pic (apps.md)
#   make apps      the games, pwm and Scheme in simulation (apps.md), APPS=shows the demo and the slideshows, APPS=lcars the GUI, APPS=ledit its editor: below 30 minutes each; APPS="invaders chess" for some

PYTHON ?= python
PORT   ?= COM4
# which random programs
SEED   ?= 1
# make blocks: the file, its first block on the card
FB     ?= demo.fb
FIRST  ?= 1024
# make file: the file
FILE   ?= song.mp3
COMP   := ../computer
SOURCE := forth.s memmap.inc core.fs tasks.fs wordlists.fs asm.fs float.fs perf.fs editor.fs screen.fs graphics.fs sound.fs keyboard.fs mouse.fs blocks.fs devices.fs picture.fs net.fs inet.fs

.PHONY: all test bench send install blocks system file slides apps card cardcheck cardcheck-sim netblocks netinstall inettest jpegtest
all: build/forth.img

build/forth.img: $(SOURCE) $(COMP)/asm.py $(COMP)/image.py
	mkdir -p build
	$(PYTHON) $(COMP)/asm.py forth.s build/forth --image

TESTS := $(SOURCE) tester.fs $(COMP)/asm.py $(COMP)/image.py

build/test.img: $(TESTS) test.fs
	mkdir -p build
	$(PYTHON) $(COMP)/asm.py forth.s build/test --image -D TEST

build/tasktest.img: $(TESTS) tasktest.fs
	mkdir -p build
	: > build/tasktest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/tasktest --image -D TEST -D TASKTEST

build/fuzz.img: $(TESTS) test.py
	mkdir -p build
	$(PYTHON) test.py fuzz 200 $(SEED)
	: > build/fuzz.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/fuzz --image -D TEST -D FUZZ

build/bench.img: $(TESTS) bench.fs
	mkdir -p build
	: > build/bench.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/bench --image -D TEST -D BENCH

# the card and the blocks: blocks.py puts a small app on the card of the simulation, which also has a bad block
build/demo.blk: loaddemo.fb blocks.py
	mkdir -p build
	$(PYTHON) blocks.py loaddemo.fb -o $@

build/cardtest.img: $(TESTS) cardtest.fs build/demo.blk
	$(PYTHON) $(COMP)/asm.py forth.s build/cardtest --image -D TEST -D CARDTEST

build/loadtest.img: $(TESTS) loadtest.fs build/demo.blk
	: > build/loadtest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/loadtest --image -D TEST -D LOADTEST

# the screen and the keyboard; the bench keeps a picture
build/screentest.img: $(TESTS) screentest.fs
	mkdir -p build
	$(PYTHON) $(COMP)/asm.py forth.s build/screentest --image -D TEST -D SCREENTEST

# the directories
build/file.blk: source/file.fb blocks.py
	mkdir -p build
	$(PYTHON) blocks.py source/file.fb -o $@

build/filetest.img: $(TESTS) filetest.fs build/file.blk
	: > build/filetest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/filetest --image -D TEST -D FILETEST

build/roomtest.img: $(TESTS) roomtest.fs build/file.blk
	$(PYTHON) $(COMP)/asm.py forth.s build/roomtest --image -D TEST -D ROOMTEST

build/dirtest.img: $(TESTS) dirtest.fs build/file.blk
	: > build/dirtest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/dirtest --image -D TEST -D DIRTEST

# the assembler
build/asmtest.img: $(TESTS) asmtest.fs test.py
	mkdir -p build
	$(PYTHON) test.py asm
	: > build/asmtest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/asmtest --image -D TEST -D ASMTEST

# the editor
build/edittest.img: $(TESTS) edittester.fs edittest.fs
	mkdir -p build
	: > build/edittest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/edittest --image -D TEST -D EDITTEST

build/pairtest.img: $(TESTS) edittester.fs pairtest.fs
	mkdir -p build
	$(PYTHON) $(COMP)/asm.py forth.s build/pairtest --image -D TEST -D PAIRTEST

# the floats and PERF
build/funccheck.fs: test.py
	mkdir -p build
	$(PYTHON) test.py float

build/floattest.img: $(TESTS) floattest.fs build/funccheck.fs
	: > build/floattest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/floattest --image -D TEST -D FLOATTEST

build/functest.img: $(TESTS) build/funccheck.fs
	: > build/functest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/functest --image -D TEST -D FUNCTEST

# the graphics; the bench keeps a picture
build/gfxtest.img: $(TESTS) gfxtest.fs
	mkdir -p build
	$(PYTHON) $(COMP)/asm.py forth.s build/gfxtest --image -D TEST -D GFXTEST

# the sound; the bench keeps all samples
build/sound.blk: build/file.blk test.py
	$(PYTHON) test.py sound

build/soundtest.img: $(TESTS) soundtest.fs
	mkdir -p build
	: > build/soundtest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/soundtest --image -D TEST -D SOUNDTEST

build/playtest.img: $(TESTS) playtest.fs build/sound.blk
	: > build/playtest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/playtest --image -D TEST -D PLAYTEST

# the mouse, and the editor with it
build/mousetest.img: $(TESTS) edittester.fs mousetest.fs
	mkdir -p build
	$(PYTHON) $(COMP)/asm.py forth.s build/mousetest --image -D TEST -D MOUSETEST

# the serial ports, SPI, I2C, the timers, the interrupt inputs, the clock; forth_tb.v has what is connected to them
build/devtest.img: $(TESTS) devtest.fs
	mkdir -p build
	: > build/devtest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/devtest --image -D TEST -D DEVTEST

# the network: the module sends back what goes out, so the computer talks to itself; test.py makes some frames and reads all that went out
build/netframes.fs build/inetframes.fs: test.py netsend.py
	mkdir -p build
	$(PYTHON) test.py net

build/nettest.img: $(TESTS) nettest.fs build/netframes.fs
	: > build/nettest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/nettest --image -D TEST -D NETTEST

# names, the time, files from the PC, TCP
build/inettest.img: $(TESTS) inettest.fs build/inetframes.fs
	: > build/inettest.bin
	$(PYTHON) $(COMP)/asm.py forth.s build/inettest --image -D TEST -D INETTEST

# JPEG pictures; the files on the card and what they must give come from test.py (Pillow) and the decoder's model. The bench keeps a picture
build/pictures.blk build/picsums.fs: test.py build/file.blk ../picture/jpegmodel.c
	$(MAKE) -C ../picture build/jpegmodel
	$(PYTHON) test.py pictures

build/pictest.img: $(TESTS) pictest.fs build/picsums.fs build/pictures.blk
	$(PYTHON) $(COMP)/asm.py forth.s build/pictest --image -D TEST -D PICTEST

# the simulated computer is built and run in ../computer, where its files are: 22 runs, SIDE of them at a time (the computer has 8 cores;
# with all at once each is too slow for the limit of 15 minutes), the long ones first
SIDE ?= 9
RUNS := pictest playtest inettest test pairtest mousetest devtest nettest floattest gfxtest roomtest dirtest edittest cardtest filetest soundtest loadtest screentest fuzz asmtest tasktest functest
OF   := ../forth/build
run-cardtest: PLUS = +blocks=$(OF)/demo.blk +bad=7000
run-loadtest: PLUS = +blocks=$(OF)/demo.blk
run-screentest: PLUS = +picture=$(OF)/picture.hex
run-gfxtest: PLUS = +picture=$(OF)/gfxpic.hex
run-filetest run-roomtest run-dirtest: PLUS = +blocks=$(OF)/file.blk
run-pictest: PLUS = +blocks=$(OF)/pictures.blk +picture=$(OF)/picshown.hex +long=1600
run-soundtest: PLUS = +sound=$(OF)/heard.txt
run-nettest: PLUS = +net +frames=$(OF)/frames.txt
run-pictest run-inettest run-test run-pairtest run-playtest: export LIMIT = 1300
run-inettest: PLUS = +net +frames=$(OF)/iframes.txt
run-playtest: PLUS = +blocks=$(OF)/sound.blk +sound=$(OF)/played.txt
.PHONY: run-all $(addprefix run-,$(RUNS))
run-all: $(addprefix run-,$(RUNS))
$(addprefix run-,$(RUNS)): run-%:
	$(MAKE) -C $(COMP) run-forth RUN=$* PLUS="$(PLUS)"

test: $(patsubst %,build/%.img,$(RUNS))
	$(PYTHON) test.py type
	$(MAKE) -C $(COMP) build/vl_forth/run build/boot1.hex build/font0.hex
	$(MAKE) -j$(SIDE) run-all
	$(PYTHON) test.py check build/test.txt build/tasktest.txt build/fuzz.txt build/cardtest.txt build/loadtest.txt build/screentest.txt build/picture.hex build/filetest.txt build/roomtest.txt build/dirtest.txt build/asmtest.txt build/edittest.txt build/pairtest.txt build/floattest.txt build/functest.txt build/gfxtest.txt build/gfxpic.hex build/soundtest.txt build/heard.txt build/playtest.txt build/played.txt build/mousetest.txt build/devtest.txt build/nettest.txt build/frames.txt build/inettest.txt build/iframes.txt build/pictest.txt build/picshown.hex
	$(PYTHON) netsendcheck.py

inettest: build/inettest.img
	$(MAKE) -C $(COMP) build/vl_forth/run build/boot1.hex build/font0.hex
	$(MAKE) run-inettest
	$(PYTHON) test.py inet
	$(PYTHON) netsendcheck.py

jpegtest: build/pictest.img
	$(PYTHON) test.py type
	$(MAKE) -C $(COMP) build/vl_forth/run build/boot1.hex build/font0.hex
	$(MAKE) run-pictest
	$(PYTHON) test.py jpeg

bench: build/bench.img
	$(MAKE) -C $(COMP) run-forth RUN=bench
	grep result build/bench.txt

send install: build/forth.img
	$(PYTHON) $(COMP)/send.py --port $(PORT) build/forth.img

# over the network; the board waits already and has shown its address
netinstall: build/forth.img
	$(PYTHON) netsend.py $(if $(BOARD),$(BOARD),$(error BOARD=address is missing: the board shows it)) build/forth.img

netblocks:
	mkdir -p build
	$(PYTHON) blocks.py --first $(FIRST) $(FB) -o build/net.blk
	$(PYTHON) netsend.py $(if $(BOARD),$(BOARD),$(error BOARD=address is missing: the board shows it)) build/net.blk

# a new card: each file and its block, as in apps.md
VOLUME ?= flo64
CARD   := build/fonts.bin:256 source/file.fb:512 source/demo.fb:1024 source/flo32.fb:1080 source/invaders.fb:1100 source/climb.fb:1200 \
          source/chess.fb:1300 source/firefly.fb:1400 source/lander.fb:1500 source/brickfall.fb:1600 source/defense.fb:1700 source/swarm.fb:1800 \
          source/pwm.fb:1900 source/scheme.fb:5000 source/lcars.fb:10000 source/ledit.fb:11000 source/entris.fb:20000 source/grenchen.fb:21000
SHOWS  := build/entris.fnt:20100 build/grenchen.fnt:21100 build/grenchen.pic:21200
SLIDE  := $(if $(filter 0,$(SLIDES)),,1)

build/fonts.bin: ../display/fonts.py ../display/fonts.hex
	mkdir -p build
	$(PYTHON) $^ $@

card: build/forth.img build/fonts.bin $(if $(SLIDE),slides)
	$(PYTHON) card.py --port $(PORT) --volume $(VOLUME) $(if $(filter 1,$(KEEP)),--keep) $(if $(filter 1,$(PRESS)),--press) \
	    $(if $(filter 1,$(BURN)),--burn) $(if $(filter 1,$(YES)),--yes) $(CARD) $(if $(SLIDE),$(SHOWS))

cardcheck: build/fonts.bin
	$(PYTHON) cardcheck.py

cardcheck-sim: build/forth.img
	$(MAKE) -C $(COMP) build/vl_forthlive/run
	$(PYTHON) cardcheck.py sim

blocks:
	mkdir -p build
	$(PYTHON) blocks.py --first $(FIRST) $(FB) -o build/blocks.blk
	$(PYTHON) $(COMP)/send.py --port $(PORT) build/blocks.blk

system:
	mkdir -p build
	$(PYTHON) blocks.py --first 512 source/file.fb -o build/system.blk
	$(PYTHON) $(COMP)/send.py --port $(PORT) build/system.blk

file:
	$(PYTHON) $(COMP)/send.py --port $(PORT) $(FILE)

# the apps in simulation: pictures in build/app_NAME_n.png
APPS ?=
apps: build/forth.img build/entris.fnt
	$(MAKE) -C $(COMP) build/vl_forth/run build/boot1.hex build/font0.hex
	$(PYTHON) apptest.py $(APPS)
build/entris.fnt:
	$(MAKE) slides

# the slideshows' letters and photos (apps.md); needs Pillow
slides:
	mkdir -p build
	$(PYTHON) tools/entris_font.py source/entris.fb build/entris.fnt
	$(PYTHON) tools/entris_font.py --block 21100 source/grenchen.fb build/grenchen.fnt
	$(PYTHON) tools/grenchen_pics.py build/grenchen.pic
