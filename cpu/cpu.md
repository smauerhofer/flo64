# flo64 CPU

**Status: route confirmed (2026-12-11): flo32 widened.** Nothing is built yet. Points marked
**[assumption]** are choices made for this draft that Stefan has not confirmed.

A 64-bit pipelined processor for the Tang Nano 20K (GW2AR-LV18QN88C8/I7): flo32's
processor (`flo32/cpu/cpu.md`) with a 64-bit datapath, in front of a cache with
256-bit lines over the chip's 8 MB SDRAM. The instruction set is in `isa.md`.

## The parameters the project fixes

| | |
|---|---|
| registers | 64 bits |
| register file | 32 x 64 bits (r0 .. r31), plus T, S, R, L |
| instructions | 1 to 4 bytes, the length in bits 7..6 of byte 0 |
| memory interface | 32 bits: the SDRAM's columns |
| cache line | 256 bits, 32 bytes |

## The pipeline

The same five stages as flo32, each in its own folder with its own test benches and
`Makefile.txt`:

| stage | name          | folder   | flo64 changes |
|-------|---------------|----------|---------------|
| 1     | fetch         | `stage1` | the instruction buffer holds a whole 32-byte line (256 bits); the PC is 64 bits, its low 32 bits sign-extended (`isa.md`, Addresses) |
| 2     | decode        | `stage2` | the register file 64 bits wide; constants sign-extended to 64; LITX, SHIH, the size 11 (cell) of LDR / STR |
| 3     | execute       | `stage3` | the ALU, flags, stack registers, TMPL / TMPH and forwarding at 64 bits; stacks step 8 |
| 4     | memory access | `stage4` | a 64-bit data port with 8 byte enables; byte, halfword, word and cell |
| 5     | writeback     | `stage5` | 64-bit writes |

`cpu.v` wires them together, as in flo32. One instruction a tick when nothing stalls.

### Stage 1: fetch

- The instruction buffer is one cache line, 32 bytes. Fetch reads the line once and
  hands decode one instruction a tick while the PC stays in it.
- Line port: `line_addr[31:5]`, `line_data[255:0]`, byte k of the line in bits
  8k+7 .. 8k.
- The line boundary rule of flo32 holds, with 32-byte lines (`isa.md`).
- Interrupts and exceptions are injected as INTR / EXC, as in flo32.
- **[assumption]** A second line buffer that prefetches the next line comes later
  (an open point of flo32 too).

### Stage 2: decode

- Register file: r0 .. r31 and T, S, R, L, 64 bits, two read ports and two write
  ports (W, W2), as flo32's `regfile.v`. In flo32 it is distributed RAM (RAM16SDP4);
  at 64 bits that is twice the cells. **[assumption: keep distributed RAM; if LUTs run
  short, move r0 .. r31 into block RAM with a tick of latency handled by the
  pre-decode]**
- The sequencer is unchanged (ROT, DROT, CONS, LPUSH, LPOP in steps). MUL and SMUL
  may become two steps (below).

### Stage 3: execute

- The ALU at 64 bits: the adder on the chip's carry chain, 64 cells long.
- **Multiplier [assumption]:** 64 x 64 -> 128 bits from four 32 x 32 products
  (four MULT36X36 of the 12 the chip has) and an adder, over two ticks: the sequencer
  issues MUL / SMUL as two steps, so the multiplier is off the critical path.
- PSP, RSP, FP, LSP, their limits and the interrupt banks: 64 bits, step 8.

### Stage 4: memory access

- The data port to the memory system is 64 bits with 8 byte enables: one cell is one
  access. The memory system splits nothing: a cell never crosses a line, as cells are
  aligned.
- The address map is in `isa.md` (Addresses): SDRAM through the cache, the 8 KB
  block RAM, the I/O range. Stage 4 decodes bits 31..0 and checks that bits 63..32 are
  copies of bit 31.

## The memory system

flo32's `cache/cache.v` and `cache/sdram.v`, with 32-byte lines.

- **Cache:** direct-mapped, write-back, write-allocate, as flo32. 512 lines of 32
  bytes = 16 KB **[assumption]**: the data in 8 block RAMs (512 x 32 bits each, one
  for each column of the line), the tags in 1. Processor side 64 bits; fetch reads
  the whole line (`cpu_rline`, 256 bits).
- **Addresses** (23 bits of SDRAM): tag bits 22..14, index 13..5, byte in line 4..0.
- **SDRAM:** 4 banks x 2,048 rows x 256 columns x 32 bits. A line is a burst of 8
  columns and never crosses a row (a row holds 32 lines). Address split, as flo32 but
  for 32-byte lines: row 22..12, bank 11..10, column / 8 9..5, byte 4..0.
- **The video port** and the write-through region for the screen stay as in flo32;
  the video unit's bursts move in units of 32 bytes.

## Clocks

**[assumption]** 42 MHz, as flo32: 126 MHz from the display's PLL, divided by 3.
flo32's core routes at about 55 MHz (Windows nextpnr: about 50); a 64-cell carry chain
and wider muxes cost some of the 25 % margin. If 42 MHz does not route, 31.5 MHz
(126 / 4) is the fallback; nothing else changes.

## Size

The risk of the design is the LUT count, not the speed. **[estimate, not measured]**

| | flo32 | flo64 (estimate) |
|---|---|---|
| core (five stages) | about 7,000 LUT4 | about 11,000 .. 13,000 LUT4 |
| block RAM | 8 .. 9 | about 15 (cache 9, boot RAM 4, video) |
| multipliers | 1 MULT36X36 | 4 MULT36X36 |

The chip has 20,736 LUT4 and 46 block RAMs. With the cache, the video unit, sound,
keyboard, SD card and the rest, the whole computer may not fit as flo32's does. So the
first step of the RTL is a size check: widen execute alone, `make size`, and see.
What could give room if needed: the register file in block RAM, LISP opcodes and
MIN / MAX in a second step of the sequencer, fewer peripherals at first.

## Build plan

1. Route confirmed: flo32 widened (2026-12-11). The [assumption] points are still open.
2. Size check: execute at 64 bits, synthesized alone.
3. Stage by stage, as flo32 was built: fetch with the 32-byte line, decode, execute,
   memory access, writeback; then the cache with 32-byte lines.
4. The toolchain: flo32's assembler and linker with the flo64 table (`flo64as`, ...).
5. The computer: boot loader in block RAM, FORTH kernel from the SD card.

No simulation is run unless asked for.

## Open points

- Everything marked [assumption].
- Prefetching the next line in fetch.
- Misaligned and unmapped address exceptions.
