# flo64: floating point

The processor gets a floating-point unit (FPU) with stages of its own beside execute
(2026-12-23). The design is under discussion: this file says what is decided and what is
open. Nothing is built.

## Decided

- **The numbers live in the normal registers:** r0 .. r31, T, S, R, L and the stacks. A cell
  holds one 64-bit float (IEEE 754 double). So all loads, stores, moves and stack
  instructions work with floats as they are, and a task switch or an interrupt has nothing
  more to save. There is no separate float stack; a FORTH program that expects one needs a
  small layer of software.

- **Compare** sets the flags so that the conditions of `isa.md` fit, also when one of the
  numbers is NaN (they are *unordered*: every test but != is false):

  | a compared with b | C | Z | N | V |
  |---|---|---|---|---|
  | less | 0 | 0 | 1 | 0 |
  | equal (also -0 and +0) | 1 | 1 | 0 | 0 |
  | greater | 1 | 0 | 0 | 0 |
  | unordered | 1 | 0 | 0 | 1 |

  | the test | the assembler's name | condition |
  |---|---|---|
  | a = b | FEQ | EQ |
  | a != b | FNE | NE |
  | a < b | FLT | **MI**, not LT |
  | a <= b | FLE | **LS**, not LE |
  | a > b | FGT | GT |
  | a >= b | FGE | GE |
  | one is NaN | FUN | VS |

  LT and LE would be true for NaN, as they are the opposites of GE and GT.

- **Rounding:** arithmetic always rounds to the nearest number, to the even one in a tie;
  there is no mode register. Only a conversion to an integer chooses, in the instruction:
  nearest, towards 0, down or up.
- **Very small numbers** (denormals) are calculated in hardware, exactly as IEEE 754 has it.
- **Errors** set flags that stay, or raise exceptions (below).

### FST, the float status

A special register (selector 0x25), read and written with MOVR. After reset 0.

| flag | enable | name | exception | |
|---|---|---|---|---|
| bit 0 | bit 8 | NX | 16 | the result was rounded |
| bit 1 | bit 9 | UF | 17 | too small, and rounded |
| bit 2 | bit 10 | OF | 18 | too big |
| bit 3 | bit 11 | DZ | 19 | a number divided by 0 |
| bit 4 | bit 12 | NV | 20 | invalid: 0/0, infinity - infinity, the root of a negative number, an integer too big for its 64 bits |

- **Enable = 0:** the flag is set and stays until a program clears it. The result is what
  IEEE says: the rounded number, infinity, or NaN.
- **Enable = 1:** the instruction raises the exception instead.

### The exceptions

As every exception (`isa.md`), they are precise: the instruction has changed nothing, no
register and no flag of FST, and R holds its address. Its operands are still there. If
several apply, the highest number comes (NV first, NX last).

RTI would run the instruction again and raise the exception again. So the handler does one
of these:

- it writes a result of its own, adds the instruction's length to R, and RTI goes on after it;
- it changes the operands or the enable, and RTI tries again;
- it ends the program (THROW), as FORTH's will.

FST is there once, not a second time for interrupts: a device's handler that calculates
with floats saves it and sets it to 0. A task switch saves it if tasks use it differently.

## Stages

About five of its own (`cpu.md`, "The floating-point stages"), a new operation every tick;
divide and square root take about 30 ticks. **Other instructions run on** meanwhile; only one
that needs the result, or writes the same register, waits. With OF, UF or NX enabled the
processor holds for each operation instead, so that the exceptions stay precise.

## Proposed

- **Operations:** add, subtract, multiply, multiply-add (a * b + c), divide, square root,
  compare, conversion to and from integers. Floats of 32 bits are only converted, for
  loading and storing. Negate and absolute value change the sign bit only.
- a * b + c reads three registers: r0 .. r31 need a third read port, another copy in 2 block
  RAMs of 32 bits.

### The opcodes

14 of the free ones, laid out as the integer instructions:

| opcode | bytes | instruction | |
|---|---|---|---|
| 0x5A | 2 | byte 1 says which (below) | on the stack |
| 0xB0 .. 0xB3 | 3 | FADD2, FSUB2, FMUL2, FDIV2 | dst = dst op src |
| 0xB4 | 3 | FCMP2 | the flags of dst compared with src |
| 0xB5 | 3 | opx 00 FMIN2, 01 FMAX2 | |
| 0xB6 | 3 | the operations on one number, dst = op(src); byte 1 bits 7..6 and byte 2 bits 7..6 say which, as a number 0 .. 9 | |
| 0xF0 .. 0xF3 | 4 | FADD3, FSUB3, FMUL3, FDIV3 | dst = src1 op src2 |
| 0xF4 | 4 | opx 00 FMA3, 01 FMS3, 10 FNMA3 | dst = dst + src1 * src2; src1 * src2 - dst; dst - src1 * src2; rounded once |
| 0xF5 | 4 | opx 00 FMIN3, 01 FMAX3 | |

| 0xB6's number | name | |
|---|---|---|
| 0 | FSQRT | the square root |
| 1 | FNEG | the sign bit inverted |
| 2 | FABS | the sign bit 0 |
| 3 | ITOF | a signed 64-bit integer to a float |
| 4, 5, 6, 7 | FTOI, FTOIZ, FTOID, FTOIU | a float to a signed integer: nearest, towards 0, down, up |
| 8 | FWIDE | a 32-bit float (bits 31..0) to 64 bits |
| 9 | FNARROW | to a 32-bit float; the upper half 0 |

0x5A's byte 1: 0 .. 9 the same ten on T; 16 FADD, 17 FSUB, 18 FMUL, 19 FDIV (T = S op T,
pop S); 20 FCMP (S compared with T, both stay, as CMP); 21 FMIN, 22 FMAX (as FADD).

- All operands are in the register file (r0 .. r31, T, S, R, L).
- Only the compares change C Z N V.
- A 32-bit float in memory: LDRW, FWIDE; back: FNARROW, STRW.

      ; the sum of x[i] * y[i] in R; r1, r2 the addresses, r3 the count - 1
      l:  LDR     T, r1
          LDR     S, r2
          ADDI2   r1, 8
          ADDI2   r2, 8
          FMA3    R, S, T
          NEXT2   r3, l

## Open

1. The opcodes, as proposed above.
