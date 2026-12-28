# The FORTH kernel of the flo64 computer (forth.md).
#
#   make           build/forth.img, for the boot loader
#   make test      the whole computer boots the kernel with its tests (test.fs, tasktest.fs, cardtest.fs, loadtest.fs, screentest.fs, filetest.fs, roomtest.fs, dirtest.fs, asmtest.fs, edittest.fs, pairtest.fs, floattest.fs, gfxtest.fs) from a card and types at its prompt (typed.txt,
#                  cardtyped.txt, screentyped.txt, roomtyped.txt, gfxtyped.txt), in simulation: Verilator and WSL, 1 minute to build it once, then 6 to 9 minutes
#                  Beside it 200 random programs, compiled and interpreted: SEED=2 for others; and every instruction of asm.fs against ../computer/asm.py; and the floats against exact results
#   make bench     the ticks and instructions of small programs (bench.fs)
#   make send      build/forth.img to the boot loader over the serial port, then a terminal: PORT=COM4
#   make install   the same terminal; type INSTALL: build/forth.img goes onto the card, from where it starts then
#   make blocks FB=demo.fb FIRST=1024      source blocks for the card; type 1024 RECEIVE
#   make system    source/file.fb, the directories, for the range SYSTEM; type 512 RECEIVE. COLD loads it then at every start
#   make file FILE=song.mp3                any file for the directories; type 0 RECEIVE-FILE song.mp3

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
SOURCE := forth.s memmap.inc core.fs tasks.fs wordlists.fs asm.fs float.fs perf.fs editor.fs screen.fs graphics.fs keyboard.fs blocks.fs

.PHONY: all test bench send install blocks system file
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

# the simulated computer is built and run in ../computer, where its files are; fifteen runs side by side
test: build/test.img build/tasktest.img build/fuzz.img build/cardtest.img build/loadtest.img build/screentest.img build/filetest.img build/roomtest.img build/dirtest.img build/asmtest.img build/edittest.img build/pairtest.img build/floattest.img build/functest.img build/gfxtest.img
	$(PYTHON) test.py type
	$(MAKE) -C $(COMP) build/vl_forth/run build/boot3.hex build/font0.hex
	$(MAKE) -C $(COMP) run-forth RUN=fuzz & $(MAKE) -C $(COMP) run-forth RUN=tasktest & $(MAKE) -C $(COMP) run-forth RUN=cardtest PLUS="+blocks=../forth/build/demo.blk +bad=7000" & $(MAKE) -C $(COMP) run-forth RUN=loadtest PLUS=+blocks=../forth/build/demo.blk & $(MAKE) -C $(COMP) run-forth RUN=screentest PLUS=+picture=../forth/build/picture.hex & $(MAKE) -C $(COMP) run-forth RUN=filetest PLUS=+blocks=../forth/build/file.blk & $(MAKE) -C $(COMP) run-forth RUN=roomtest PLUS=+blocks=../forth/build/file.blk & $(MAKE) -C $(COMP) run-forth RUN=dirtest PLUS=+blocks=../forth/build/file.blk & $(MAKE) -C $(COMP) run-forth RUN=asmtest & $(MAKE) -C $(COMP) run-forth RUN=edittest & $(MAKE) -C $(COMP) run-forth RUN=pairtest & $(MAKE) -C $(COMP) run-forth RUN=floattest & $(MAKE) -C $(COMP) run-forth RUN=functest & $(MAKE) -C $(COMP) run-forth RUN=gfxtest PLUS=+picture=../forth/build/gfxpic.hex & $(MAKE) -C $(COMP) run-forth RUN=test; wait
	$(PYTHON) test.py check build/test.txt build/tasktest.txt build/fuzz.txt build/cardtest.txt build/loadtest.txt build/screentest.txt build/picture.hex build/filetest.txt build/roomtest.txt build/dirtest.txt build/asmtest.txt build/edittest.txt build/pairtest.txt build/floattest.txt build/functest.txt build/gfxtest.txt build/gfxpic.hex

bench: build/bench.img
	$(MAKE) -C $(COMP) run-forth RUN=bench
	grep result build/bench.txt

send install: build/forth.img
	$(PYTHON) $(COMP)/send.py --port $(PORT) build/forth.img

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
