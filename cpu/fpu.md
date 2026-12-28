# flo64: floating point

The processor has a floating-point unit (FPU) with stages of its own beside execute, and a divider for
floats and whole numbers (`fpu/fpu.v`, `fpu/divide.v`; built and simulated 2026-12-24, not yet on the board). The
instructions are in `isa.md`, "Floating point"; the pipeline in `cpu.md`, "The floating-point stages".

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
| bit 1 | bit 9 | UF | 17 | too small, and rounded: the exact result lies below the smallest normal number |
| bit 2 | bit 10 | OF | 18 | too big |
| bit 3 | bit 11 | DZ | 19 | a number divided by 0 |
| bit 4 | bit 12 | NV | 20 | invalid: 0/0, infinity - infinity, the root of a negative number, an integer too big for its 64 bits |

- **Enable = 0:** the flag is set and stays until a program clears it. The result is what
  IEEE says: the rounded number, infinity, or NaN.
- **Enable = 1:** the instruction raises the exception instead.

### The exceptions

As every exception (`isa.md`), they are precise: the instruction has changed nothing, no
register and no flag of FST, and R holds its address. Its operands are still there. If
several apply, the highest number comes (NV first, NX last), before an exception of the instruction's own pop.

RTI would run the instruction again and raise the exception again. So the handler does one
of these:

- it writes a result of its own, adds the instruction's length to R, and RTI goes on after it;
- it changes the operands or the enable, and RTI tries again;
- it ends the program (THROW), as FORTH's will.

FST is there once, not a second time for interrupts: a device's handler that calculates
with floats saves it and sets it to 0. A task switch saves it if tasks use it differently.

## Stages

Six of its own (`cpu.md`, "The floating-point stages"), a new operation every tick. What an instruction takes until
another one can use its result:

| | ticks |
|---|---|
| FADD, FSUB, FMUL, the conversions | 8 |
| FMA3, FMS3, FNMA3 | 9; two steps in execute, so a new one every 2 ticks |
| FDIV, FSQRT | 43, 41; one at a time |
| FNEG, FABS, FCMP, FMIN, FMAX | 2, in execute |

**Other instructions run on** meanwhile; only one that needs the result, or writes the same register, waits.

**With exceptions enabled** the processor first tries the operation, and only then does it: that keeps the exceptions
precise. With only NV or DZ enabled the trial ends in the FPU's first stage, 3 ticks more for each
operation, and others still run on. With OF, UF or NX it goes through all stages, and the processor holds for it.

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

## In software

Sine, logarithm, reading and printing floats and the like are in FORTH: `../forth/float.md`.

## Tested

- `fpu/fp_model.py` has every operation with whole numbers only, exact to the last bit. It gives the same as the PC's own
  floats in 469,000 random calculations (not FMA3: the PC's Python has none).
- `fpu/fpu_tb.v` (`make -j7 test` in `fpu`): 240,000 operations against the model, one behind the other, some killed, some tried
  first; many with denormals, ties, results near the largest and the smallest number.
- In the processor: `cpu.md`, "What is built".
