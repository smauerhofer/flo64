# flo64

A 64-bit computer of my own, in Verilog, for the Sipeed Tang Nano 20K.

flo64 is the 64-bit successor of flo32 (`../flo32`): the same idea, a pipelined
processor with 1 to 4 byte opcodes, 32 registers and a stack machine's T, S and R, made
for FORTH, with 64-bit registers and 256-bit cache lines. The FORTH kernel is on the
microSD card; the boot loader in the chip's block RAM loads it into the SDRAM.

## Where it stands

2026-12-11: the processor core is written: flo32's five stages, widened to 64 bits and
trimmed (`cpu`). The whole core synthesizes to 11,706 LUT with yosys 0.71 (56 % of
the chip; 12,414 with yosys 0.33). The memory system is written too: the cache with
32-byte lines, the SDRAM controller with bursts of 8, the memory bus and a 16 KB block
RAM, and a 64-bit I/O port (2,500 LUT with yosys 0.71). Core and memory system
together: 14,206 LUT, 69 % of the chip. The video unit and the sound are written as
well: flo32's, with the video's SDRAM side in 32-byte units and a bridge (`io64.v`) from
the 64-bit I/O port to flo32's 32-bit devices (see below). Not simulated yet: no test
benches. The keyboard and mouse, Ethernet, the SD card, the serial port, the timers,
the interrupt inputs, the real-time clock's I2C bus and the I/O decoder with the
interrupt controller are written too, the same way (see below). Not written yet: the
computer around them (`computer.v`, `top.v`, `top.cst`) and the boot loader.

| file | what |
|------|------|
| `cpu/isa.md` | the instruction set: flo32's, widened to 64 bits, with every change listed |
| `cpu/cpu.md` | the processor: pipeline, memory system, clocks, size, build plan |
| `cpu/cpu.v`, `cpu/Makefile.txt` | the whole core; `make size` |
| `cpu/stage1` | fetch: 32-byte instruction buffer, `pc.v` (32-bit register, sign-extended), `irq_sequence.v` |
| `cpu/stage2` | decode at 64 bits: `decode.v`, `decoder.v`, `regfile.v` (block RAM), `sequencer.v`, `Makefile.txt` (size only) |
| `cpu/stage3` | execute at 64 bits: `alu.v`, `mul.v`, `execute.v` and its parts, `Makefile.txt` (size check only) |
| `cpu/stage4`, `cpu/stage5` | memory access (64-bit bus, 8 byte lanes, canonical check), writeback |
| `cpu/stage4` | the memory system: `membus.v` (the bus), `bram.v` (16 KB, a line wide), `memsys.v`; `make size-memsys` in `cpu` |
| `cache` | `cache.v` (16 KB, 32-byte lines, 64-bit port), `sdram.v` (bursts of 8), `Makefile.txt` (size only) |
| `display` | the video unit: `video.v` (640 x 480, text and graphics blocks, SDRAM in 32-byte units), `sprites.v`, the fonts and palette (`*.hex`, `tools/`), `Makefile.txt` (size only) |
| `audio` | the sound: `audio.v` (I2S to the board's amplifier, and the samples for HDMI), `Makefile.txt` (size only) |
| `keyboard` | the keyboard and the mouse through a CH9350L module: `keyboard.v` (flo32's), `ch9350.v` (its model, for a test bench later), `Makefile.txt` (size only) |
| `net` | Ethernet for a LAN8720 module on RMII: `eth.v` (2 receive slots), `rmii_rx.v`, `rmii_tx.v`, `crc32.v`, `README.md`, `Makefile.txt` (size only) |
| `sdcard` | the microSD card in SPI mode: `sdcard.v` (flo32's; also the SPI flash), `sdcard.cst` (pins), `sd_model.v` (a card, for a test bench later), `Makefile.txt` (size only) |
| `uart` | the serial port: `uart.v`, `fifo.v`, `uart_rx.v`, `uart_tx.v` (flo32's; the keyboard uses the last two), `Makefile.txt` (size only) |
| `timer` | `timer.v`: the two timers (flo32's), `Makefile.txt` (size only) |
| `extint` | `extint.v`: four interrupt inputs on pins 15 .. 18 (flo32's), `Makefile.txt` (size only) |
| `rtc` | `i2c.v`: the I2C master for the DS3231 real-time clock (flo32's), `Makefile.txt` (size only) |
| `computer` | `computer.v` (the whole computer), `top.v` and `top.cst` (the board, flo32's pins), `tools/mkboot.py` (a hand-assembled smoke test for the block RAM), `Makefile.txt` (`make board`, `make flash`), `io64.v` (64-bit I/O port to 32-bit devices), `iodec.v` (the I/O decoder, with `irqc.v`, the interrupt controller, and the board's registers), `hdmi.v` (HDMI with the sound in it), `tmds.v`, `serializer.v`, `raster.v`, `pll.v` (126, 25.2, 42 MHz), `Makefile.txt` (size only) |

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

## Video and sound (2026-12-11)

flo32's video unit and sound, taken over as they are inside, with two changes:

- **The video's SDRAM side** moves units of 32 bytes, as flo64's `sdram.v` serves them
  (`mem_addr[22:5]`, `mem_count` 1 .. 32; a text row is 10 units, a line of pixels 20).
  `text_base` and `pixel_base` must be multiples of 32 (flo32: 16). The defaults stay
  0x780000 and 0x790000, in the cache's write-through region.
- **The I/O port is 64 bits** (Stefan, 2026-12-11). The devices keep flo32's 32-bit
  port; `computer/io64.v` sits between the memory system and the I/O decoder and
  turns a cell access into two word accesses, low word first. A byte, halfword or
  word access costs what it did in flo32; a cell store to the sound's sample memory
  writes two stereo samples at once, to a font or the palette 8 bytes.
- **Addresses:** flo32's I/O map, moved to the top of the 64-bit space:
  0xFFFF_FFFF_FFFF_0000 + flo32's offset. The sound's registers at
  0xFFFF_FFFF_FFFF_0300, its sample memory at ..._2000, the video unit at
  ..._4000 - ..._DFFF (sprite patterns, fonts, registers, mode RAM), as flo32's
  `computer/iodec.v` maps them. The I/O decoder comes with the computer.
- HDMI with the sound in it (`hdmi.v`), the PLL and the encoders are flo32's,
  unchanged: 25.2 MHz pixels, 42 MHz for the processor.

Size (yosys 0.33, `-nowidelut`):

| part | LUT | ALU | FF | block RAM | other |
|------|-----|-----|----|-----------|-------|
| video + sprites, 4 fonts | 1,622 | 471 | 1,059 | 19 | |
| video + sprites, 8 fonts (flo32's computer) | 1,629 | 471 | 1,060 | 23 | |
| sound | 720 | 301 | 397 | 2 | 32 RAM16SDP4 (the queue) |
| HDMI encoder | 720 | 183 | 588 | | 9 RAM16SDP4 |
| HDMI encoder, Stefan's yosys 0.71 | 672 | 102 | 588 | | 9 RAM16SDP4; CHECK clean |
| `io64.v` | 76 | | 33 | | |

flo32's video unit through the same yosys: 1,631 LUT, so the change costs nothing.
The two warnings in the HDMI run are harmless: "Replacing memory \s_sr / \s_ecc with
list of registers" (`hdmi.v` lines 306 and 312). The four shift registers of a data
island's subpackets are written all at once, so yosys makes flip-flops of them, as
meant, not a RAM.
Video, sound, HDMI and the bridge take about 3,140 LUT of the 6,500 left after the core
and the memory system: about 3,360 remain for the I/O decoder and the other devices.

**Block RAM is the tight resource:** the chip has 46. The register file takes 4, the
memory system 17 (cache 9, boot RAM 8), the video unit 19 with 4 fonts or 23 with 8,
the sound 2: 42 with 4 fonts, all 46 with 8. flo32 used all 46 too, with half the
cache and boot RAM. **Decided (Stefan, 2026-12-11): 4 fonts** (FONT_BITS = 2, the
module's default), 42 blocks in use; Ethernet takes the last 4 (see below).

## Keyboard, mouse and Ethernet (2026-12-11)

flo32's devices, unchanged inside, behind `io64.v` like the video and the sound. One
change: **Ethernet keeps 2 receive slots instead of 8** (`SLOT_BITS` = 1), because only
4 block RAMs were left: 2 for receiving, 2 for sending. With that the chip's 46 block
RAMs are all in use. Two slots are enough while the program takes each frame soon
(the interrupt); a frame that comes with both slots full counts in RXDROP.

What the 64-bit port gives them: a cell load (LDR) at the keyboard's +4 reads a whole
report (KEYS0, then KEYS1, which takes it from the queue), and a cell load or store
moves 8 bytes of Ethernet's receive or send window in one instruction.

Size (yosys 0.33, `-nowidelut`):

| part | LUT | ALU | FF | block RAM | other |
|------|-----|-----|----|-----------|-------|
| keyboard and mouse (with `uart_rx.v`, `uart_tx.v`) | 546 | 146 | 384 | | 16 RAM16SDP4 (the queue) |
| Ethernet, 2 receive slots | 681 | 175 | 491 | 4 | |
| Ethernet, 2 receive slots, Stefan's yosys 0.71 | 544 | 102 | 491 | 4 DPX9B | CHECK clean |
| Ethernet, 8 receive slots (flo32's) | 687 | 189 | 511 | 10 | |

The LUT budget: about 3,360 were left after the video and sound; these two take
about 1,230, so about 2,130 remain for the I/O decoder, the serial port, the SD
card, the timers, the interrupt controller and the rest. The one warning in the
Ethernet run ("limited support for tri-state logic", `eth.v` line 280) is MDIO's pin,
as in flo32: harmless.

## The SD card (2026-12-11)

flo32's `sdcard.v`, unchanged: a plain SPI master that moves a byte or a word, the
protocol (CMD0, CMD8, ACMD41, blocks of 512 bytes) in software. The boot loader in the
block RAM uses it to load the FORTH kernel from the card into the SDRAM. It sits
behind `io64.v` and is used with word accesses (LDRW, STRW), as in flo32: SCLK sets
the speed (at 21 MHz a word takes about 1.5 us on the wire), so a 64-bit register
would not load a block faster. The card's registers are at 0xFFFF_FFFF_FFFF_0B00;
the same module a second time drives the board's SPI flash at 0xFFFF_FFFF_FFFF_0500.
Pins in `sdcard/sdcard.cst` (83 CLK, 82 CMD, 84 DAT0, 81 DAT3).

Size (yosys 0.33): 141 LUT, 14 ALU, 122 FF, no block RAM; Stefan's yosys 0.71 gives the
same (141 LUT, 14 ALU, 122 FF, CHECK clean, no warnings); 282 LUT for the card and
the flash. About 1,850 LUT remain for the I/O decoder, the serial port, the timers,
the interrupt controller and the rest.

## Serial port, timers, interrupts, I/O decoder (2026-12-11)

flo32's, all unchanged inside: `uart/uart.v` (two of them: the USB-C cable and pins
20/26), `timer/timer.v`, `computer/iodec.v` with `computer/irqc.v` (16 lines, vector
16 + k, priorities and nesting) and the board's registers (TICKS, the buttons, S1 as
reset), `extint/extint.v` and `rtc/i2c.v`. The I/O decoder sits behind `io64.v`, so
flo32's whole I/O map works as it was, at 0xFFFF_FFFF_FFFF_0000 + flo32's offset.

Size (yosys 0.33, `-nowidelut`):

| part | LUT | ALU | FF | other |
|------|-----|-----|----|-------|
| serial port (with its FIFOs), each | 191 | 92 | 154 | 10 RAM16SDP4 |
| the two timers | 556 | 192 | 139 | |
| I/O decoder with the interrupt controller | 567 | 102 | 143 | |
| (the interrupt controller alone) | 156 | 32 | 32 | |
| the four interrupt inputs | 70 | 19 | 60 | |
| the RTC's I2C bus | 147 | 52 | 116 | |

Two serial ports, the timers and the decoder take about 1,500 LUT; with the interrupt
inputs and the RTC about 1,720. The timers are the biggest piece: two 32-bit periods
and counts with byte writes.

**All of flo32's devices are now in flo64.** Added up (Stefan's yosys 0.71 numbers
where there are some: core 11,706, memory system 2,500, HDMI 672, Ethernet 544; the
rest 0.33): about **20,390 of the chip's 20,736 LUT** (98 %), and all 46 block RAMs.
About 350 LUT are left for `computer.v` and `top.v`'s glue. That is very close:
counts of separate runs are rough (the whole design shares logic, and yosys trims
unused outputs), and only place-and-route of the whole computer says whether it fits.
If it does not, the first candidates to leave out are the second serial port (191),
the RTC (147) and the interrupt inputs (70), or one of the timers.

## The board (2026-12-11): does not fit yet

`computer/computer.v` puts everything together as flo32's does; `top.v` and `top.cst`
are flo32's (the same board, the same pins). `make board` in `computer` synthesizes,
places and routes and packs `build/top.fs`; `make flash` loads it. The block RAM gets
`tools/mkboot.py`'s smoke test until flo64's assembler exists: "flo64" in the first
five places of the screen and, over and over, on the serial port (USB-C, 115,200).

**Measured (yosys 0.71 and nextpnr-himbaechel, 2026-12-11):** synthesis 19,755 LUT,
2,894 ALU, 7,634 FF, all 46 block RAMs, 77 RAM16SDP4. Place and route needs
**23,651 LUT4 of 20,736 (114 %)** and stops: "Unable to find legal placement". The
packer adds about 20 % to synthesis's LUT count, so the parts' sum of about 20,400
was not the whole story. About 3,300 LUT of synthesis must go before it can fit
(aiming at 95 % after place and route). Sprites alone take 724 LUT and 12 block RAMs.

What to cut is Stefan's decision (see the thread); until then the board is not built.

(yosys 0.33 from Ubuntu maps most memories of this design to LUT RAM when `top.v` is
the top, 45,000 LUT: use yosys 0.71 or newer, as Stefan does.)

## What you need

- A Sipeed Tang Nano 20K, a USB-C cable, a microSD card (later: HDMI monitor, keyboard).
- The OSS CAD Suite (Yosys, nextpnr, `gowin_pack`, openFPGALoader, Icarus Verilog).
- `make`; the toolchain will need the .NET SDK, as flo32's.

## How it is written

With the help of Claude, the AI model made by Anthropic.
