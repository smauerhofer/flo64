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

## Proposed

- **Operations:** add, subtract, multiply, multiply-add (a * b + c), divide, square root,
  compare, conversion to and from integers. Floats of 32 bits are only converted, for
  loading and storing. Negate and absolute value change the sign bit only.
- **Stages:** about five (align, multiply, add, normalize, round), a new operation every
  tick; divide and square root about 30 ticks.
- **No exceptions:** infinity or NaN as the result, and a flag that stays.
- a * b + c reads three registers: r0 .. r31 need a third read port, another copy in 2 block
  RAMs of 32 bits.

## Open

1. How compare sets C Z N V, also for NaN.
2. Rounding modes, and very small numbers (denormals).
3. Whether other instructions run on while the FPU works.
4. The opcodes.
