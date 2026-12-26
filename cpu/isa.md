# flo64: the instruction set

flo32's instruction set (`../../flo32/cpu/isa.md`) at 64 bits, with the changes decided
in `../docs/plan.md`. Nothing is built yet. This file says what every instruction does;
how the pipeline does it (stages, forwarding, ticks) is in `cpu.md`.

A **cell** is 64 bits (8 bytes), a **word** 32 bits, a **halfword** 16 bits. Memory is
little-endian.

## What is new against flo32

| | flo32 | flo64 |
|---|---|---|
| registers, stacks, ALU | 32 bits | 64 bits |
| a stack push or pop, INCW, DECW | 4 bytes | 8 bytes |
| addresses | 32 bits | 32 bits, zero-extended to 64 |
| code line | 16 bytes | 32 bytes |
| jump within the line | CJMPL (0x41) | CJMPL0, CJMPL1 (0x4E, 0x4F) |
| far jump, far call | | JMPM, JSRM (0xCB, 0xCA) |
| long constants | LIT24 + LITH | LIT + LITX24 (0xC7) |
| constant shifts, rotates | SHI (0x47) | 0x58 and 0x59, with ASLI, ROCLI, ROCRI |
| V after a logic operation | bit 30 | 0 |
| shifts by a register | LSL LSR ASR ROL ROR | also ASL, ROCL, ROCR |
| loads and stores | 8, 16, 32 bits | 8, 16, 32, 64 bits; LDR3's constant offset in units of the size |
| stack caches | | SCF (0x4D) flushes them |
| vector table | 256 x 4 bytes | 256 x 8 bytes; exceptions 1 .. 63, devices 64 .. 127 |
| exceptions | 1, 4, 8 .. 13 | also 2, 3, 5, 6, 7, 14, 16 .. 20; EADDR |
| division | DIVS only, a bit a step | also DIV, MOD, DIVMOD: 0x5B, 0xB7, 0xF6 |
| floating point | | 64-bit floats in the normal registers: 0x5A, 0xB0 .. 0xB6, 0xF0 .. 0xF5 (`fpu.md`) |
| an interrupt's return address | bit 31 = the I flag | ST in bits 44..32; RTI for every handler |
| nested interrupts | the controller's ISR and EOI | LEVEL in ST, no EOI |

## Format

An instruction is 1 to 4 bytes, little-endian: the first byte is the one at the PC. It
is the opcode byte, and its bits 7..6 give the length:

| bits 7..6 | length | opcode bytes |
|---|---|---|
| 00 | 1 byte | 0x00 .. 0x3F |
| 01 | 2 bytes | 0x40 .. 0x7F |
| 10 | 3 bytes | 0x80 .. 0xBF |
| 11 | 4 bytes | 0xC0 .. 0xFF |

The usual layout, for instructions with registers:

    byte 0   the opcode
    byte 1   opx (7..6)   the destination register (5..0)
    byte 2   0   (7..6)   source register 1 (5..0)
    byte 3   0   (7..6)   source register 2 (5..0)

opx are more opcode bits. An instruction with a constant uses its bytes as given with
it. An opcode that is not in the table below is **undefined** and raises exception 1. A
defined opcode whose other bits ask for something that does not exist (a free opx, a
free register number, a bit that must be 0) does nothing.

### The line rule

Code is read in lines of 32 bytes, and an instruction ends at the end of its line at the
latest:

- bytes it would take from past the 32-byte boundary are not fetched: they read as 0;
- the next instruction then begins at the boundary.

      next = PC + length               if PC[4:0] + length <= 32
      next = {PC[31:5] + 1, 00000}     otherwise

"The next instruction" means this `next` everywhere below: what an offset is counted
from, the return address, the PC as an operand.

    offset 30:  80 05       LIT16 5: its byte 2 (0) is cut off; T = 5
    next line:  10 ...      offset 0: the next instruction (ADD)

So an instruction may be cut off when its missing bytes are 0; any other one that does
not fit is moved to the next line: the assembler puts a SKIP in front of it and fills
the rest of the line with 0.

## Registers

A register is named with 6 bits: bit 5 = 0 for r0 .. r31, 1 for a special register.

| selector | register | bits | what |
|---|---|---|---|
| 0x00 .. 0x1F | r0 .. r31 | 64 | general registers |
| 0x20 | T | 64 | the top of the parameter stack |
| 0x21 | S | 64 | its second entry |
| 0x22 | R | 64 | the top of the return stack |
| 0x23 | L | 64 | the Lisp allocation pointer (else free to use) |
| 0x24 | EADDR | 64 | read only: the address that failed (exceptions 2, 3, 7, 14) |
| 0x25 | FST | 13 | the float status: flags and enables (`fpu.md`) |
| 0x26 | FP | 32 | the frame pointer |
| 0x27 | PC | 32 | read: the next instruction; written: a jump |
| 0x28 | TMPL | 64 | the low half for DIVS, MULS |
| 0x29 | TMPH | 64 | scratch |
| 0x2A | ST | 13 | the status register |
| 0x2B | HLIM | 32 | the heap limit of CONS |
| 0x2C | VEC | 32 | the vector table; bits 10..0 are 0 |
| 0x2D | LSP | 32 | the Lisp stack's pointer |
| 0x2E, 0x2F | LSPL, LSPH | 32 | its limits |
| 0x30 | PSP | 32 | the parameter stack's pointer |
| 0x32 | RSP | 32 | the return stack's pointer |
| 0x34, 0x35 | PSPL, PSPH | 32 | PSP's limits |
| 0x36, 0x37 | RSPL, RSPH | 32 | RSP's limits |
| 0x38, 0x3A | iPSP, iRSP | 32 | the interrupts' stack pointers |
| 0x3C .. 0x3F | iPSPL, iPSPH, iRSPL, iRSPH | 32 | their limits |
| 0x31, 0x33, 0x39, 0x3B | | | free |

- r0 .. r31, T, S, R and L are the **register file**. All others are **outside the
  register file** (in execute, as in flo32), with these rules:
  - at most **one source** of an instruction may be outside the register file (the
    destination may be any); PC does not count;
  - the shifts and rotates by a register, MIN2 .. MAXU3, ABS, CLZ, PCNT, SET2 and SETB2
    take only the register file.

  The assembler gives an error; in the processor such an instruction does nothing.
- **The registers of 32 bits hold addresses** (ST has 13 bits, see below). A write takes
  bits 31..0 and drops the rest; a read gives them zero-extended. The flags of an
  instruction that writes one come from the whole 64-bit result, before the upper half is
  dropped.
- With I = 1 (in a device's interrupt) bit 3 of the selectors 0x30 .. 0x3F is inverted:
  PSP then is the interrupts' PSP, and iPSP the program's.

### The status register ST

    bit 0 C    bit 1 Z    bit 2 N    bit 3 V
    bit 4 E    bit 5 I    bits 12..6 LEVEL          (read only)
    bits 63..13: read as 0

C, Z, N, V are the flags. E = 1 lets the devices interrupt; I = 1 says that a device's
handler runs, on the interrupts' stacks. **LEVEL** says how urgent that handler is: 64 - k
for interrupt k (0, the most urgent, is level 64), 0 when none runs; so I = 1 is
LEVEL != 0. An instruction that writes ST sets the four flags from bits 3..0, and that
write wins over the flags of the instruction's own operation. E is changed only by CLRE,
SETE, RTI, POPF and a device's interrupt; I and LEVEL only by a device's interrupt and
RTI. Every interrupt and exception saves ST in the upper half of the return address.

    MOVR T, ST      ; T = ST
    MOVI2 ST, 0     ; clear all four flags

### The flags

- **C** is the carry out of bit 63. In a subtraction, as on the 6502, C = 1 means **no
  borrow**.
- **Z** = 1: the result is 0. **N** = bit 63 of the result.
- **V** = signed overflow. The logic operations (AND, OR, XOR, INV and their register
  forms) set **V = 0** (flo32: bit 30 of the result) and leave C unchanged. So the signed
  conditions compare their result with 0: `AND`, then `CBR GT` jumps if it is > 0.

After a compare of a with b (a - b): unsigned a >= b is C = 1, a = b is Z = 1, signed
a < b is N != V.

### The stacks

The parameter stack has its top two entries in T and S, the return stack its top entry
in R; the rest is in memory. The Lisp stack is all in memory. All grow down, and a
pointer points to the **next free cell**:

    push x:   the cell at SP = x,  SP = SP - 8
    pop:      SP = SP + 8,  the cell at SP

A stack pointer is a multiple of 8. The upper cells of each stack are in its stack cache
(`../docs/plan.md`, "Stack caches"); every load and store sees them, so programs need not
know, but for one rule: **a stack's area begins at a multiple of 32** (its lowest address;
the upper end may be at any multiple of 8). A push into a new line does not read the line,
so other data in the same line below the stack would be lost. Cells below a stack pointer do
not keep their values.

In the descriptions, "push S" means onto the parameter stack in memory, "pop S" a pop
into S; "push R" and "pop R" the same on the return stack.

## The opcodes

| opcode | bytes | mnemonic | operation | flags |
|---|---|---|---|---|
| 0x00 | 1 | NOP | nothing | |
| 0x01 | 1 | RET | PC = R, pop R | |
| 0x02 | 1 | DUP | push S, S = T | |
| 0x03 | 1 | DROP | T = S, pop S | |
| 0x04 | 1 | SWAP | exchange S and T | |
| 0x05 | 1 | OVER | push S, exchange S and T | |
| 0x06 | 1 | DIP | push S; S and T stay | |
| 0x07 | 1 | NIP | pop S; T stays | |
| 0x08 | 1 | TUCK | push T; S and T stay | |
| 0x09 | 1 | DRIP | pop into T; S stays | |
| 0x0A | 1 | PUSH | push R, R = T | |
| 0x0B | 1 | POP | T = R, pop R | |
| 0x0C | 1 | PUSHS | push R, R = S | |
| 0x0D | 1 | POPS | S = R, pop R | |
| 0x0E | 1 | ROT | ( a b c -- b c a ) | |
| 0x0F | 1 | DROT | ( a b c -- c a b ), Forth's -ROT | |
| 0x10 | 1 | ADD | T = S + T, pop S | C Z N V |
| 0x11 | 1 | ADC | T = S + T + C, pop S | C Z N V |
| 0x12 | 1 | SUB | T = S - T, pop S | C Z N V |
| 0x13 | 1 | SBC | T = S - T - (1 - C), pop S | C Z N V |
| 0x14 | 1 | CSUB | T = T - S if that needs no borrow, else T stays | C Z N V |
| 0x15 | 1 | DIVS | one step of a 128 / 64 division | C |
| 0x16 | 1 | MUL | {S, T} = S * T, unsigned, 128 bits | Z N |
| 0x17 | 1 | SMUL | {S, T} = S * T, signed, 128 bits | Z N |
| 0x18 | 1 | AND | T = S & T, pop S | Z N V |
| 0x19 | 1 | OR | T = S \| T, pop S | Z N V |
| 0x1A | 1 | XOR | T = S ^ T, pop S | Z N V |
| 0x1B | 1 | INV | T = ~T | Z N V |
| 0x1C | 1 | NEG | T = 0 - T | C Z N V |
| 0x1D | 1 | MULS | one step of a 64 x 64 multiply | |
| 0x1E | 1 | CMP | the flags of S - T | C Z N V |
| 0x1F | 1 | EXEC | exchange R and PC: PC = R, R = the next instruction | |
| 0x20 | 1 | ASL | T shifted left by 1, bit 63 stays | C Z N V |
| 0x21 | 1 | ASR | T shifted right by 1, bit 63 stays | C Z N V |
| 0x22 | 1 | LSL | T shifted left by 1, 0 in | C Z N V |
| 0x23 | 1 | LSR | T shifted right by 1, 0 in | C Z N V |
| 0x24 | 1 | ROL | T rotated left by 1 | C Z N V |
| 0x25 | 1 | ROR | T rotated right by 1 | C Z N V |
| 0x26 | 1 | ROLC | {C, T} rotated left by 1 | C Z N V |
| 0x27 | 1 | RORC | {C, T} rotated right by 1 | C Z N V |
| 0x28 | 1 | INC | T = T + 1 | C Z N V |
| 0x29 | 1 | DEC | T = T - 1 | C Z N V |
| 0x2A | 1 | INCW | T = T + 8 (the next cell) | C Z N V |
| 0x2B | 1 | DECW | T = T - 8 | C Z N V |
| 0x2C | 1 | CAR | T = the cell at T - 1 | |
| 0x2D | 1 | CDR | T = the cell at T + 7 | |
| 0x2E | 1 | RPLACA | the cell at T - 1 = S | |
| 0x2F | 1 | RPLACD | the cell at T + 7 = S | |
| 0x30 | 1 | LEAVE | RSP = FP, FP = R, pop R: drops ENTER's frame | |
| 0x31 | 1 | CONS | ( car cdr -- cell ), a new cons cell at L | |
| 0x32 | 1 | TADD | ADD; V also when S or T is not a fixnum | C Z N V |
| 0x33 | 1 | TSUB | SUB; V also when S or T is not a fixnum | C Z N V |
| 0x34 | 1 | LPUSH | push T onto the Lisp stack, then DROP | |
| 0x35 | 1 | LPOP | DUP, then pop the Lisp stack into T | |
| 0x36 | 1 | RTI | the end of a handler: PC = R[31:0], ST = R[44:32], pop R | C Z N V |
| 0x37 | 1 | WAIT | wait until a device asks for an interrupt | |
| 0x38 | 1 | PUSHF | push R, R = ST | |
| 0x39 | 1 | POPF | the flags and E = R, pop R | C Z N V |
| 0x3A | 1 | RDUP | push R; R stays | |
| 0x3B | 1 | RDROP | pop R | |
| 0x3C | 1 | SKIP | go on at the start of the next line | |
| 0x40 | 2 | LIT8 | T = a signed 8-bit constant | |
| 0x42 | 2 | JSRS | call, 8-bit offset | |
| 0x43 | 2 | JMPS | jump, 8-bit offset | |
| 0x44 | 2 | INCR, DECR, INCWR, DECWR | register + 1, - 1, + 8, - 8 | C Z N V |
| 0x46 | 2 | ENTER | make a stack frame of n cells, n 8 bits | |
| 0x48 | 2 | UNEXT | the loop on R, within the line | |
| 0x49 | 2 | INTR | call through vector n | |
| 0x4A | 2 | EXC | exception n | |
| 0x4B | 2 | SET, SETB | T = a condition as a value | |
| 0x4C | 2 | MOVR | T to a register, or a register to T | |
| 0x4D | 2 | SCF | flush the stack caches of a mask | |
| 0x4E | 2 | CJMPL0 | conditional jump to offset 0 .. 15 of the line | |
| 0x4F | 2 | CJMPL1 | conditional jump to offset 16 .. 31 of the line | |
| 0x50 | 2 | ADDR | T and a register: + | C Z N V |
| 0x51 | 2 | ADCR | + with C | C Z N V |
| 0x52 | 2 | SUBR | - | C Z N V |
| 0x53 | 2 | SBCR | - with borrow | C Z N V |
| 0x54 | 2 | ANDR | & | Z N V |
| 0x55 | 2 | ORR | \| | Z N V |
| 0x56 | 2 | XORR | ^ | Z N V |
| 0x57 | 2 | CMPR | the flags of - | C Z N V |
| 0x58 | 2 | LSLI, LSRI, ASLI, ASRI | T shifted by a constant 0 .. 63 | C Z N V |
| 0x59 | 2 | ROLI, RORI, ROCLI, ROCRI | T rotated by a constant 0 .. 63 | C Z N V |
| 0x5A | 2 | FADD, FSUB, FMUL, FDIV, FCMP, ... | floating point on T and S | FCMP: C Z N V |
| 0x5B | 2 | DIV, MOD, DIVMOD, ... | a whole division of S by T | |
| 0x7F | 2 | CLRC .. SETE | EXT: clear or set one flag, or E | one |
| 0x80 | 3 | LIT16 | T = a signed 16-bit constant | |
| 0x81 | 3 | CBR | conditional branch, 12-bit offset | |
| 0x82 | 3 | JSR | call, 16-bit offset | |
| 0x83 | 3 | JMP | jump, 16-bit offset | |
| 0x84 | 3 | LDRB .. LDR | load from the address in a register | |
| 0x85 | 3 | STRB .. STR | store to the address in a register | |
| 0x86 | 3 | ENTER2 | ENTER, n 16 bits | |
| 0x87 | 3 | TTAG | Z = ((T & mask) == (value & mask)) | Z |
| 0x88 | 3 | NEXT2 | the loop on a register, 8-bit offset | |
| 0x89 | 3 | ABS, CLZ, PCNT | absolute value, leading zeros, number of 1 bits | see there |
| 0x8A | 3 | ADDI2, CMPI2 | register + constant; the flags of register - constant | C Z N V |
| 0x8B | 3 | SET2, SETB2 | a register = a condition as a value | |
| 0x8C | 3 | MOV2, MOVI2 | dst = src; dst = a signed 8-bit constant | |
| 0x90 | 3 | ADD2 | dst = dst + src | C Z N V |
| 0x91 | 3 | ADC2 | dst = dst + src + C | C Z N V |
| 0x92 | 3 | SUB2 | dst = dst - src | C Z N V |
| 0x93 | 3 | SBC2 | dst = dst - src - (1 - C) | C Z N V |
| 0x94 | 3 | AND2 | dst = dst & src | Z N V |
| 0x95 | 3 | OR2 | dst = dst \| src | Z N V |
| 0x96 | 3 | XOR2 | dst = dst ^ src | Z N V |
| 0x97 | 3 | CMP2 | the flags of dst - src | C Z N V |
| 0x98 | 3 | LSL2 | dst = dst shifted left by src, 0 in | C Z N V |
| 0x99 | 3 | LSR2 | shifted right, 0 in | C Z N V |
| 0x9A | 3 | ASR2 | shifted right, the sign in | C Z N V |
| 0x9B | 3 | ROL2 | rotated left | C Z N V |
| 0x9C | 3 | ROR2 | rotated right | C Z N V |
| 0x9D | 3 | ASL2 | shifted left, bit 63 stays | C Z N V |
| 0x9E | 3 | ROCL2 | {C, dst} rotated left | C Z N V |
| 0x9F | 3 | ROCR2 | {C, dst} rotated right | C Z N V |
| 0xA0 | 3 | MIN2 | dst = the smaller of dst, src, signed | C Z N V |
| 0xA1 | 3 | MAX2 | the larger, signed | C Z N V |
| 0xA2 | 3 | MINU2 | the smaller, unsigned | C Z N V |
| 0xA3 | 3 | MAXU2 | the larger, unsigned | C Z N V |
| 0xB0 | 3 | FADD2 | dst = dst + src, floats | |
| 0xB1 | 3 | FSUB2 | dst = dst - src | |
| 0xB2 | 3 | FMUL2 | dst = dst * src | |
| 0xB3 | 3 | FDIV2 | dst = dst / src | |
| 0xB4 | 3 | FCMP2 | the flags of dst compared with src | C Z N V |
| 0xB5 | 3 | FMIN2, FMAX2 | dst = the smaller, the larger float | |
| 0xB6 | 3 | FSQRT2 .. FNARROW2 | dst = an operation on the float src | |
| 0xB7 | 3 | UDIV2 .. MODD2 | dst = dst / src, or the remainder | |
| 0xC0 | 4 | LIT24 | T = a signed 24-bit constant | |
| 0xC1 | 4 | CBRL | conditional branch, 20-bit offset | |
| 0xC2 | 4 | JSRL | call, 24-bit offset | |
| 0xC3 | 4 | JMPL | jump, 24-bit offset | |
| 0xC4 | 4 | LDRB3 .. LDR3 | load from base + offset | |
| 0xC5 | 4 | STRB3 .. STR3 | store to base + offset | |
| 0xC6 | 4 | ENTER3 | ENTER, n 24 bits | |
| 0xC7 | 4 | LITX24 | T = {T[39:0], a 24-bit constant} | |
| 0xC8 | 4 | NEXT3 | the loop on a register, 16-bit offset | |
| 0xCA | 4 | JSRM | call, 24-bit offset in lines | |
| 0xCB | 4 | JMPM | jump, 24-bit offset in lines | |
| 0xD0 | 4 | ADD3 | dst = src1 + src2 | C Z N V |
| 0xD1 | 4 | ADC3 | dst = src1 + src2 + C | C Z N V |
| 0xD2 | 4 | SUB3 | dst = src1 - src2 | C Z N V |
| 0xD3 | 4 | SBC3 | dst = src1 - src2 - (1 - C) | C Z N V |
| 0xD4 | 4 | AND3 | dst = src1 & src2 | Z N V |
| 0xD5 | 4 | OR3 | dst = src1 \| src2 | Z N V |
| 0xD6 | 4 | XOR3 | dst = src1 ^ src2 | Z N V |
| 0xD7 | 4 | CMP3 | the flags of src1 - src2, and dst = those flags | C Z N V |
| 0xD8 | 4 | LSL3 | dst = src1 shifted by src2, as LSL2 | C Z N V |
| 0xD9 | 4 | LSR3 | as LSR2 | C Z N V |
| 0xDA | 4 | ASR3 | as ASR2 | C Z N V |
| 0xDB | 4 | ROL3 | as ROL2 | C Z N V |
| 0xDC | 4 | ROR3 | as ROR2 | C Z N V |
| 0xDD | 4 | ASL3 | as ASL2 | C Z N V |
| 0xDE | 4 | ROCL3 | as ROCL2 | C Z N V |
| 0xDF | 4 | ROCR3 | as ROCR2 | C Z N V |
| 0xE0 | 4 | MIN3 | dst = the smaller of src1, src2, signed | C Z N V |
| 0xE1 | 4 | MAX3 | the larger, signed | C Z N V |
| 0xE2 | 4 | MINU3 | the smaller, unsigned | C Z N V |
| 0xE3 | 4 | MAXU3 | the larger, unsigned | C Z N V |
| 0xF0 | 4 | FADD3 | dst = src1 + src2, floats | |
| 0xF1 | 4 | FSUB3 | dst = src1 - src2 | |
| 0xF2 | 4 | FMUL3 | dst = src1 * src2 | |
| 0xF3 | 4 | FDIV3 | dst = src1 / src2 | |
| 0xF4 | 4 | FMA3, FMS3, FNMA3 | multiply and add to dst, rounded once | |
| 0xF5 | 4 | FMIN3, FMAX3 | dst = the smaller, the larger float | |
| 0xF6 | 4 | UDIV3 .. MODD3 | dst = src1 / src2, or the remainder | |

Flags that are not named do not change. flo32's 0x41 (CJMPL), 0x45 (LITH) and 0x47 (SHI)
stay undefined, so that old code raises exception 1.

0x00 is NOP because padding and memory never written are 0.

## The stacks' instructions

    before:  ... x a  S=b  T=c        the return stack: ... y d  R=e

| instruction | after | |
|---|---|---|
| DUP | ... x a b  S=c  T=c | |
| DROP | ... x  S=a  T=b | |
| SWAP | ... x a  S=c  T=b | |
| OVER | ... x a b  S=c  T=b | |
| DIP | ... x a b  S=b  T=c | |
| NIP | ... x  S=a  T=c | |
| TUCK | ... x a c  S=b  T=c | |
| DRIP | ... x  S=b  T=a | |
| ROT | ... x b  S=c  T=a | two steps |
| DROT | ... x c  S=a  T=b | two steps |
| PUSH | ... y d e  R=c | T and S stay |
| PUSHS | ... y d e  R=b | |
| POP | ... y  R=d, T=e | S stays |
| POPS | ... y  R=d, S=e | T stays |
| RDUP | ... y d e  R=e | |
| RDROP | ... y  R=d | |

Forth's `>R` is PUSH DROP, `R>` is DUP POP. Nothing, not even an interrupt, comes between
the steps of an instruction.

### ENTER (0x46), ENTER2 (0x86), ENTER3 (0xC6), LEAVE (0x30)

    ENTER   byte 1      n, 8 bits unsigned
    ENTER2  bytes 1, 2  n, 16 bits unsigned
    ENTER3  bytes 1..3  n, 24 bits unsigned

A stack frame of n **cells** on the return stack:

    ENTER n:   push R, R = FP           (FP onto the return stack)
               FP = RSP                 the frame
               RSP = RSP - 8n           n cells for the locals

    LEAVE:     RSP = FP                 drop the locals
               FP = R, pop R            the caller's FP back

    FP + 8                    the cell that was in R (the return address, after a call)
    FP - 8n + 8 .. FP         the n cells of the locals
    RSP = FP - 8n             the next free cell

    f:  ENTER 4             ; 4 cells of locals
        STR3  r1, FP, -24   ; the lowest of them
        ...
        LEAVE
        RET

The locals' cells hold any value until the program stores into them.

### SCF (0x4D)

    byte 1   bits 4..0: the stack caches (0 PSP, 1 RSP, 2 LSP, 3 iPSP, 4 iRSP); 7..5: 0

Writes the dirty live lines of the named stack caches to the D-cache; they stay, now
clean. For debugging and safety: no program needs it to be correct. The bits name the
stacks themselves; they are not swapped with I.

## Constants

### LIT8 (0x40), LIT16 (0x80), LIT24 (0xC0)

    T = the constant in byte 1, bytes 1..2, bytes 1..3 (the low byte first), sign-extended to 64 bits

The old T is lost; to push a constant, a DUP goes first (DUP LIT8 n).

### LITX24 (0xC7)

    bytes 1..3   n, 24 bits (the low byte first)

    T = {T[39:0], n}

Shifts 24 more bits in from below. After a LIT:

| constant | instructions | bytes |
|---|---|---|
| 8, 16, 24 bits, signed | LIT8, LIT16, LIT24 | 2, 3, 4 |
| 32 bits, signed: also any address below $8000_0000 | LIT8 LITX24 | 6 |
| 40 bits, signed: also any address | LIT16 LITX24 | 7 |
| 48 bits, signed | LIT24 LITX24 | 8 |
| 64 bits | LIT16 LITX24 LITX24 | 11 |

    LIT16   $1234       ; T = $0000_0000_0000_1234
    LITX24  $56789A     ; T = $0000_0012_3456_789A
    LITX24  $BCDEF0     ; T = $1234_5678_9ABC_DEF0

The assembler's `LIT n` picks the shortest.

## Arithmetic and logic

**On the parameter stack:** ADD .. SBC, AND, OR, XOR take S and T and pop S. For a
number wider than 64 bits: ADD (SUB) for the lowest cell, ADC (SBC) for the others.

**CSUB** subtracts S from T if it fits (T >= S, unsigned): C = 1 if it did; then V is
the subtraction's, else 0.

**NEG:** C = 1 only if T was 0; V = 1 only if T was $8000_0000_0000_0000, which stays.

**INCW, DECW** and INCWR, DECWR step an address by one cell. INC .. DECWR set all four
flags, as ADD and SUB.

### ADDR .. CMPR (0x50 .. 0x57), MOVR (0x4C)

    byte 1   bit 7: 0
             bit 6: the destination: 0 the register, 1 T
             bits 5..0: the register

One operand is always T. The destination comes first and is the first operand:

    SUBR T, r5      ; T  = T - r5
    SUBR r5, T      ; r5 = r5 - T
    CMPR T, r5      ; the flags of T - r5
    MOVR T, r5      ; T  = r5
    MOVR PC, T      ; jump to the address in T
    ADDR T, PC      ; T  = T + the address of the next instruction

MOVR changes no flags.

### ADD2 .. CMP2 (0x90 .. 0x97), ADD3 .. CMP3 (0xD0 .. 0xD7)

    byte 1   opx 00, the destination (for ADD2 .. CMP2 also the first operand)
    byte 2   the source (ADD3: source 1)
    byte 3   ADD3: source 2

Any registers, within the rule for those outside the register file. **CMP3** also writes
the flags into its destination, as a number: bit 0 C, 1 Z, 2 N, 3 V; the destination must
not be PC. A write to PC is a jump (`ADD2 PC, r4`: to the next instruction + r4).

### INCR, DECR, INCWR, DECWR (0x44)

    byte 1   bit 7: 0 add, 1 subtract    bit 6: 0 by 1, 1 by 8    bits 5..0: the register

### ADDI2, CMPI2 (0x8A), MOV2, MOVI2 (0x8C)

    0x8A   byte 1   bit 7: 0    bit 6: 0 ADDI2, 1 CMPI2    bits 5..0: the register (not PC)
           byte 2   a signed 8-bit constant
    0x8C   byte 1   bit 7: 0 MOV2, 1 MOVI2    bit 6: 0    bits 5..0: the destination
           byte 2   MOV2: the source register; MOVI2: a signed 8-bit constant

Both registers of MOV2 may be outside the register file.

    ADDI2 FP, -16       ; two cells down
    MOV2  FP, RSP
    MOVI2 r5, -1        ; r5 = $FFFF_FFFF_FFFF_FFFF

### ABS, CLZ, PCNT (0x89)

    byte 1   bits 7..6: 00 ABS, 01 CLZ, 10 PCNT    bits 5..0: the destination
    byte 2   the source

    ABS  dst, src   ; |src| ($8000_0000_0000_0000 stays); flags C Z N V of the compare src, 0
    CLZ  dst, src   ; the number of 0 bits above the highest 1, 0 .. 64 (64 for 0); flags Z N
    PCNT dst, src   ; the number of 1 bits, 0 .. 64; flags Z N

### MIN2 .. MAXU2 (0xA0 .. 0xA3), MIN3 .. MAXU3 (0xE0 .. 0xE3)

Layout as ADD2 and ADD3. The flags are those of the compare of the first value with the
second. When they are equal, the first is taken.

### SET, SETB (0x4B), SET2, SETB2 (0x8B)

    0x4B   byte 1   bits 7..4: the condition    3..1: 0    bit 0: 0 SET, 1 SETB
    0x8B   byte 1   opx 00, the register        byte 2 as byte 1 of SET

The register (T for SET, SETB) = -1 (SET) or 1 (SETB) if the condition holds, else 0. TZ
tests the register itself. No flags change.

    SET   TZ        ; Forth's 0=
    SETB2 r3, HS    ; r3 = 1 if the last compare was >= (unsigned)

### MUL (0x16), SMUL (0x17)

    {S, T} = S * T      128 bits: S = the high cell, T = the low cell

MUL is unsigned, SMUL signed; the low cell is the same. Z = the 128-bit product is 0, N =
its bit 127; C and V stay. (Forth's UM* and M* leave the high cell on top: SWAP after
it.) `*` alone is MUL NIP. It takes 3 ticks (`cpu.md`).

### DIVS (0x15)

One step of an unsigned 128 / 64 division. S is the divisor, T the remainder so far,
TMPL the rest of the dividend, C the bit shifted out of T before:

    r    = {C, T}                   65 bits
    q    = (r >= S)
    d    = q ? r - S : r
    {C, T, TMPL} = {d, TMPL, q} shifted left by one:
        C    = d[63]
        T    = {d[62:0], TMPL[63]}
        TMPL = {TMPL[62:0], q}

A whole division: S = the divisor, T = the high cell of the dividend (it must be below
S), TMPL = the low cell, C = 0, then **65** DIVS:

    TMPL = the quotient,   {C, T} >> 1 = the remainder (RORC gives it in T)

DIVS is for 128 bits by 64 (`UM/MOD`); 64 by 64 is DIV's work, below. DIVS does not find a
division by zero; the routine can raise it with `EXC 6`.

### DIV and its relatives (0x5B, 0xB7, 0xF6)

A whole division of 64 by 64 bits:

| number | on the stack (0x5B) | registers | |
|---|---|---|---|
| 0, 1 | UDIV, UMOD | UDIV2, UDIV3, UMOD2, UMOD3 | unsigned: the quotient, the remainder |
| 2, 3 | DIV, MOD | DIV2, DIV3, MOD2, MOD3 | signed, the quotient rounded towards 0; the remainder has a's sign |
| 4, 5 | DIVD, MODD | DIVD2, DIVD3, MODD2, MODD3 | signed, the quotient rounded down; the remainder has b's sign |
| 8 | UDIVMOD | | unsigned, both |
| 10 | DIVMOD | | signed, towards 0, both |
| 12 | DIVMODD | | signed, down, both |

    0x5B   byte 1   the number            ( a b -- c )      a in S, b in T: T = a / b, pop S
                                          8, 10, 12: ( a b -- rem quot )  S = rem, T = quot
    0xB7   byte 1   bits 7..6: the number's bits 3..2    bits 5..0: dst     dst = dst / src
           byte 2   bits 7..6: the number's bits 1..0    bits 5..0: src
    0xF6   byte 1   bits 7..6: the number's bits 3..2    bits 5..0: dst     dst = src1 / src2
           byte 2   bits 7..6: the number's bits 1..0    bits 5..0: src1
           byte 3   bits 5..0: src2

|  a, b | DIV, MOD | DIVD, MODD |
|---|---|---|
| 7, 2 | 3, 1 | 3, 1 |
| -7, 2 | -3, -1 | -4, 1 |
| 7, -2 | -3, 1 | -4, -1 |

- b = 0 raises **exception 6**; nothing has changed, and a and b are still there.
- The smallest number divided by -1 does not fit: the quotient is that number again, the
  remainder 0. No exception.
- The flags do not change. All operands are in the register file.
- A number not named above does nothing.
- It takes 10 to 42 ticks, fewer for a small dividend; other instructions run on
  meanwhile, as for a float (`cpu.md`, "The floating-point stages").

### MULS (0x1D)

One step of an unsigned 64 x 64 multiply. S is the multiplicand, T the high cell of the
product so far, TMPL the rest of the multiplier:

    w    = TMPL[0] ? T + S : T      65 bits
    T    = w[64:1]
    TMPL = {w[0], TMPL[63:1]}

With T = c, TMPL = b, S = a, **64** MULS give {T, TMPL} = a * b + c.

## Shifts and rotates

Every one exists by 1 (0x20 .. 0x27), by a constant and by a register:

| operation | by 1 | constant | registers | result |
|---|---|---|---|---|
| logical left | LSL | LSLI | LSL2, LSL3 | v << n |
| logical right | LSR | LSRI | LSR2, LSR3 | v >> n, 0 in |
| arithmetic left | ASL | ASLI | ASL2, ASL3 | {v[63], (v << n)[62:0]} |
| arithmetic right | ASR | ASRI | ASR2, ASR3 | v >> n, v[63] in |
| rotate left | ROL | ROLI | ROL2, ROL3 | |
| rotate right | ROR | RORI | ROR2, ROR3 | |
| rotate left with carry | ROLC | ROCLI | ROCL2, ROCL3 | the 65 bits {C, v} rotated |
| rotate right with carry | RORC | ROCRI | ROCR2, ROCR3 | the 65 bits {C, v} rotated |

**By a constant**, 0x58 (shifts) and 0x59 (rotates):

    byte 1   bits 7..6: the operation    bits 5..0: the count, 0 .. 63

| bits 7..6 | 0x58 | 0x59 |
|---|---|---|
| 00 | LSLI | ROLI |
| 01 | LSRI | RORI |
| 10 | ASLI | ROCLI |
| 11 | ASRI | ROCRI |

**By a register:** the count is bits 5..0 of the register, the bits above are ignored.

    LSL2 dst, cnt         ; byte 1: dst, byte 2: cnt
    LSL3 dst, src, cnt    ; byte 1: dst, byte 2: src, byte 3: cnt

**Flags** (n = 0 leaves C unchanged):

- C = the last bit shifted out: LSL v[64 - n], ASL v[63 - n] (bit 63 does not move),
  right shifts v[n - 1]; for the rotates the bit that went round last, for the rotates
  with carry the new C of the 65 bits.
- Z and N of the result.
- V: LSL and ASL 1 if v * 2^n does not fit in 64 bits (signed), i.e. the top n + 1 bits
  of v are not all equal; the others 0. With V = 0 LSL and ASL give the same result.

## Floating point

Floats have 64 bits (IEEE 754 double) and lie in the register file and on the stacks as any
cell. Rounding, special results, the status FST and exceptions 16 .. 20 are in `fpu.md`. All
operands are in the register file (r0 .. r31, T, S, R, L). Only the compares change C Z N V.

### On the stack (0x5A)

    byte 1   the operation, 0 .. 255; one not named here does nothing

| byte 1 | instruction | |
|---|---|---|
| 0 | FSQRT | T = the square root of T |
| 1 | FNEG | T with its sign bit inverted |
| 2 | FABS | T with its sign bit 0 |
| 3 | ITOF | the signed 64-bit integer in T to a float |
| 4 | FTOI | the float in T to a signed integer, rounded to the nearest (the even one in a tie) |
| 5 | FTOIZ | towards 0 |
| 6 | FTOID | down |
| 7 | FTOIU | up |
| 8 | FWIDE | the 32-bit float in T[31:0] to 64 bits |
| 9 | FNARROW | T to a 32-bit float; T[63:32] = 0 |
| 16 | FADD | T = S + T, pop S |
| 17 | FSUB | T = S - T, pop S |
| 18 | FMUL | T = S * T, pop S |
| 19 | FDIV | T = S / T, pop S |
| 20 | FCMP | the flags of S compared with T; both stay |
| 21 | FMIN | T = the smaller of S and T, pop S |
| 22 | FMAX | T = the larger, pop S |

### With registers (0xB0 .. 0xB6, 0xF0 .. 0xF5)

Layout as ADD2 and ADD3; opx is 00 where nothing else is said.

    0xB5   FMIN2 dst, src            opx 00 FMIN2, 01 FMAX2
    0xB6   FSQRT2 .. FNARROW2 dst, src
           byte 1   bits 7..6: the operation's bits 3..2    bits 5..0: dst
           byte 2   bits 7..6: the operation's bits 1..0    bits 5..0: src
           the operation: 0 .. 9 as on the stack
    0xF4   byte 1   opx, dst    byte 2   src1    byte 3   src2
           opx 00 FMA3    dst = dst + src1 * src2
               01 FMS3    dst = src1 * src2 - dst
               10 FNMA3   dst = dst - src1 * src2
    0xF5   opx 00 FMIN3, 01 FMAX3

### Compare

FCMP, FCMP2: less N = 1; equal Z = 1, C = 1; greater C = 1; unordered (one is NaN) C = 1,
V = 1; the other flags 0. The assembler has names for the conditions that fit:

| FEQ | FNE | FLT | FLE | FGT | FGE | FUN |
|---|---|---|---|---|---|---|
| EQ | NE | MI | LS | GT | GE | VS |

    FCMP                ; S < T ?
    SET   FLT           ; T = -1 if so, 0 if not, also for NaN

### Examples

    LDRW    T, r3       ; a 32-bit float from memory
    FWIDE

    ; the sum of x[i] * y[i] in R; r1, r2 the addresses, r3 the count - 1
    l:  LDR     T, r1
        LDR     S, r2
        ADDI2   r1, 8
        ADDI2   r2, 8
        FMA3    R, S, T
        NEXT2   r3, l

## Loads and stores

### LDRB .. LDR (0x84), STRB .. STR (0x85)

    byte 1   bits 7..6: the size    bits 5..0: the data register (register file only)
    byte 2   bit 7: a load sign-extends (0: zero-extends); 0 for a store and for 64 bits
             bit 6: 0
             bits 5..0: the address register (r0 .. r31, T, S, R, L, PC, PSP, RSP, FP, LSP)

| size | bits | load, zero-extended | load, sign-extended | store |
|---|---|---|---|---|
| 00 | 8 | LDRB | LDRSB | STRB |
| 01 | 16 | LDRH | LDRSH | STRH |
| 10 | 32 | LDRW | LDRSW | STRW |
| 11 | 64 | LDR | | STR |

    LDR   r1, r2        ; r1 = the cell at r2
    LDRW  T, r3         ; T  = the word at r3, zero-extended (an address in 32 bits, a device's register)
    STRH  S, PSP        ; the halfword at PSP = S[15:0]

### LDRB3 .. LDR3 (0xC4), STRB3 .. STR3 (0xC5)

    byte 1   as LDR / STR
    byte 2   bit 7: as LDR / STR
             bit 6: 1 = byte 3 is a constant, 0 = byte 3 names a register
             bits 5..0: the base register
    byte 3   a signed 8-bit constant k, or the offset register (bits 5..0)

    address = base + k * size in bytes          (bit 6 = 1)
    address = base + the offset register        (bit 6 = 0; in bytes)

| size | the constant offset reaches |
|---|---|
| 8 bits | -128 .. +127 bytes |
| 16 bits | -256 .. +254 |
| 32 bits | -512 .. +508 |
| 64 bits | -1024 .. +1016 |

In the assembler the offset is written in bytes; one that is not a multiple of the size
is an error.

    LDR3   r1, FP, -8       ; byte 3 = -1
    LDRW3  r1, r2, 12       ; byte 3 = 3
    LDRSB3 T, r2, r3        ; the byte at r2 + r3

At most one of base and offset may be outside the register file (PC may only be the base).
STR3 with an offset register reads three registers, and the register file gives only two:
one of base and offset must then be outside it.

### Alignment and addresses

An access must be at a multiple of its size (CONS: of 16), else it raises
**exception 2**. An address is 32 bits, zero-extended: when the upper 32 bits are not 0, or nothing is at the address
(no boot RAM, DDR3 or I/O), the access raises **exception 3**; so does a store into the
boot RAM once it is read-only (`../computer/address-map.md`), and so does a push or pop
(ENTER, LEAVE, LPUSH, LPOP too) with its cell in the I/O: no stack can be there. Both put the address into
**EADDR**. This holds for every load and store, the stacks' and the Lisp instructions'
included. The instruction has then changed nothing; so one of several steps checks all its
addresses in the first.

No load or store changes a flag.

### A device without room

**No access to a device waits** for something outside the FPGA. A store (STRB .. STR3) to
a register that has no room for it, such as a UART's DATA with the send FIFO full, raises
**exception 7**; the blitter has its own, **exception 14**, for a command (a store to CMD)
with its queue full. EADDR = the register's address. The store has changed nothing, nothing is
lost, and R holds the address of the store. So the handler has the choice:

- **RTI** runs the store again. Until there is room it raises the exception again, and
  interrupts are taken in between (if E = 1): the program waits, the processor does not.
  FORTH's handler does a PAUSE first, so other tasks run meanwhile.
- or it goes on after the store (R + its length), or ends the program (THROW).

A program that looks first (TXF) never gets it. A load never raises it: a FIFO without
data gives 0. The device's description says which registers raise it.

### The width of an access to a device

A device's register is read and written with its own width: LDRW and STRW, or LDR and STR
for one of 64 bits. With any other width a load gives 0 and a store does nothing, and
neither has a side effect: no byte leaves a FIFO, no flag is cleared, no exception 7. The
device's page says where other widths are allowed (Ethernet's windows, the sound's banks).

### Code that a program writes

A program may write code and run it (the FORTH compiler, `DOES>`, the boot loader). The
hardware keeps the instruction cache in step: every store drops the line it changes from
the instruction cache and from fetch, also when that line is just being filled; and a
line that the instruction cache lacks comes from the data cache if it is there.

- The new code is seen **from the next jump, call or return on**: the instructions right
  behind the store may already be in the pipeline. UNEXT does not count: a loop that changes
  its own line may run the old code once more.
- **Not seen:** what the blitter writes, and what is still in a stack cache. Neither may
  hold code.

## Jumps, calls and loops

### The conditions

| code | name | holds when | after a compare a, b |
|---|---|---|---|
| 0x0 | EQ | Z = 1 | a = b |
| 0x1 | NE | Z = 0 | a != b |
| 0x2 | CS = HS | C = 1 | a >= b, unsigned |
| 0x3 | CC = LO | C = 0 | a < b, unsigned |
| 0x4 | MI | N = 1 | |
| 0x5 | PL | N = 0 | |
| 0x6 | VS | V = 1 | |
| 0x7 | VC | V = 0 | |
| 0x8 | HI | C = 1 and Z = 0 | a > b, unsigned |
| 0x9 | LS | C = 0 or Z = 1 | a <= b, unsigned |
| 0xA | GE | N = V | a >= b, signed |
| 0xB | LT | N != V | a < b, signed |
| 0xC | GT | Z = 0 and N = V | a > b, signed |
| 0xD | LE | Z = 1 or N != V | a <= b, signed |
| 0xE | A | always | |
| 0xF | TZ | T = 0, whatever the flags | |

### Which jump reaches how far

| jump | call | bytes | offset | from | reach |
|---|---|---|---|---|---|
| CJMPL0, CJMPL1 | | 2 | the target in the line | | the line |
| CBR | | 3 | 12 bits | the next instruction | -2048 .. +2047 bytes |
| CBRL | | 4 | 20 bits | the next instruction | 512 KB |
| JMPS | JSRS | 2 | 8 bits | the next instruction | -128 .. +127 bytes |
| JMP | JSR | 3 | 16 bits | the next instruction | 32 KB |
| JMPL | JSRL | 4 | 24 bits | the next instruction | 8 MB |
| JMPM | JSRM | 4 | 24 bits, in lines | the line it is in | 256 MB, to the start of a line |
| MOVR PC, T | EXEC | 2, 1 | an address in T, in R | | everywhere |

All offsets are signed, the low byte first. The addition wraps round at 32 bits. The
assembler's `B <cond>, label`, `GOTO label` and `CALL label` pick the shortest that
reaches; GOTO and CALL take JMPM and JSRM only for a label at the start of a line, else
it is an error.

### CJMPL0 (0x4E), CJMPL1 (0x4F)

    byte 1   bits 7..4: the condition    bits 3..0: the target's low 4 bits

    if the condition holds:  PC = {PC[31:5], opcode bit 0, byte 1 bits 3..0}

In the assembler `CJMPL <cond>, <label>`; it picks the opcode from the label's offset in
the line. The target is in the line being executed, so no memory is read.

### CBR (0x81), CBRL (0xC1)

    byte 1   bits 7..4: the condition    bits 3..0: offset bits 3..0
    byte 2   offset bits 11..4
    byte 3   CBRL: offset bits 19..12

### The calls JSRS (0x42), JSR (0x82), JSRL (0xC2), and the jumps JMPS (0x43), JMP (0x83), JMPL (0xC3)

    call:    push R, R = the next instruction, PC = the next instruction + offset
    jump:    PC = the next instruction + offset

A jump's opcode is its call's + 1, so a call right before a RET becomes a jump by setting
one bit. RET comes back. No flags change.

### JSRM (0xCA), JMPM (0xCB)

    PC = {PC[31:5] + offset, 00000}         PC: the JSRM's or JMPM's own address
    JSRM:  push R and R = the next instruction first

### EXEC (0x1F)

PC = R and R = the next instruction: a call to an address in R, or two coroutines that
hand over to each other. To call the address in T: PUSH EXEC.

### A jump to an address in a register

RET, EXEC, RTI and a write to PC take bits 31..0 of the value as the address; the upper
32 bits do not count for it, as in a write to any address register (RTI takes ST from
them). A target with nothing behind it raises exception 5 there.

### UNEXT (0x48), NEXT2 (0x88), NEXT3 (0xC8)

    UNEXT   byte 1   bits 7..5: 0    bits 4..0: the target, an offset in the line
    NEXT2   byte 1   opx 00, the counter    byte 2: a signed offset from the next instruction
    NEXT3   byte 1   opx 00, the counter    bytes 2, 3: the offset

    if the counter != 0:  counter = counter - 1, jump to the target
    else:                 no jump; if the counter is R: pop R

UNEXT counts in R; NEXT2 and NEXT3 in any register of the register file. A count of n
runs the body n + 1 times. No flags change.

        LIT8  9
        PUSH
    l:  ...             ; 10 times
        UNEXT l         ; the body in one line

### SKIP (0x3C)

    PC = {PC[31:5] + 1, 00000}

Goes on at the start of the next line: the padding of the line rule, and a way to put a
loop at the start of a line. The bytes after it can be reached by a jump only.

## Interrupts and exceptions

### The vector table

Entry n is at **VEC + 8n**, 256 entries of 8 bytes. VEC is 2 KB aligned (bits 10..0 are
0, a write drops them). After reset VEC is 0, the start of the boot RAM
(`../computer/address-map.md`), and the processor starts at entry 0. An entry is normally
a JMPL or a JMPM to its handler.

| n | what |
|---|---|
| 0 | reset; INTR 0 jumps here too |
| 1 | an undefined opcode |
| 2 | a misaligned load or store (EADDR) |
| 3 | a load or store outside the memory, a store into the read-only boot RAM, a push or pop in the I/O (EADDR) |
| 4 | CONS: the heap is full |
| 5 | a jump, call or RET to an address outside the memory |
| 6 | an integer division by zero |
| 7 | a store to a device that has no room for it (EADDR) |
| 8, 9 | PSP overflow, underflow |
| 10, 11 | RSP overflow, underflow |
| 12, 13 | LSP overflow, underflow |
| 14 | a command to the blitter with its queue full (EADDR) |
| 15 | free |
| 16 .. 20 | floating point: rounded, too small, too big, division by 0, invalid; only if enabled in FST (`fpu.md`) |
| 21 .. 63 | free |
| 64 .. 127 | the devices: 64 + the interrupt controller's number (`../docs/plan.md`, step 5) |
| 128 .. 255 | system calls |

### INTR (0x49), EXC (0x4A)

    byte 1   n, 0 .. 255

    push R
    R  = {19 zeros, ST, address}    the address: INTR the next instruction, EXC this one
    PC = VEC + 8n

**Every interrupt and exception saves ST** in the upper half of the return address: a
program's INTR, an EXC, the processor's exceptions and a device's interrupt.

    R bits 31..0    the address
      bits 35..32   C Z N V
      bit  36       E
      bit  37       I
      bits 44..38   LEVEL
      bits 63..45   0

### RTI (0x36)

    PC = R[31:0],  the flags = R[35:32],  E = R[36],  I = R[37],  LEVEL = R[44:38]
    R  = the cell popped from the stack in use (that of the I before the RTI)

RTI ends every handler and gives the program its flags back, so a handler needs no PUSHF
and POPF for them. After an INTR it goes on with the next instruction, after an EXC it
runs the same instruction again (a handler that wants to go on after it adds its length
to R first).

- **RET** also returns from an INTR or EXC, but keeps the handler's flags: for a system
  call that answers in the flags. It leaves E, I and LEVEL alone, so a device's handler
  must end with RTI.
- To leave a handler to another place, R gets that address with the ST wanted there in
  bits 44..32, then RTI. Bit 36 alone (E = 1, I = 0, LEVEL = 0) is a program with
  interrupts on.
- R is not a plain address in a handler: a load through it raises exception 3 when ST is
  not 0. `MOVR T, R`, `LSLI 32`, `LSRI 32` gives the address alone.

### Exceptions

**An exception** is an EXC that the processor puts in place of the failing instruction,
which has changed nothing. For exception 5 the failing instruction is the one that is not
there: the address in R is the bad one, and the jump or call before it is done.

INTR and EXC are not checked against the stack limits, so a handler can always be entered
(leave a few cells free below RSPL and iRSPL). If the push itself fails (RSP misaligned,
outside the memory or in the I/O), the processor jumps to entry 0 without a push, with E = 0. All other
registers stay as they were, EADDR too: it keeps the address of the first fault, if that
was an exception 2, 3, 7 or 14. The code at entry 0 must load the stack pointers before it uses a
stack. (After the boot VEC is the kernel's table, so its entry 0 is reached only this way
or by INTR 0, not by a reset.)

INTR in a program, EXC and the exceptions change neither E nor I nor LEVEL.

### A device's interrupt

The interrupt controller offers the most urgent interrupt k that asks and is enabled (the
lower k, the more urgent). It is taken when

    E = 1  and  64 - k > LEVEL

The processor then puts an INTR 64 + k in front of the next instruction. It is precise:
all instructions before it are done, none after it.

    push R                          onto iRSP
    R  = {19 zeros, ST, the return address}     ST as it was before
    E  = 0, I = 1, LEVEL = 64 - k   the interrupts' stacks are in use, for the push already
    PC = VEC + 8 * (64 + k)

RTI brings all of ST back. The controller need not be told that a handler ends: there is
no EOI. As ST is not in the address, code may be interrupted wherever it runs (in flo32
only below $8000_0000).

**Nesting:** a handler runs to its end uninterrupted, as E = 0. After a SETE only more
urgent devices come in, never its own, nor a less urgent one; their handlers nest on the
interrupts' stacks.

PSP, RSP and their limits are there twice; all other registers are there once, and a
handler keeps what it changes:

    dev:    DUP                 ; r5 onto the interrupts' stack
            MOVR    T, r5
            SETE                ; if it may take long: more urgent devices may come in
            ...                 ; serve the device
            MOVR    r5, T
            DROP
            RTI                 ; ST as it was

The program sets iPSP and iRSP up before its first SETE. Reset clears E, I, LEVEL, HLIM
and all limits.

### PUSHF (0x38), POPF (0x39), CLRC .. SETE (0x7F)

    PUSHF   push R, R = ST
    POPF    the flags = R[3:0], E = R[4], pop R          (I and LEVEL stay)

    0x7F    byte 1   bits 7..4: 0    bits 3..1: 0 C, 1 Z, 2 N, 3 V, 4 E    bit 0: the new value

| byte 1 | | | byte 1 | |
|---|---|---|---|---|
| 0x00 | CLRC | | 0x01 | SETC |
| 0x02 | CLRZ | | 0x03 | SETZ |
| 0x04 | CLRN | | 0x05 | SETN |
| 0x06 | CLRV | | 0x07 | SETV |
| 0x08 | CLRE | | 0x09 | SETE |

A critical section that keeps E as it was: PUSHF CLRE ... POPF.

### WAIT (0x37)

Waits until a device asks that is more urgent than LEVEL, whatever E is, then goes on.
With E = 1 the interrupt is taken right after it; with E = 0 it waits for SETE, so a
program can look and sleep without a race:

    idle:   CLRE
            ...                 ; anything to do? then do it
            WAIT
            SETE
            GOTO    idle

### The stack limits

| register | the check (bit 0 = 1: on) | exception |
|---|---|---|
| PSPL, iPSPL | a push below it | 8 |
| PSPH, iPSPH | a pop above it | 9 |
| RSPL, iRSPL | a push or ENTER below it | 10 |
| RSPH, iRSPH | a pop or LEAVE above it | 11 |
| LSPL | an LPUSH below it | 12 |
| LSPH | an LPOP above it | 13 |

A limit is the lowest or highest value its pointer may take; bits 2..1 do not count. For a
stack in the cells from A (a multiple of 32) up to B - 8:

    PSP  = B - 8                ; empty
    PSPH = (B - 8) | 1
    PSPL = (A - 8) | 1          ; the pointer when it is full

The check is made before the instruction changes anything, for all steps at once. A
direct write to a pointer (MOVR, ADDI2, ...) is not checked: that is how stacks are
switched.

## Lisp

A Lisp value is one cell. If its low 2 bits are 00 it is a fixnum; else its low 3 bits are
its tag (addresses of cells have 3 bits free):

| low 3 bits | what | the cell |
|---|---|---|
| 000, 100 | fixnum | a signed 62-bit integer n, as n * 4 |
| 001 | cons | the address of a cons cell + 1 |
| 010 | object | the address of an object with a header + 2 |
| 011 | immediate | NIL, #t, #f, characters, ... |
| 101, 110, 111 | free | for the Lisp system (e.g. closures, strings, floating point) |

The processor knows only the fixnum (TADD, TSUB) and the cons (CAR .. RPLACD, CONS); the
other tags are the Lisp system's, tested with TTAG:

    TTAG 3, 0       ; a fixnum?
    TTAG 7, 1       ; a cons?

A **cons cell** is 16 bytes, 16-aligned (so it is always in one cache line): the car, then
the cdr.

| instruction | does |
|---|---|
| CAR, CDR | T = the cell at T - 1, at T + 7 |
| RPLACA, RPLACD | the cell at T - 1, at T + 7 = S; the stack stays |
| TADD, TSUB | ADD, SUB; V = overflow, or bits 1..0 of S or T are not 00 |
| TTAG mask, value | Z = ((T & mask) == (value & mask)); byte 1 the mask, byte 2 the value; the low 8 bits |

CAR, CDR, RPLACA and RPLACD on anything but a cons raise exception 2: with another tag
the address is not a multiple of 8. So the tag is checked for free. (`LDR3 T, T, 7` is not
possible: the constant offset counts in cells.)

### CONS (0x31)

    if L > HLIM (unsigned):              exception 4, nothing changed
    if L - 1 is not a multiple of 16:    exception 2, nothing changed
    the cell at L - 1 = S,  the cell at L + 7 = T
    T = L,  pop S,  L = L + 16

L is the tagged address (+ 1) of the next free cons cell, HLIM the largest L at which
CONS allocates:

    L    = heap + 1             ; heap: a multiple of 16
    HLIM = heap_end - 15        ; the last cell is at heap_end - 16

A Lisp system that takes memory for other objects from L rounds their size up to 16.

Exception 4's handler makes room (or raises HLIM) and returns with RTI: the CONS runs
again, with car and cdr still in S and T.

### LPUSH (0x34), LPOP (0x35)

    LPUSH   ( x -- )   the cell at LSP = T, LSP = LSP - 8, then DROP
    LPOP    ( -- x )   DUP, then LSP = LSP + 8, T = the cell at LSP

The Lisp stack holds only Lisp values, so a garbage collector can scan it, from LSP + 8
up. `LDR3 T, LSP, 8` reads its top. The interrupts do not use it.

## Sequences

| word | stack effect | opcodes |
|---|---|---|
| >R, R> | ( a -- ), ( -- a ) | PUSH DROP; DUP POP |
| n | ( -- n ) | DUP LIT n |
| = | ( a b -- f ) | CMP NIP SET EQ |
| < , U< | ( a b -- f ) | CMP NIP SET LT; CMP NIP SET LO |
| 0= | ( a -- f ) | SET TZ |
| 0< | ( a -- f ) | ASRI 63 |
| * | ( a b -- a*b ) | MUL NIP |
| UM*, M* | ( a b -- lo hi ) | MUL SWAP; SMUL SWAP |
| MIN, MAX | ( a b -- m ) | MIN3 T, S, T NIP; MAX3 T, S, T NIP |
| LSHIFT, RSHIFT | ( x u -- x' ) | LSL3 T, S, T NIP; LSR3 T, S, T NIP |
| LOG2 | ( u -- n ) | CLZ INV ADDI2 T, 64 (63 - CLZ) |
| UM+ | ( u1 u2 -- u c ) | ADD DUP SETB CS |
| D2*, D2/ | ( d -- d' ) | SWAP LSL SWAP ROLC; ASR SWAP RORC SWAP |
| CELL+ | ( a -- a+8 ) | INCW |
| CELLS | ( n -- 8n ) | LSLI 3 |
| execute | ( a -- ) | PUSH DROP EXEC |
| / MOD /MOD | ( a b -- c ) | DIV, MOD, DIVMOD |
| F+ F- F* F/ | ( a b -- c ) | FADD, FSUB, FMUL, FDIV |
| F< | ( a b -- f ) | FCMP NIP SET FLT |
| S>F, F>S | ( n -- r ), ( r -- n ) | ITOF, FTOIZ |
