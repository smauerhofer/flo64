# flo64

A 64-bit computer of my own, in Verilog, for the Sipeed Tang Console 138K
(Tang Mega 138K module, Gowin GW5AST-LV138PG484A).

flo64 is the successor of flo32 (`../flo32`, for the Tang Nano 20K): the same idea, a
pipelined processor made for FORTH, with 1 to 4 byte opcodes, 32 registers and a stack
machine's T, S and R, now with **64-bit registers** and a **32-bit memory interface**.
It takes advantage of the bigger board: 138,240 LUT4, 340 block RAMs, 298 DSP slices,
1 GB of DDR3 on a 32-bit bus, and an HDMI output that is to show **more than one
resolution**. The FORTH kernel is on the microSD card; a boot loader in the chip's block
RAM loads it into the DDR3.

## Where it stands

2026-12-21: a fresh start. Nothing is written yet but this README, the plan
(`docs/plan.md`) and the license. The first attempt (for the Tang Nano 20K, which did not
fit) is kept outside the repository, in `../flo64_old`, as a source of parts.

**Open decision:** the toolchain, Gowin EDA or the open tools (Yosys, nextpnr-himbaechel,
Apicula). See `docs/plan.md`, step 0.

## What is where (planned, as in flo32)

| folder | what |
|--------|------|
| `cpu` | the processor, one folder per pipeline stage (`stage1` .. `stage5`), `isa.md`, `cpu.md` |
| `cache` | the cache (32-byte lines, one DDR3 burst of 8 on the 32-bit bus) |
| `ddr3` | the DDR3 controller and its test on its own (`ddr3test`) |
| `display` | the video unit: several resolutions, text and graphics, sprites, blitter |
| `audio` | the sound (amplifier and HDMI) |
| `keyboard` | USB keyboard and mouse through a CH9350 module |
| `net` | Ethernet (LAN8720 on RMII) |
| `uart` | the serial port |
| `sdcard` | the microSD card and the SPI flash |
| `timer`, `extint`, `rtc` | timers, interrupt inputs, the DS3231 real-time clock |
| `computer` | the whole computer: top, pins (`top.cst`), the address map, the boot loader |
| `forth` | the FORTH kernel, on the SD card |
| `toolchain` | assembler, librarian, linker, image maker for flo64 (C#, .NET 10) |
| `docs` | the plan, and notes on putting images onto the board |

Each folder will have its test benches and a `Makefile.txt`: rename it to `Makefile`
(`mv Makefile.txt Makefile`) before running make.

## What you need

- A Sipeed Tang Console 138K, a USB-C cable, an HDMI monitor, a microSD card.
- Later: a CH9350 module (keyboard and mouse), optionally a LAN8720 module and a DS3231.
- The FPGA toolchain (to be decided), Icarus Verilog for the test benches, `make`,
  Python 3, the .NET 10 SDK for the toolchain.

## How it is written

With the help of Claude, the AI model made by Anthropic.

## License

MIT: the text is in the `LICENSE` file. Code from other people keeps its own terms; it
will be listed here as it comes in (as in flo32: parts from *Our Own 6502, Gate by Gate*
by Yves Robert, MIT).
