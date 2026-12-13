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
- The PC register (`stage1/pc.v`) holds 32 bits, with a 32-bit adder; the 64-bit PC
  is them sign-extended (canonical). A jump to a non-canonical address lands on the
  canonical one with the same low 32 bits.
- Line port: `line_addr[31:5]`, `line_data[255:0]`, byte k of the line in bits
  8k+7 .. 8k.
- The line boundary rule of flo32 holds, with 32-byte lines (`isa.md`).
- Interrupts and exceptions are injected as INTR / EXC, as in flo32.
- **[assumption]** A second line buffer that prefetches the next line comes later
  (an open point of flo32 too).

### Stage 2: decode

- Register file (`stage2/regfile.v`): r0 .. r31 and T, S, R, L, 64 bits, two read
  ports and two write ports (W, W2), as flo32's. **r0 .. r31 are in block RAM** (4
  blocks, one 32 x 64 copy per read port; decided 2026-12-11). A block RAM reads at the
  edge, so decode gives it the selector it will have after the edge (`a_nsel`,
  `b_nsel`: the pre-decode's next value, picked by `f_load` / `advance`), and a write
  at that same edge is passed through from a register (`byp_a`, `w_q`). T, S, R, L stay
  in flip-flops. `f_load` and `advance` now reach a block RAM's address: watch that
  path in timing.
- The sequencer: ROT, DROT, CONS, LPUSH, LPOP as in flo32; new two-step
  instructions MUL, SMUL, ABS, MIN2 .. MAXU2, MIN3 .. MAXU3 (`isa.md`, Trimmed).

### Stage 3: execute

- The ALU at 64 bits: the adder on the chip's carry chain, 64 cells long.
- **Multiplier [assumption]:** 64 x 64 -> 128 bits from four 32 x 32 products
  (four MULT36X36 of the 12 the chip has) and an adder, over two ticks: the sequencer
  issues MUL / SMUL as two steps, so the multiplier is off the critical path.
  (`stage3/mul.v` does this with the MULT36X36's output registers.)
- PSP, RSP, FP, LSP and the interrupt banks: 64 bits, step 8. The stack limits: 32
  bits (only bits 31..3 of the pointers are checked).
- ABS, MIN .. MAXU: the second step selects in execute (`d_res` 9, 10).

### Stage 4: memory access

- The data port to the memory system is 64 bits with 8 byte enables: one cell is one
  access. A store puts its byte, halfword or word in every lane and picks
  them with `d_be`; a load takes its lane (`stage4/memaccess.v`). The memory system splits nothing: a cell never crosses a line, as cells are
  aligned.
- The address map is in `isa.md` (Addresses): SDRAM through the cache, the 16 KB
  block RAM, the I/O range. Stage 4 gives the bus bits 31..0 and checks that bits
  63..32 are copies of bit 31: a non-canonical address goes nowhere (no access, a load
  reads 0).

## The memory system

flo32's memory system with 32-byte lines and a 64-bit data port (written 2026-12-11,
not simulated): `cache/cache.v`, `cache/sdram.v`, and in `stage4` the bus
`membus.v`, the block RAM `bram.v` and `memsys.v`, which puts them together.

- **The bus** (`membus.v`): as flo32's. Two masters, stage 4 (64-bit cells, `d_be`
  8 bits) before fetch (32-byte lines, `line_addr[31:5]`); an access is never broken
  off. Three slaves picked by bits 31..0: the cache, the block RAM, the I/O. They
  answer with a whole line; stage 4 takes its cell with `d_addr[4:3]`.
- **The block RAM** (`bram.v`): a line (256 bits) wide, 16 KB at 0xF000_0000 (8
  blocks; 8 KB would take the same 8). `BRAM_INIT`: one line per row, 64 hex digits.
- **The I/O port** is 64 bits, as stage 4's (Stefan, 2026-12-11): `io_be` 8 bits,
  `io_wdata` and `io_rdata` 64 bits, the aligned cell that holds `io_addr`. Every
  load and store size works on the I/O. flo32's devices get adapted when the computer
  is written: a device puts its value in its own lanes of the cell and looks at
  `io_be` (a byte, halfword or word store comes in every lane).

- **Cache:** direct-mapped, write-back, write-allocate, as flo32. 512 lines of 32
  bytes = 16 KB **[assumption]**: the data in 8 block RAMs (512 x 32 bits each, one
  for each column of the line), the tags in 1. Processor side 64 bits; fetch reads
  the whole line (`cpu_rline`, 256 bits).
- **Addresses** (23 bits of SDRAM): tag bits 22..14, index 13..5, byte in line 4..0.
- **SDRAM:** 4 banks x 2,048 rows x 256 columns x 32 bits. A line is a burst of 8
  columns and never crosses a row (a row holds 32 lines). Address split, as flo32 but
  for 32-byte lines: row 22..12, bank 11..10, column / 8 9..5, byte 4..0.
- **The video port** and the write-through region for the screen stay as in flo32
  (the write-combining buffer is now one 32-byte line); the video unit's bursts move
  in units of 32 bytes (`vid_addr[22:5]`, `vid_count` 1 .. 32, a READ of 8 every 8
  ticks). Mode register: burst of 8.
- **Timing at 42 MHz** (from the controller's constants): a line read takes 12 ticks
  of the SDRAM, a write 12; a hit is 2 ticks, as flo32.
- **Size** (yosys 0.33, `-nowidelut`, `make size` in `cache`, `make size-memsys` in
  `cpu`): the cache with the SDRAM controller 2,742 LUT, 250 ALU, 1,043 FF, 9 BSRAM;
  the whole memory system (bus, block RAM, cache) **3,345 LUT, 234 ALU, 1,045 FF,
  17 BSRAM** (with the 64-bit I/O port; 3,375 with the 32-bit one, which needed
  a multiplexer for the halves). Stefan's run with yosys 0.71: **2,500 LUT, 147 ALU,
  1,049 FF, 16 SPX9 + 1 DPX9B**, CHECK clean. flo32's through the same yosys: 1,235 LUT, 216 ALU, 668 FF, 9 BSRAM.
  The 256-bit paths (the merge of a write into the line, the line written back, the
  bus's line multiplexer, the write-combining buffer) take most of it.
  Core and memory system together, both with 0.71: 11,706 + 2,500 = **14,206 of
  20,736 LUT (69 %)**; about 6,500 LUT are left for the devices and the video unit.

## Clocks

**[assumption]** 42 MHz, as flo32: 126 MHz from the display's PLL, divided by 3.
flo32's core routes at about 55 MHz (Windows nextpnr: about 50); a 64-cell carry chain
and wider muxes cost some of the 25 % margin. If 42 MHz does not route, 31.5 MHz
(126 / 4) is the fallback; nothing else changes.

## Size

The risk of the design is the LUT count, not the speed.

**Measured 2026-12-11** (`stage3`, `make size` and `make size-execute`; yosys 0.33,
`synth_gowin -nowidelut`, LUT1 .. LUT4 added up; flo32's files through the same yosys
for comparison):

| | flo32 | flo64 | factor |
|---|---|---|---|
| ALU alone (`alu.v`, `mul.v`) | 1,425 LUT, 150 ALU, 1 MULT36X36 | 3,173 LUT, 407 ALU, 4 MULT36X36 | 2.2 |
| execute, the whole stage 3 | 4,193 LUT, 613 ALU, 1,047 FF | 8,181 LUT, 1,338 ALU, 1,975 FF | 1.95 |
| decode, the whole stage 2 | 2,847 LUT, 180 ALU, 32 RAM16SDP4 | 4,384 LUT, 244 ALU, 4 BSRAM (SDPX9) | 1.54 |
| the core, stages 1 .. 5 (`cpu.v`) | 7,426 LUT, 825 ALU, 1,599 FF, 32 RAM16SDP4 | **12,414 LUT, 1,262 ALU, 2,623 FF, 4 BSRAM, 4 MULT36X36** (trimmed) | 1.67 |

Stefan's run of the whole core with yosys 0.71: **11,706 LUT, 1,186 ALU, 2,623 FF, 4 SDPX9B,
4 MULT36X36**, CHECK clean (56 % of the chip's 20,736 LUT).

After the trims Stefan chose (2026-12-11, `isa.md`, Trimmed to save LUTs):

| | flo64 before | flo64 trimmed |
|---|---|---|
| execute, the whole stage 3 | 8,181 LUT, 1,338 ALU, 1,975 FF | **7,443 LUT, 986 ALU, 1,655 FF** |

Stefan's runs with yosys 0.71 (Windows): untrimmed 8,613 LUT, 1,366 ALU, 4 MULT36X36;
**trimmed 7,762 LUT, 1,015 ALU**. The two versions of yosys count differently: compare
numbers from one version only.

Decode (stage 2) at 64 bits with r0 .. r31 in block RAM: 4,384 LUT, 244 ALU, 4 BSRAM
(yosys 0.33); Stefan's run with 0.71: **4,094 LUT, 167 ALU, 4 SDPX9B**, CHECK clean.
The same with distributed RAM: 4,368 LUT and 64 RAM16SDP4 (the chip builds those from
its LUTs), so the block RAM frees those 64 RAM16SDP4 for 4 of the 46 BSRAM blocks.

What each part cost at 64 bits (0.33, taken out one at a time from the untrimmed
stage): the stack limits at 64 bits 1,084 LUT, 553 ALU, 719 FF; ABS and MIN .. MAXU
284 LUT, 64 ALU; the whole multiplier (MUL, SMUL) 410 LUT, 128 ALU; CLZ and PCNT 78 LUT.

Before the trims execute doubled. The other four stages of flo32 take 3,233 LUT; they are mostly
control and grow less, but the register file doubles (64 RAM16SDP4 instead of 32).
**The whole flo64 core, measured: 11,706 LUT** (Stefan's yosys 0.71; 12,414 with 0.33,
`make size` in `cpu`) of the chip's 20,736 (56 %), before the cache, the video unit and the devices: execute 7,443 + decode 4,384
+ fetch, memory access and writeback (386 LUT in flo32; say 700 at 64 bits).

So the whole computer of flo32 will not fit at 64 bits as it is. Ways to make room,
roughly in order of how much they give:

- done: the multiplier in two ticks; ABS, MIN .. MAXU as sequencer steps; the stack
  limits at 32 bits;
- done: the register file in block RAM;
- fewer devices in the first computer (sound, Ethernet, RTC later).

Only routed numbers count in the end (`nextpnr`); these are synthesis counts, which is
how flo32's notes compared sizes too.

## Build plan

1. Route confirmed: flo32 widened (2026-12-11). The [assumption] points are still open.
2. Size check: execute at 64 bits, synthesized alone. **Done** (`stage3`, see Size).
   Decode at 64 bits with the register file in block RAM: **done** (`stage2`).
   Fetch, memory access, writeback and `cpu.v` at 64 bits: **done**, the whole core
   synthesized (11,706 LUT with 0.71).
3. The cache with 32-byte lines and the memory bus (`memsys.v`): **written**
   2026-12-11, synthesized (2,500 LUT with 0.71, 3,345 with 0.33). The test benches of flo32's stages
   and of the cache, ported to 64 bits, when Stefan asks for simulation.
4. The toolchain: flo32's assembler and linker with the flo64 table (`flo64as`, ...).
5. The computer: boot loader in block RAM, FORTH kernel from the SD card.

No simulation is run unless asked for.

## Open points

- Everything marked [assumption].
- Prefetching the next line in fetch.
- Misaligned and unmapped address exceptions.
