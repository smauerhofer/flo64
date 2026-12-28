# flo64: the performance counters

They show where the processor's time goes (2026-12-23; built 2026-12-27, not yet on the board). They are flo32's
(`../../flo32/cpu/perf.v`) with more events, for the caches and the stack caches, and wide
enough never to go round in use.

## Registers

Base address `7000_4000`. CTRL has 32 bits (LDRW, STRW); the counters are read only, with LDR.
Each counts 48 bits (65 days at 50 MHz); bits 63..48 read 0.

| offset | register | |
|---|---|---|
| `0x00` | CTRL | bit 0 RUN: count (1 after reset); bit 1 CLEAR: writing 1 sets all counters to 0, it reads 0; bit 2 MAIN: count only while no interrupt's handler runs (LEVEL = 0) |

Other offsets and other widths read 0, and stores there do nothing. While they run, a load gives the count of 4 ticks before.

**Where each tick went.** Every tick counted is exactly one of the six kinds, so they add up
to TICKS:

| offset | counter | the ticks in which |
|---|---|---|
| `0x08` | TICKS | it counted |
| `0x10` | STEPS | execute passed on an instruction, or a step of a longer one |
| `0x18` | EMPTY | execute had no instruction: after a jump, a fault, or while fetch waits for a line |
| `0x20` | LUWAIT | execute waited for a value that a load just before it brings |
| `0x28` | XWAIT | execute itself needed more ticks: MUL, SMUL; or it waited for a result of the FPU |
| `0x30` | MEMWAIT | stage 4 held the processor |
| `0x38` | SLEEP | WAIT waited for an interrupt |

If several fit, MEMWAIT counts. The tick of a fault counts as EMPTY: it throws away what is in execute.
Reading ST or TMPL, the FPU's exceptions being tried and a jump to a sum are XWAIT, too.

**Parts of these:**

| offset | counter | the ticks in which |
|---|---|---|
| `0x40` | IMWAIT | part of EMPTY: fetch waited for an I-cache miss (two ticks earlier: so long a gap takes to execute) |
| `0x48` | DMWAIT | part of MEMWAIT: stage 4 waited while the D-cache worked with the DDR3 for it: for a line that it lacked, or until an older one was gone |
| `0x50` | IOWAIT | part of MEMWAIT: an access to a device waited, and not for the DDR3 (DMWAIT). The older stores go first |

**How often:**

| offset | counter | |
|---|---|---|
| `0x58` | INSTRS | instructions done; also the SKIP that the assembler puts at a line's end. Not one that failed: it counts when it runs again |
| `0x60` | JUMPS | fetch was sent elsewhere by decode or execute: jumps and calls taken, RTI, interrupts, exceptions (a failing load or store: twice). Not a RET, UNEXT or SKIP that fetch takes itself |
| `0x68` | STACKS | accesses to memory that a stack cache answered, pushes and pops too |
| `0x70` | LOADS | loads that no stack cache answered, from devices too |
| `0x78` | STORES | stores that no stack cache took, to devices too |
| `0x80` | IMISS | lines the I-cache lacked |
| `0x88` | DMISS | lines the D-cache asked the DDR3 for, for the program or a stack cache; those of the write-through region too, not those for the I-cache |
| `0x90` | DWBACK | dirty lines that the D-cache threw out |
| `0x98` | SFILL | lines the stack caches read |
| `0xA0` | SSPILL | lines the stack caches wrote |
| `0xA8` | INTRS | device interrupts taken; counts with MAIN = 1 too |

## Measuring

1. Write 3 to CTRL (CLEAR and RUN), or 7 to leave the handlers out.
2. Run the word.
3. Write 0 to CTRL: all counters stop in the same tick. Then read them.

The store that starts them is counted as an instruction and a store, the one that stops them is not.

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

FORTH has flo32's words (`../forth/float.md`): `xt PERF` runs a word and shows the counts; `PERF-START`,
`PERF-STOP`, `PERF@`, `.PERF`.

## How it is built

`perf.v`, and `perf_tb.v`, its test. The processor and the caches give it the wires of a tick through a register, a tick later it is worked out what they say, and
then it is counted: so the counters are on none of the processor's slow ways.

Each counter has 6 bits of its own and 48 in LUT RAM. **One adder goes round** and adds one counter's 6 bits to its 48 in each tick; every counter's turn comes at
the latest after 32 ticks, and 6 bits last for 63. A load is such a turn, too, and so it is right to the tick. That takes much less logic than 21 adders of 48
bits, and none of the DSP slices that flo32 used: 451 LUTs, 48 ALUs, 24 LUT RAMs and 238 registers, after synthesis.

The parameter `ON` (`PERF` of `computer.v`) = 0 leaves them out: then everything reads 0.

### Tested

- `make test` in `stage1` (`test-perf1` to `4`): random events, stores, loads and resets against a model with plain counters, written from this page; now and then
  a counter jumps ahead, so that the upper bits move. 21 mistakes put in on purpose are all found.
- `make test` in `../computer`: the test program's checks (below), and the bench counts by itself from the processor's wires, over the whole test program, and
  compares each counter.
- The test program (`../computer/computer.md`): after all its tests the six kinds must add up to TICKS. Then a loop of 100 rounds with known counts: 302 instructions,
  99 jumps, 100 loads, 1 store, 100 ticks LUWAIT.

What it says about the test program itself, in the simulation: 742,000 ticks for 348,000 instructions, 2.1 each; 29 % of the ticks were MEMWAIT, half of
that for devices.
