# version.py: build/flo64.vh (version.vh) for top.v: VERSION, the day in version.txt as hex digits, and the four files of
# the boot RAM's program (whole paths, as Gowin looks for them in a folder of its own).
# The day is not today's: another number is other logic, which Gowin places anew (computer.md, "The speed").
# To be changed with the hardware, then: make tries.
#   python version.py build/boot > build/flo64.vh
import os, sys

print("`define VERSION 32'h%s" % open(os.path.dirname(os.path.abspath(__file__)) + "/version.txt").read().strip())
for bank in range(4):
    print('`define INIT%d "%s%d.hex"' % (bank, os.path.abspath(sys.argv[1]).replace("\\", "/"), bank))
