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

## Proposed

- **Operations:** add, subtract, multiply, multiply-add (a * b + c), divide, square root,
  compare, conversion to and from integers. Floats of 32 bits are only converted, for
  loading and storing. Negate and absolute value change the sign bit only.
- **Stages:** about five (align, multiply, add, normalize, round), a new operation every
  tick; divide and square root about 30 ticks.
- a * b + c reads three registers: r0 .. r31 need a third read port, another copy in 2 block
  RAMs of 32 bits.

## Open

1. Whether other instructions run on while the FPU works.
2. The opcodes.
