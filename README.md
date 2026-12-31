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
description (the table below), checked against each other. Of the processor, fetch (`cpu/stage1`),
decode (`cpu/stage2`), execute (`cpu/stage3`) and memory access with the stack caches and the boot
RAM (`cpu/stage4`) are written, connected
(`cpu/cpu.v`) and simulated with random machine code, and Gowin gives their size and speed
(`cpu/cpu.md`, "What is built"). The FPU and the divider (`cpu/fpu`) are in it. The I-cache and the D-cache (`cache`) and the DDR3 with
Gowin's controller (`ddr3`), the interrupt controller (`cpu/irqc.v`), the timers (`timer`), the microSD card and SPI bus 0 (`spi`) are there since 2026-12-24, the SPI flash and the keyboard with the mouse (`keyboard`) since 2026-12-25, SPI bus 1, the two I2C buses (`i2c`), the interrupt inputs (`extint`) and UART1 to 8 (`uart`) since 2026-12-26. `computer` puts
it all together with the boot RAM and a serial port and has a test program (`computer/computer.md`) and, since 2026-12-25, the
boot loader (`computer/boot.md`): it starts a program from the SD card, the SPI flash or the serial port.
It is simulated, and its bitstream reaches 51.2 MHz.
Not yet on the board.

The first test is `hello`: "flo64" on the serial port once a second. Its test bench
passes, and `gw_sh` builds it for the GW5AST-138C (2026-12-21): synthesis, place and
route and `impl/pnr/hello.fs` without errors. Not yet on the board. Its button is S1 at AA13 since
2026-12-25, so `make board` there makes the bitstream anew.

The one warning left, PR1014 ("generic routing resource will be used to clock signal"),
means the oscillator's pin V22 does not reach a global clock line directly. Harmless at
these speeds; the computer will take its clocks from a PLL fed by V22.

**When the board is there: `docs/first-day.md`**, step by step.

| file | what |
|------|------|
| `docs/first-day.md` | the board's first day: what to load in which order, what must be seen, what to write down |
| `hello/hello.v` | sends "flo64", CR, LF once every second, 115,200 baud |
| `hello/top.v`, `hello/top.cst`, `hello/top.sdc` | the Console's clock (V22, 50 MHz), button (AA13), serial port (U15) |
| `hello/build.tcl` | Gowin EDA without the GUI: `gw_sh build.tcl` -> `impl/pnr/hello.fs` |
| `hello/hello_tb.v` | the test bench: receives the message twice and checks it |
| `hello/Makefile` | `make sim`, `make board`, `make load`, `make clean` |
| `cpu/isa.md` | the instruction set |
| `cpu/cpu.md` | the processor's design: pipeline, checks, stack caches, caches; what is built |
| `cpu/control.vh` | the control word between decode and execute |
| `cpu/cpu.v` | the processor: its stages connected; ports for code, data and the devices |
| `cpu/bus.v` | sends the processor's accesses to the boot RAM or the caches |
| `cpu/stage1` | fetch: `fetch.v` with the line store; the tests of the whole processor: `cpu_tb.v` (random machine code), `ticks_tb.v` (what jumps cost, code that a program writes); `make test`, `make timing` |
| `cpu/stage2` | decode: `decode.v` with the decoder `decoder.v`, what must be known a tick earlier `predecode.v`, the constants `constants.v`, the steps of long instructions `sequencer.v`, the register file `regfile.v`; the test of decode, execute and the checks on random machine code: `pipe_tb.v`, `code.py`, `check_trace.py`; `make test`, `make timing` |
| `cpu/stage4` | memory access: the checks `check.v`, the store buffer and the ports `memaccess.v`, the stack caches `stackcache.v`, the boot RAM `bootram.v`; the tests `bootram_tb.v` and `stackcache_tb.v`, both in `make test` of `cpu/stage1` |
| `cpu/stage3` | execute, `execute.v`, and its parts: `alu.v`, `shifter.v`, `count.v`, `cond.v`, `flags.v`, `mul.v`, forwarding `forward.v`, its registers `sread.v`, `stackregs.v`, `limits.v`, `status.v`, `specials.v`; tested by `stage3_tb.v` with `model.py` (the ALU in Python: `alu_model.py`) and by `regs_tb.v`; `make test`, `make timing` |
| `cache/cache.md` | the I-cache and the D-cache, the write buffer, the write-through region; `make test`, `make speed` |
| `ddr3/ddr3.md` | the DDR3: Gowin's controller, its settings and pins, `ddr3.v`; the test of the whole 1 GB on the board; `make test`, `make board`, `make load` |
| `computer/computer.md` | the computer so far: the processor, the boot RAM, the caches, the DDR3, the interrupt controller, the timers, the SD card, the two SPI buses, the SPI flash, the two I2C buses, the interrupt inputs, the keyboard with the mouse, UART0 to UART8, the video unit, the blitter, the sound, Ethernet, the performance counters; the test program `test.s` and its small assembler `asm.py`; `make test`, `make board`, `make load` |
| `computer/boot.md` | the boot loader `boot.s`, the image it loads (`image.py`), sending one over the serial port (`send.py`), a first one (`hello.s`); `make test-boot`, `make send`, `make burn-image` |
| `computer/board.md` | the board's registers: version, clock, buttons, LED (not yet built: the buttons' interrupt) |
| `spi/spi.md`, `i2c/i2c.md` | the SPI buses, the SD card and the flash: `spi.v`, `make -j4 test` (built for the card, both buses and the flash); the I2C buses: `i2c.v`, `make -j4 test` |
| `cpu/fpu` | the FPU `fpu.v` with FST and the registers that wait, the divider `divide.v`; their test `fpu_tb.v` and the exact model `fp_model.py`; `make -j7 test` |
| `cpu/irqc.md` | the interrupt controller, `irqc.v`; its test `irqc_tb.v` runs in `make test` of `cpu/stage1` |
| `extint/extint.md` | the interrupt inputs: `extint.v`; `make -j4 test` |
| `cpu/fpu.md` | floating point: numbers, status, exceptions, special results |
| `cpu/perf.md` | the performance counters: `perf.v`; its test `perf_tb.v` runs in `make test` of `cpu/stage1` |
| `keyboard/keyboard.md` | the keyboard and the mouse through a CH9350 module: `keyboard.v`; `make -j5 test` |
| `audio/audio.md` | the sound, for the speaker and HDMI: `sound.v`, `speaker.v`; `make -j9 test` |
| `audio/mp3.md` | the MP3 decoder: `mp3.v` with `mp3stream.v` and `mp3filter.v`, and its model `mp3model.c`; `make -j8 mp3` |
| `picture/jpeg.md` | the picture decoder (JPEG): `jpeg.v` with `jpegstream.v`, `transform.v`, `pixels.v` and `jpegwrite.v`, and its model `jpegmodel.c`; `make -j9 test` |
| `net/net.md` | Ethernet with a LAN8720 module: `eth.v`, `rmii_rx.v`, `rmii_tx.v`; wiring; `make -j8 test` |
| `timer/timer.md` | the timers and the 64-bit count of the clock: `timer.v`; `make -j4 test` |
| `uart/uart.md` | the nine serial ports: registers, FIFOs, interrupt, pins; `uart.v`, `uarts.v`, `make -j2 test` |
| `computer/address-map.md` | the address map: DDR3, boot RAM, the devices |
| `display/video.md` | the video unit's design: modes, layers, sprites, copper, registers, how it is built; all of it built, with the sound on HDMI, and a test picture (`make board`); `make -j9 test` (with Verilator and WSL) |
| `display/blitter.md` | the blitter: operations, the command queue, registers, how it is built; `make -j2 blits`, `make speed` in `display` |

## What is where (planned, as in flo32)

| folder | what |
|--------|------|
| `cpu` | the processor, one folder per pipeline stage (`stage1` .. `stage5`), `isa.md`, `cpu.md` |
| `cache` | the I-cache and the D-cache (32-byte lines, one DDR3 burst of 8 on the 32-bit bus) |
| `ddr3` | the DDR3 controller and its test on its own (`ddr3test`) |
| `display` | the video unit: several resolutions, text and graphics, sprites, blitter |
| `audio` | the sound (amplifier and HDMI) |
| `keyboard` | USB keyboard and mouse through a CH9350 module |
| `net` | Ethernet (LAN8720 on RMII) |
| `uart` | the nine serial ports |
| `spi` | the two SPI buses, the microSD card and the SPI flash |
| `i2c` | the two I2C buses |
| `timer`, `extint` | timers, interrupt inputs |
| `computer` | the whole computer: top, pins (`top.cst`), the address map, the boot loader |
| `forth` | the FORTH kernel, on the SD card (`forth/forth.md`): the core, its peephole, the tasks, the card and its blocks, the screen and the keyboard, the word lists, the directories, the assembler in FORTH (`forth/assembler.md`) and the block editor (`forth/editor.md`), the floats and `PERF` (`forth/float.md`), the graphics (`forth/graphics.md`), the sound (`forth/sound.md`), the mouse (`forth/mouse.md`), the serial ports, SPI, I2C, the timers, the interrupt inputs and the clock (`forth/devices.md`), JPEG pictures (`forth/picture.md`), the network with names, TCP and files from the PC (`forth/net.md`), and the apps from the flo32 (`forth/apps.md`), among them Scheme (`forth/scheme.md`) and the GUI LCARS (`forth/lcars.md`), are built and run in simulation |
| `toolchain` | later, if programs need it: assembler, librarian, linker, image maker for flo64 (C#, .NET 10) |
| `docs` | the plan, and notes on putting images onto the board |

Each folder will have its test benches and a `Makefile`, edited directly, in place.
`CLAUDE.md` has the working rules for Claude.

## What you need

- A Sipeed Tang Console 138K, a USB-C cable, an HDMI monitor, a microSD card.
- A CH9350 module (keyboard and mouse) with two resistors (`keyboard/keyboard.md`). Optionally a LAN8720 module (`net/net.md`), later a DS3231.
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
