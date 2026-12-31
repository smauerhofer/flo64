# version.py: build/flo64.vh (version.vh) for top.v: VERSION, the day in version.txt as hex digits, and the files of the boot
# RAM's program, of the fonts and of the palette (whole paths, as Gowin looks for them in a folder of its own).
# The day is not today's: another number is other logic, which Gowin places anew (computer.md, "The speed").
# To be changed with the hardware, then: make tries.
#   python version.py build/boot > build/flo64.vh
import os, sys

here = os.path.dirname(os.path.abspath(__file__)).replace("\\", "/")
print("`define VERSION 32'h%s" % open(here + "/version.txt").read().strip())
print('`define PALETTE "%s/display/palette.hex"' % os.path.dirname(here))
for bank in range(4):
    if bank < 2:
        print('`define INIT%d "%s%d.hex"' % (bank, os.path.abspath(sys.argv[1]).replace("\\", "/"), bank))
    print('`define FONT%d "%s/build/font%d.hex"' % (bank, here, bank))
