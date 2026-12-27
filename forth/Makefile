# The FORTH kernel of the flo64 computer (forth.md).
#
#   make           build/forth.img, for the boot loader
#   make test      the whole computer boots the kernel with its tests (test.fs, tasktest.fs) from a card and types at its prompt (typed.txt), in
#                  simulation: Verilator and WSL, 1 minute to build it once, then about a minute
#                  Beside it 200 random programs, compiled and interpreted: SEED=2 for others
#   make bench     the ticks and instructions of small programs (bench.fs)
#   make send      build/forth.img to the boot loader over the serial port, then a terminal: PORT=COM4

PYTHON ?= python
PORT   ?= COM4
# which random programs
SEED   ?= 1
COMP   := ../computer
SOURCE := forth.s memmap.inc core.fs tasks.fs

.PHONY: all test bench send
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

# the simulated computer is built and run in ../computer, where its files are; three runs side by side
test: build/test.img build/tasktest.img build/fuzz.img
	$(PYTHON) test.py type
	$(MAKE) -C $(COMP) build/vl_forth/run
	$(MAKE) -C $(COMP) run-forth RUN=fuzz & $(MAKE) -C $(COMP) run-forth RUN=tasktest & $(MAKE) -C $(COMP) run-forth RUN=test; wait
	$(PYTHON) test.py check build/test.txt build/tasktest.txt build/fuzz.txt

bench: build/bench.img
	$(MAKE) -C $(COMP) run-forth RUN=bench
	grep result build/bench.txt

send: build/forth.img
	$(PYTHON) $(COMP)/send.py --port $(PORT) build/forth.img
