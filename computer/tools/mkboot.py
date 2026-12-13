#!/usr/bin/env python3
# mkboot.py: the first program of the flo64 computer, a smoke test for the board,
# assembled by hand here until flo64's toolchain (flo64as, flo64ld) exists.
#
#   python tools/mkboot.py build/boot.hex
#
# It writes boot.hex for the block RAM (../cpu/stage4/bram.v): one 32-byte line per
# row, 64 hex digits, byte k of the line in bits 8k+7..8k (so the last byte of the
# line comes first in the row). The processor starts at the first byte after reset
# (0xFFFF_FFFF_F000_0000).
#
# What the program does:
#   1. writes "flo64" in white into the first five places of the screen's text
#      (0x780000, the video unit's text_base after reset; 32-bit character words:
#      code, font 0, paper 0, ink 15). The rest of the screen shows whatever the SDRAM
#      holds after power-up: nothing clears it.
#   2. sends "flo64\r\n" over the serial port (the USB-C cable, 115,200 baud) again and
#      again. A write to DATA waits while the send queue is full, so nothing is lost.
#
# The encodings are flo32's (flo32/cpu/isa.md), as flo64 keeps them (../../cpu/isa.md):
#   LIT24 n      C0 n0 n1 n2        T = n, sign-extended
#   LITH b       45 b               T[31:24] = b, T[63:32] = copies of bit 31
#   LIT8 n       40 n               T = n, sign-extended
#   MOV2 d, s    8C d s             d = s (byte 1 bit 7 = 0)
#   STRB d, a    85 (00<<6|d) a     the byte at a = d
#   STRW d, a    85 (10<<6|d) a     the word at a = d
#   ADDI2 r, n   8A (00<<6|r) n     r = r + n (8-bit signed)
#   JMPS off     43 off             PC = the next instruction + off
#   NOP          00
# Registers: r0 .. r31 = 0x00 .. 0x1F, T = 0x20, S = 0x21.
#
# The line rule (flo32): an instruction must not cross the end of a 32-byte line
# unless the bytes it puts into the next line are 0. Here every instruction that would
# cross is moved to the next line, with NOPs before it.

import sys

T = 0x20
R0, R1 = 0x00, 0x01

def lit24(n):  return [0xC0, n & 0xFF, (n >> 8) & 0xFF, (n >> 16) & 0xFF]
def lith(b):   return [0x45, b & 0xFF]
def lit8(n):   return [0x40, n & 0xFF]
def mov2(d, s): return [0x8C, d, s]
def strb(d, a): return [0x85, (0b00 << 6) | d, a]
def strw(d, a): return [0x85, (0b10 << 6) | d, a]
def addi2(r, n): return [0x8A, (0b00 << 6) | r, n & 0xFF]

code = []
labels = {}

def emit(instr):
    pos = len(code)
    room = 32 - (pos % 32)
    if len(instr) > room:                  # would cross the end of the line
        code.extend([0x00] * room)
    code.extend(instr)

def label(name):
    labels[name] = len(code)

def jmps(target):
    # JMPS is 2 bytes: place it first, then work out the offset from its end
    emit([0x43, 0x00])
    off = labels[target] - len(code)
    assert -128 <= off <= 127, off
    code[-1] = off & 0xFF

# ---- the program
emit(lit24(-0x10000))                      # T = 0xFFFF_FFFF_FFFF_0000: the serial port
emit(mov2(R0, T))                          # r0 = it
emit(lit24(0x780000))                      # T = the screen's text
emit(mov2(R1, T))                          # r1 = it
for ch in "flo64":
    emit(lit24(ord(ch)))                   # the character, font 0, paper 0
    emit(lith(0x0F))                       # ink 15
    emit(strw(T, R1))
    emit(addi2(R1, 4))
label("loop")
for ch in "flo64\r\n":
    emit(lit8(ord(ch)))
    emit(strb(T, R0))                      # DATA: send it (waits while the queue is full)
jmps("loop")

# ---- the file
while len(code) % 32:
    code.append(0x00)
with open(sys.argv[1] if len(sys.argv) > 1 else "boot.hex", "w") as f:
    for i in range(0, len(code), 32):
        line = code[i:i + 32]
        f.write("".join("%02X" % b for b in reversed(line)) + "\n")
print("boot.hex: %d bytes of code, %d lines" % (len(code), len(code) // 32))
