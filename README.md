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

**Memory:** the 1 GB of DDR3 on the module is the processor's primary memory, behind
the cache (32-byte lines, one DDR3 burst a line). There is no second memory: the SDRAM option was dropped.

## Where it stands

2026-12-21: a fresh start. The first attempt (for the Tang Nano 20K, which did not
fit) is kept outside the repository, in `../flo64_old`, as a source of parts. The Tang
Console 138K is ordered, not here yet.

**Toolchain:** Gowin EDA 1.9.11.03 Education, from the MINGW64 shell through `gw_sh`
(`docs/plan.md`, step 0). Icarus Verilog for the test benches, openFPGALoader to load
the board.

2026-12-23: the instruction set, the processor, the address map and every device have a
description (the table below), checked against each other. The processor's first part, the ALU,
shifter, flags, conditions, multiplier, forwarding and stack pointers of `cpu/stage3`, is written and simulated, and
Gowin gives its size and speed (`cpu/cpu.md`, "What is built"). Not yet on the board.

The first test is `hello`: "flo64" on the serial port once a second. Its test bench
passes, and `gw_sh` builds it for the GW5AST-138C (2026-12-21): synthesis, place and
route and `impl/pnr/hello.fs` without errors. Not yet on the board.

The one warning left, PR1014 ("generic routing resource will be used to clock signal"),
means the oscillator's pin V22 does not reach a global clock line directly. Harmless at
these speeds; the computer will take its clocks from a PLL fed by V22.

| file | what |
|------|------|
| `hello/hello.v` | sends "flo64", CR, LF once every second, 115,200 baud |
| `hello/top.v`, `hello/top.cst`, `hello/top.sdc` | the Console's clock (V22, 50 MHz), button (AB13), serial port (U15) |
| `hello/build.tcl` | Gowin EDA without the GUI: `gw_sh build.tcl` -> `impl/pnr/hello.fs` |
| `hello/hello_tb.v` | the test bench: receives the message twice and checks it |
| `hello/Makefile` | `make sim`, `make board`, `make load`, `make clean` |
| `cpu/isa.md` | the instruction set |
| `cpu/cpu.md` | the processor's design: pipeline, checks, stack caches, caches; what is built |
| `cpu/stage3` | execute's parts: `alu.v`, `shifter.v`, `count.v`, `cond.v`, `flags.v`, `mul.v`, forwarding `forward.v`, its registers `sread.v`, `stackregs.v`, `limits.v`, `status.v`, `specials.v`; tested by `stage3_tb.v` with `model.py` and by `regs_tb.v`; `make test`, `make timing` |
| `computer/board.md` | the board's registers: version, clock, buttons, LEDs (not built yet) |
| `spi/spi.md`, `i2c/i2c.md` | the SPI buses, the SD card and the flash; the I2C buses (not built yet) |
| `cpu/irqc.md`, `extint/extint.md` | the interrupt controller and the interrupt inputs (not built yet) |
| `cpu/fpu.md` | floating point: numbers, status, exceptions, special results (not built yet) |
| `cpu/perf.md` | the performance counters (not built yet) |
| `keyboard/keyboard.md` | the keyboard and the mouse (not built yet) |
| `audio/audio.md` | the sound (not built yet) |
| `net/net.md` | Ethernet (not built yet) |
| `timer/timer.md` | the timers and the 64-bit count of the clock (not built yet) |
| `uart/uart.md` | the serial ports: registers, FIFOs, interrupt (not built yet) |
| `computer/address-map.md` | the address map: DDR3, boot RAM, the devices |
| `display/video.md` | the video unit's design: modes, layers, sprites, copper, registers (not built yet) |
| `display/blitter.md` | the blitter's design: operations, the command queue, registers (not built yet) |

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
| `spi` | the two SPI buses, the microSD card and the SPI flash |
| `i2c` | the two I2C buses |
| `timer`, `extint` | timers, interrupt inputs |
| `computer` | the whole computer: top, pins (`top.cst`), the address map, the boot loader |
| `forth` | the FORTH kernel, on the SD card |
| `toolchain` | assembler, librarian, linker, image maker for flo64 (C#, .NET 10) |
| `docs` | the plan, and notes on putting images onto the board |

Each folder will have its test benches and a `Makefile`, edited directly, in place.
`CLAUDE.md` has the working rules for Claude.

## What you need

- A Sipeed Tang Console 138K, a USB-C cable, an HDMI monitor, a microSD card.
- Later: a CH9350 module (keyboard and mouse), optionally a LAN8720 module and a DS3231.
- Gowin EDA (Education edition, free; `IDE/bin` on the PATH for `gw_sh`), the OSS CAD
  Suite for Icarus Verilog and openFPGALoader, `make`, Python 3, the .NET 10 SDK for the
  toolchain.
- On Windows: Zadig, to give the board debugger's Interface 0 the WinUSB driver
  (openFPGALoader); Interface 1 keeps the FTDI driver (the COM port).

## How it is written

With the help of Claude, the AI model made by Anthropic.

## License

MIT: the text is in the `LICENSE` file. Code from other people keeps its own terms; it
will be listed here as it comes in (as in flo32: parts from *Our Own 6502, Gate by Gate*
by Yves Robert, MIT).
