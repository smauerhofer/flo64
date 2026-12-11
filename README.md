# flo64

A 64-bit computer of my own, in Verilog, for the Sipeed Tang Nano 20K.

flo64 is the 64-bit successor of flo32 (`../flo32`): the same idea, a pipelined
processor with 1 to 4 byte opcodes, 32 registers and a stack machine's T, S and R, made
for FORTH, with 64-bit registers and 256-bit cache lines. The FORTH kernel is on the
microSD card; the boot loader in the chip's block RAM loads it into the SDRAM.

## Where it stands

2026-12-11: design. The route is confirmed (flo32 widened to 64 bits); no Verilog yet.

| file | what |
|------|------|
| `cpu/isa.md` | the instruction set: flo32's, widened to 64 bits, with every change listed |
| `cpu/cpu.md` | the processor: pipeline, memory system, clocks, size, build plan |

## What is where (planned, as in flo32)

| folder | what |
|--------|------|
| `cpu` | the processor, one folder per pipeline stage (`stage1` .. `stage5`) |
| `cache` | the cache (32-byte lines) and the SDRAM controller |
| `computer` | the whole computer, the address map, the boot loader |
| `forth` | the FORTH kernel, on the SD card |
| `toolchain` | assembler, linker, image maker for flo64 |

Each folder will have its test benches and a `Makefile.txt`: rename it to `Makefile`
(`mv Makefile.txt Makefile`) before running make.

## What you need

- A Sipeed Tang Nano 20K, a USB-C cable, a microSD card (later: HDMI monitor, keyboard).
- The OSS CAD Suite (Yosys, nextpnr, `gowin_pack`, openFPGALoader, Icarus Verilog).
- `make`; the toolchain will need the .NET SDK, as flo32's.

## How it is written

With the help of Claude, the AI model made by Anthropic.
