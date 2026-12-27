# The FORTH kernel of the flo64 computer (forth.md).
#
#   make           build/forth.img, for the boot loader
#   make test      the whole computer boots the kernel with its tests (test.fs) from a card and types at its prompt (typed.txt), in
#                  simulation: Verilator and WSL, 1 minute to build it once, then about a minute
#   make send      build/forth.img to the boot loader over the serial port, then a terminal: PORT=COM4

PYTHON ?= python
PORT   ?= COM4
COMP   := ../computer
SOURCE := forth.s memmap.inc core.fs

.PHONY: all test send
all: build/forth.img

build/forth.img: $(SOURCE) $(COMP)/asm.py $(COMP)/image.py
	mkdir -p build
	$(PYTHON) $(COMP)/asm.py forth.s build/forth --image

build/test.img: $(SOURCE) test.fs $(COMP)/asm.py $(COMP)/image.py
	mkdir -p build
	$(PYTHON) $(COMP)/asm.py forth.s build/test --image -D TEST

# the simulated computer is built and run in ../computer, where its files are
test: build/test.img
	$(PYTHON) test.py type
	$(MAKE) -C $(COMP) run-forth
	$(PYTHON) test.py check build/forth.txt

send: build/forth.img
	$(PYTHON) $(COMP)/send.py --port $(PORT) build/forth.img
