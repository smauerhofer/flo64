# flo64: the performance counters

They show where the processor's time goes (2026-12-23; not built yet). They are flo32's
(`../../flo32/cpu/perf.v`) with more events, for the caches and the stack caches, and wide
enough never to go round in use.

## Registers

Base address `7000_4000`. CTRL has 32 bits (LDRW, STRW); the counters are read only, with LDR.
Each counts 48 bits (65 days at 50 MHz); bits 63..48 read 0.

| offset | register | |
|---|---|---|
| `0x00` | CTRL | bit 0 RUN: count (1 after reset); bit 1 CLEAR: writing 1 sets all counters to 0, it reads 0; bit 2 MAIN: count only while no interrupt's handler runs (LEVEL = 0) |

**Where each tick went.** Every tick counted is exactly one of the six kinds, so they add up
to TICKS:

| offset | counter | the ticks in which |
|---|---|---|
| `0x08` | TICKS | it counted |
| `0x10` | STEPS | execute passed on an instruction, or a step of a longer one |
| `0x18` | EMPTY | execute had no instruction: after a jump, a fault, or while fetch waits for a line |
| `0x20` | LUWAIT | execute waited for a value that a load just before it brings |
| `0x28` | XWAIT | execute itself needed more ticks: MUL, SMUL |
| `0x30` | MEMWAIT | stage 4 held the processor |
| `0x38` | SLEEP | WAIT waited for an interrupt |

If several fit, MEMWAIT counts.

**Parts of these:**

| offset | counter | the ticks in which |
|---|---|---|
| `0x40` | IMWAIT | part of EMPTY: fetch waited for an I-cache miss |
| `0x48` | DMWAIT | part of MEMWAIT: stage 4 waited for a D-cache miss |
| `0x50` | IOWAIT | part of MEMWAIT: stage 4 waited for a device |

**How often:**

| offset | counter | |
|---|---|---|
| `0x58` | INSTRS | instructions done. An UNEXT that goes on is not one: fetch does it at no cost |
| `0x60` | JUMPS | fetch was sent elsewhere by decode or execute: jumps and calls taken, RTI |
| `0x68` | STACKS | accesses to memory that a stack cache answered, pushes and pops too |
| `0x70` | LOADS | loads that no stack cache answered |
| `0x78` | STORES | stores that no stack cache took |
| `0x80` | IMISS | lines the I-cache lacked |
| `0x88` | DMISS | lines the D-cache lacked, for the program or for a stack cache |
| `0x90` | DWBACK | dirty lines the D-cache wrote to the DDR3 |
| `0x98` | SFILL | lines the stack caches read |
| `0xA0` | SSPILL | lines the stack caches wrote |
| `0xA8` | INTRS | interrupts taken; counts with MAIN = 1 too |

## Measuring

1. Write 3 to CTRL (CLEAR and RUN), or 7 to leave the handlers out.
2. Run the word.
3. Write 0 to CTRL: all counters stop in the same tick. Then read them.

They can be read while they run, too, but then not all at the same tick. The start and the
stop cost a few ticks themselves: measure an empty word and subtract it.

| the question | |
|---|---|
| ticks an instruction | TICKS / INSTRS (without SLEEP: (TICKS - SLEEP) / INSTRS) |
| does more cache help? | (IMWAIT + DMWAIT) / TICKS |
| do 4 lines a stack cache suffice? | SFILL and SSPILL against STACKS |
| would a register for the third cell help? (`cpu.md`, Ticks) | LUWAIT / TICKS: its upper bound |

With MAIN = 1 the handlers' ticks are left out, but not what they do to the caches: the
program may miss lines that a handler has pushed out.

FORTH gets flo32's words: `xt PERF` runs a word and shows the counts; `PERF-START`,
`PERF-STOP`, `PERF@`, `.PERF`.

## How

The processor gives one wire an event, through a register, so the counters are on no slow
path. They are plain adders in LUTs, 21 of 48 bits, about 1,000 LUTs: the DSP slices that
flo32 used are needed for MUL. A parameter leaves them out (CTRL and the counters then
read 0).
