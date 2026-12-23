# flo64: floating point

The processor gets a floating-point unit (FPU) with stages of its own beside execute
(2026-12-23). The design is settled; nothing is built yet. The instructions are in `isa.md`,
"Floating point"; the pipeline in `cpu.md`, "The floating-point stages".

## The numbers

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

The third operand of a multiply-add needs a third read port for r0 .. r31: one more copy, in
2 block RAMs.

## Special results

| case | result, when the exception is not enabled |
|---|---|
| any operation with a NaN, or an invalid one | the NaN `$7FF8_0000_0000_0000`, always the same |
| minimum, maximum with one NaN | the other number |
| too big | infinity with the sign |
| a number divided by 0 | infinity with the sign |
| a float too big for a 64-bit integer | the largest or the smallest integer; NV |
| NaN to an integer | 0; NV |

A quiet NaN going through an operation sets no flag, nor does a compare with one; a
signalling NaN (the mantissa's top bit is 0) sets NV.

## Later

Sine, logarithm, reading and printing floats and the like are software, in FORTH.
