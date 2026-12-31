# flo64: the computer

What is built of it so far (2026-12-27): the processor, the boot RAM, the DDR3 with the I-cache and the D-cache,
the interrupt controller, the timers, the microSD card, the two SPI buses, the SPI flash, the two I2C buses, the interrupt inputs, the keyboard with the mouse, UART0 to UART8, the video unit, the blitter, the sound, the MP3 decoder, the picture decoder, Ethernet, the performance counters and a test program. Not yet on the board.

| file | |
|---|---|
| `computer.v` | the processor, the boot RAM, the caches, the DDR3 and the devices, connected |
| `memregs.v` | the memory's registers (`address-map.md`, "The memory") |
| `../cache`, `../ddr3` | the caches, the DDR3 (`../cache/cache.md`, `../ddr3/ddr3.md`) |
| `board.v` | the board's registers: VERSION, CLK_HZ, BUTTONS and LED (`board.md`) |
| `../cpu/irqc.v` | the interrupt controller (`../cpu/irqc.md`) |
| `../cpu/perf.v` | the performance counters (`../cpu/perf.md`) |
| `../timer/timer.v` | the four timers and TICKS (`../timer/timer.md`) |
| `../spi/spi.v` | the microSD card, the SPI buses 0 and 1 and the SPI flash (`../spi/spi.md`) |
| `../i2c/i2c.v` | the I2C buses 0 and 1 (`../i2c/i2c.md`) |
| `../extint/extint.v` | the interrupt inputs XINT0 to XINT17 (`../extint/extint.md`) |
| `../keyboard/keyboard.v` | the USB keyboard and the USB mouse (`../keyboard/keyboard.md`) |
| `../uart/uart.v`, `../uart/uarts.v` | the serial ports: UART0, and UART1 to 8 (`../uart/uart.md`) |
| `../display/video.v` | the video unit, with the text, the graphics, the sprites and the copper, on HDMI (`../display/video.md`, "Step 2" to "Step 5") |
| `../display/blitter.v` | the blitter (`../display/blitter.md`) |
| `../net/eth.v` | Ethernet, with a LAN8720 module (`../net/net.md`) |
| `../audio/sound.v`, `../audio/speaker.v` | the sound, on the speaker and on HDMI (`../audio/audio.md`) |
| `../audio/mp3.v`, `../audio/mp3stream.v`, `../audio/mp3filter.v` | the MP3 decoder (`../audio/mp3.md`) |
| `../picture/jpeg.v`, `jpegstream.v`, `transform.v`, `pixels.v`, `jpegwrite.v` there | the picture decoder (`../picture/jpeg.md`) |
| `../ddr3/share.v` | the blitter and the picture decoder at one port of the DDR3 |
| `top.v`, `top.cst` | the Tang Console 138K around it: the reset, the pins |
| `boot.s`, `image.py`, `send.py`, `hello.s` | the boot loader and what it loads (`boot.md`) |
| `asm.py` | the assembler: for programs in the boot RAM, for the boot loader to load, and for the FORTH kernel |
| `asm_test.py` | its test (`make test-asm`) |
| `test.s`, `test.mp3`, `test.jpg` | the test program, the 4 frames it plays, and the picture it decodes |
| `computer_tb.v` | the test bench |
| `Makefile` | `make test`, `make test-boot`, `make run-forth` (for `../forth`), `make test-nocard` (no card in the slot), `make screen` (the test program's screen as `build/screen.png`), `make board`, `make tries`, `make load`, `make hello`, `make send`, `make burn`, `make burn-image` |
| `place.py`, `area.txt`, `build.tcl` | the bitstream, in an area of the chip that makes it fast (below) |
| `version.txt`, `version.py` | VERSION: the day of the hardware |

**Not here yet:**

- The buttons' interrupt. Pages with no device read as 0. The test program does not set BOOT_LOCK.
- The button S1 is always the reset. `board.md` has the rest of the board's registers.

**The reset** lasts 1.3 ms after the FPGA is loaded, and as long as S1 is pressed and 1.3 ms more.

## The test program

**Two bitstreams:** `build/flo64.fs` has the boot loader in its boot RAM, `build/flo64_test.fs` this test program: `make board PROG=test`, then
`make load PROG=test`. The hardware is the same. A new board gets the test program first.

It runs at once, and again after every reset. On the serial port (115,200 baud, 8N1):

    flo64, built 20261229, clock 02FAF080
    arithmetic, shifts ........ ok
    64 x 64 = 128 bits ........ ok
    whole divisions ........... ok
    floating point ............ ok
    100 cells on the stack .... ok
    60 calls deep ............. ok
    1 KB of the boot RAM ...... ok
    bytes, halves, words ...... ok
    code that is written ...... ok
    exceptions 1 and 2 ........ ok
    a full UART: exception 7 .. ok
    interrupts, one in another  ok
    a line sent by interrupts . ok
    four timers ............... ok
    SPI bus 0 ................. ok
    SPI bus 1 ................. ok
    I2C bus 0: 57 68 ok
    I2C bus 1: ok
    UART1 to UART8 -------- ok
    the interrupt inputs: 0003FFFF ok
    the SD card, one block .... ok
    the SPI flash: 00EF4018 ok
    the keyboard: 0000FF00 ok
    Ethernet: no module
    an MP3 of 170 bytes ....... ok
    the sound, then a tone .... ok
    the DDR3 is ready ......... ok
    the DDR3's address lines .. ok
    48 KB of the DDR3 ......... ok
    the write-through region .. ok
    the video unit: a screen .. ok
    the blitter ............... ok
    a JPEG of 40 x 20 ......... ok
    code written in the DDR3 .. ok
    tests run from the DDR3 ... ok
    the performance counters ... ok
    all good. What you type comes back:

The clock is CLK_HZ in hex digits: 50 MHz. If all is good the state LED turns white (`board.md`). Then it sleeps in WAIT, and UART0's
interrupt sends back what comes in, the keyboard's shows its reports (`../keyboard/keyboard.md`, "On the board"), 0.35 ms after the last character (QUIET, `../uart/uart.md`). An exception
that no test wants is shown with its number and R (ST and the address), and the program stops. The
line about exception 7 is sent without looking at TXF: exception 7 comes until there is room.

**Whole divisions and floating point:** quotients and remainders with both roundings, 1/20 + 1/19 + .. + 1 to the last bit, a square root, a
multiply-add, conversions, the flags of FST, and exceptions 6 and 19, which must leave the registers as they were.

**The two lines about interrupts:** software interrupt 63 calls for 62 and for itself; 62 must come at once, as it is more urgent, and 63 only
when its handler has ended. With E = 0, or after IRQ_OFF, none may come. Then UART0's interrupt sends a line, 16 characters at a time, while the program sleeps.

**Four timers:** each runs once for 1000 ticks, measured with TICKS, and must ask with its own number (2, 3, 23, 24). Then timer 0
interrupts 11 times while the program sleeps, and 10,000 ticks (+- 50) must lie between the first and the last.

**SPI bus 0 and 1** each send three bytes `$FF` to device 5 and check DONE, interrupt 10 or 11 and that three bytes came in, whatever they are.

**The SD card** is started at 400 kHz (CMD0, CMD8, ACMD41); then block 0 is read at 25 MHz and its CRC worked out. **Nothing is ever
written to the card.** Without a card the line says "no card", which is no failure. A card of 2 GB or less from before 2006 (no CMD8) says FAILED.

**I2C bus 0 and 1** show the addresses of the devices that answer: with the clock module on PMOD 2 `57` (its EEPROM) and `68` (the DS3231). None is no
failure. FAILED: a line stays low (a wire, a module without power), or the interrupt is wrong.

**UART1 to UART8** each send their digit once, and their interrupts must come and go. A port with a jumper from TX to RX shows its digit, one
with nothing `-`, one where something else came in `?`. None of that is a failure.

**The interrupt inputs** show PINS: 18 bits, 1 is high; with nothing connected `0003FFFF`. The other tests look only at the interrupts from inside, so whatever
is connected does not disturb them.

**The video unit** gets a screen of 80 x 45 cells at `3C00_0000`, on HDMI in 1280 x 720: a line of text; the 256 characters of font 0, 64 a row; the
256 colours as four rows of squares; and 64 characters of which one half swaps its colours twice in a second and the other half comes and goes. Behind it, where nothing is written, graphics: x XOR y in the 256 colours, 256 x 64 pixels again and again. At the right edge, at the top, 8 sprites, one half over the other, each a square of that x XOR y in other colours; one sees through them. The copper gives the text's paper another colour every 8 lines,
from dark blue at the top to violet at the bottom. FAILED: the pixel
clock does not run (the PLL), as the vertical blank did not come. A picture that is not there with `ok` on the serial port: `../display/video.md`, "Step 1", has a
test for the HDMI output alone. The screen stays; what is typed goes only to the serial port.

**The blitter** copies 40 pixels that the processor stored just before, to another place in the line; fills a rectangle, and gets 40 commands behind it, more than
its queue holds, so that exception 14 must come and nothing be lost; its interrupt 7 must come and go. At the end it draws a frame with a slanted line
into the graphics on the screen: so there is one in each repetition of the x XOR y picture, at the bottom. FAILED: `../display/blitter.md`.

**The JPEG** of 40 x 20 pixels (420 bytes, 4:2:0) goes into the picture decoder, which draws it into the DDR3 while the blitter fills a rectangle: they share a port.
Interrupt 27 must come with the header and with the last pixel, the pixels' sum must be the model's, and the whole rectangle must be there. Nothing of it is on the
screen, which shows 8-bit graphics. FAILED: `../picture/jpeg.md`.

**The SPI flash** says its number: the maker (`EF` is Winbond), the kind, the size (`17`: 8 MB, `18`: 16 MB). FAILED: only zeros or only ones came. It is never written.

**The keyboard's line** shows its STATUS; without a module it is `0000FF00`, no failure. FAILED: LEDS or CTRL did not keep what was written.

**Ethernet** without a module says "no module", which is no failure. With one it shows the chip's number, `0007C0F1` or the like; then the chip sends back two
frames that the computer sends to itself, and interrupt 6, RXSTAT and every byte must be right. No cable is needed. FAILED: `../net/net.md`, "On the board".

**The performance counters** have run since the reset: the six kinds of ticks must add up to TICKS. Then they count a loop of 302 instructions. FAILED: a fault of
the logic or its timing, no wire is involved (`../cpu/perf.md`).

**The sound** gets, silent, 70 samples at once, more than its queue holds, so that exception 7 must come; then it plays 48 samples from bank 0, and DONE and
interrupt 5 must come. **Then you hear a tone, 436 Hz, for 3 seconds,** on the speaker and in the monitor. FAILED or no tone: `../audio/audio.md`.
From here on the picture is HDMI, not DVI; a monitor that only knows DVI may lose it (`../display/video.md`, "Step 6").

The last six lines are the DDR3 and the caches: a cell at each power of two from 64 KB to 512 MB; 48 KB, more than the
D-cache holds, so that lines go out and come back; bytes one by one into the write-through region; code that is written and
then run. Then the program copies itself into the DDR3, moves both stacks there, and runs nine of the first tests again out of
the copy. The whole 1 GB is tested by `../ddr3`, on its own.

What each result says:

| nothing at all | the bitstream, the clock's pin, the reset's pin or `uart_tx`; try `../hello` first |
|---|---|
| wrong characters | the speed of the terminal, or the clock is not 50 MHz |
| `FAILED` in a line | the processor: a path too slow, or a mistake the simulation did not show |
| `FAILED` after "the DDR3 is ready" | it did not calibrate in about 2 seconds; the other tests of it are left out. `../ddr3/ddr3.md` |
| `FAILED` only in the DDR3's lines | try `../ddr3` (`make board`, `make load`): it shows which pins |
| the line "a line sent by interrupts" stops in the middle | UART0's interrupt |
| the line "four timers" stops in the middle | timer 0's interrupt |
| `FAILED` at the SD card | another card (SDHC or SDXC); then the pins (`../spi/spi.md`) |
| `FAILED` at the interrupt inputs | an input that changes just then: once more with S1 |
| `FAILED` at an I2C bus | SCL or SDA held low: the wires, the module's 3.3 V (`../i2c/i2c.md`) |
| `FAILED` at the SPI flash | its pins, or `use_mspi_as_gpio` in `build.tcl` |
| all good, but no tone on the speaker | the amplifier: `../audio/audio.md`, "The speaker's wires" |
| all good, but nothing comes back | `uart_rx` (V14, as in Sipeed's example), UART0's interrupt, or the terminal |

## The simulation

`make test` runs the whole computer with **Verilator**, compiled in WSL (`../display/verilate.sh`): a minute to build, 10 seconds to run. With Icarus Verilog it
took 20 to 30 minutes; `make test-icarus` still does that, as Icarus knows undefined values, and ends it after 29 minutes: **no simulation is to take longer
than 30 minutes.** `make test-boot`, `make test-nocard` and `make screen` use Verilator too.

A trap: a bench's `always @(a or b)` without an edge is logic for Verilator; what is to wait for a change is written `always begin @(a or b); .. end`.

## The speed

The board's clock is 50 MHz. `make board` gives a bitstream only if Gowin's timing report says that
it reaches them at the slow corner, and the DDR3's clocks theirs; `build/flo64.fs` does, with **51.0 MHz**, 107 MHz for
the DDR3 controller, which needs 100, 78 MHz for the pixel clock, which goes up to 74.2, and 64 MHz for Ethernet's clock, which needs 50.

**The size:** 63,300 LUTs and 1,618 of LUT RAM (53 % of the chip's logic), 30,800 registers, 50.5 of 298 DSP blocks, and 304 of 340 block RAMs. The DDR3 controller alone has about 3,000 LUTs and 5,700 registers, the
FPU with the divider and the second copy of r0 .. r31 about 9,100 LUTs and 1,800 registers, the blitter 10,800 and 6,500, the timers 940 and 400,
the interrupt controller about 200 of each.

**The block RAMs,** as place and route counts them. A RAM of 512 cells or less that is 32 bits wide takes two there and one in the synthesis, so the
synthesis says less (212 for the 304).

| | the last bitstream (2026-12-27) | now (2026-12-31) |
|---|---|---|
| video unit (`../display/video.md`, "Block RAM") | 134 | 118: 8 fonts instead of 16 |
| caches: 64 for the data, 6 for the tags | 70 | 70 |
| DDR3 controller | 32 | 32 |
| boot RAM | 32 | 8: 16 KB instead of 64 |
| MP3 decoder | - | 22 |
| picture decoder (`../picture/jpeg.md`) | - | 8 at most: 5 in the synthesis |
| Ethernet | 20 | 20 |
| sound | 16 | 16 |
| **together, of 340** | **304** | **294**, 46 are free |

**No bitstream has been made since:** the right column is worked out from the synthesis of the parts that changed. The MP3 decoder and the picture decoder are not
in the size above, nor in the speeds below. Synthesis alone of the whole computer with both (2026-12-31): 85,800 logic cells (63 % of the chip), 34,100 registers, 197 block RAMs
as the synthesis counts them; the computer's clock 54 MHz, the DDR3 controller's 161 MHz. Place and route will give less. A new area must be looked for (`make tries`) once the board is there.

**There is very little to spare.** How fast it gets depends on where Gowin's placer puts the parts, and
about two thirds of the time of the slow ways is wire. Six areas side by side (2026-12-24):

| | MHz | 50 or more |
|---|---|---|
| before the ways were shortened | 35 to 53 (41 placements, several versions) | 2 of 41 |
| after it | 47.3, 48.0, 50.0, 50.7, 51.2, 52.6 | 4 of 6 |
| with the caches and the DDR3, other areas | 49.0, 49.0, 49.1, 49.2, 49.4, 50.4 | 1 of 6 |
| with the interrupt controller | 48.5, 49.5, 49.6, 49.7, 49.7, one failed | 0 of 6 |
| two ways shorter (`../cpu/cpu.md`), 19 ns asked for | 45.0, 47.9, 48.8, 49.3, 49.5, 49.9 | 0 of 6 |
| the same, 18 to 18.7 ns asked for | 50.7; five failed, as the DDR3 controller was below 100 MHz | 1 of 6 |
| with the FPU and the divider, larger areas | 49.4, 49.9 (19 ns); 50.3, 51.2, 51.2, 51.6 (18.5 ns) | 4 of 6 |
| with the timers, the same areas | 48.6, two failed (19 ns); 46.9, 50.2, one failed (18.5 ns) | 1 of 6 |
| with the SD card and SPI bus 0 | three failed (19 ns); 48.5, 49.2, 50.2 (18.5 ns) | 1 of 6 |
| nine ways shorter (`../cpu/cpu.md`), the same areas | 46.8, 49.5, 49.9 (19 ns); 48.7, 51.2, 51.3 (18.5 ns) | 2 of 6 |
| the same, the two good areas and small changes of them, 18.5 to 18.7 ns | 47.8, 48.7, 50.5, 50.9, 51.2, 51.3 | 4 of 6 |
| the same with two more tiny changes (taken back) | 46.3, 48.0, 48.1, 48.1, 48.4, one failed | 0 of 6 |
| with the SPI flash | 50.6 (18.5 ns), the area of `area.txt` alone | 1 of 1 |
| with the keyboard | 50.8 (18.6 ns); five failed with 50.2 to 51.2, as the DDR3 controller had 94 to 99.7 MHz | 1 of 6 |
| with the LED | 51.2 (18.6 ns), the area of `area.txt` alone | 1 of 1 |
| with SPI bus 1 | 51.1, the same area | 1 of 1 |
| with the I2C buses | 49.2, one failed, 49.1, 50.6, 48.5; 51.0 (18.5 ns) in the new area | 2 of 6 |
| with the interrupt inputs | 45.9, 51.1, 50.6, 46.6, 50.6, 46.1 | 3 of 6 |
| with UART1 to 8 | two failed; 46.4, 46.8, 50.6, 51.2 | 2 of 6 |
| with the video unit's text layer | 49.1, 49.4, 47.2, two failed by the DDR3 controller; 50.4 (18.7 ns) in the new area | 1 of 6 |
| with the graphics layer, in six rounds of six, the ways being shortened (2026-12-26) | 47.9 to 49.6; eleven failed by the DDR3 controller | 0 of 36 |
| the same, with all of the shorter ways (below) | 47.2, 42.6; 50.7, 49.8 and one more failed by the DDR3 controller; 50.4 (18.5 ns) in the new area | 1 of 6 |
| with the sprites | 43.7 to 48.0; none had the pixel clock right (60 MHz) | 0 of 6 |
| the same, with two shorter ways at the pixel clock, larger areas | 46.9; 47.7, 49.6, 43.7, 42.6 failed by the DDR3 controller or the pixel clock; 50.0 (18.5 ns) in the new area | 1 of 6 |
| with the copper | 49.9, 49.5, 46.1; 49.7, 49.0, 48.5 failed by another clock, too | 0 of 6 |
| the same, with two shorter ways in the processor | 48.6; 50.7, 50.1, 49.6, 50.7 failed by the DDR3 controller; 50.8 (18.5 ns) | 1 of 6; the processor alone 4 of 6 |
| with the blitter | 48.0, 49.3; 41.4, 48.6, 47.4, 47.0 failed by another clock, too | 0 of 6 |
| the same, larger areas | 49.3, 46.1; 47.1, 46.5, 43.4, 38.9 failed by another clock, too | 0 of 6 |
| the same, the PC's choice and the blitter's port shorter | 48.2, 42.5, 45.9; 36.8, 47.5, 38.4 failed by another clock, too | 0 of 6 |
| the same, with the shifter, the predecoder and the carry kept apart | 50.4 (18.6 ns) in the new area; 50.2 failed by the DDR3 controller; four stopped while Gowin was still routing | 1 of 2 |
| with the sound | 50.5 (18.5 ns) in the new area; 49.3 failed by the DDR3 controller, one area was too small for the block RAMs; three stopped, as one was fast enough | 1 of 3 |
| with Ethernet | 43.0; 50.4, 48.5, 44.9 failed by the DDR3 controller, too; two areas were too small for the block RAMs | 0 of 6 |
| the same, the video fetch's place counter doubled, larger areas | 51.0 (18.5 ns) in the new area; five stopped, as one was fast enough | 1 of 1 |

**With the performance counters** (2026-12-27) no bitstream is built yet, and none will be until the board is there. So the numbers above are those without the
counters (about 500 LUTs more), and whether 50 MHz are still reached is not known: `make tries` first.

**What Ethernet needed.** Its 20 block RAMs did not fit into the old area beside the others. And the video fetch's place counter (`../display/videofetch.v`) goes to
block RAMs far apart and was also used for the counting: now there is a second one for that, on the DDR3 controller's 100 MHz.

**What the blitter needed.** Two rounds with larger areas and shorter ways did not help. What did was to look at where the parts of a slow
way lie. Gowin shares logic between units, or mixes the levels of one, and such a way then crosses the chip several times. Three places are
now kept as they are written (`syn_keep`, `syn_hier = "hard"`; `../cpu/cpu.md`): the shifter's levels, which halved it, the predecoder, and the adder's carry in.
A region of its own for the blitter is not possible: Gowin's GROUP takes up to 46 GB of memory for that.

**What the copper needed.** Fetch works out what an instruction needs before it knows whether an interrupt takes its place, and chooses at the end (`../cpu/stage1/fetch.v`);
and the ALU's "a stays" (CSUB, DIVS), late and wanted by 128 places, has four copies. Now it is mostly the DDR3 controller's 100 MHz that a placement misses, by a little.

**What the graphics layer needed.** More rounds alone did not help; these ways were shortened one after the other:

- the video fetch's address counter: Gowin had made a chain of 14 LUTs of it, too slow for the DDR3's 100 MHz (`../display/videofetch.v`);
- a load from the store buffer, and the FPU's list of registers that wait (`../cpu/cpu.md`);
- the result of execute: each late source (the sum, CSUB, the shifter) has one LUT of its own and one OR behind it, not 4 to 6 LUTs;
- the data read from the devices: chosen side by side by flip-flops, not one device after the other (14 LUTs).

**The last lines show how much is luck:** a few LUTs more or less, and every placement is another one. The shorter ways took what stood out off
the list (the FPU's sum, the divider, the stack limits, the timers), and the DDR3 controller was fast enough in all six of the
line with 4 of 6. But the next new device can bring all six below 50 again; then other areas and times in `place.py` (`OTHERS`) are as good a remedy as a
shorter way. The same sources in the same area give the same speed again (tried).

**The time asked for** (the fifth number in `area.txt`, in ns) matters: Gowin ends about 1.1 ns behind it in every good placement. So
19 gives at most 49.9, and 18.5 can give 50.7. But then the DDR3 controller gets less care: in the line "18 to 18.7 ns" two of the
failed ones had 51 MHz for the processor. `place.py` takes none in which any clock is too slow.

**The area.** The DDR3's pins are at the chip's left edge, so its controller must be there. `area.txt` keeps the columns up to 44 free
for it in all rows, and beside it 107 rows by 106 columns for the rest. The larger area
helps: with the FPU the computer is faster than without it in a smaller one.

**The slowest ways now:** the operands through the ALU to the result and the flags; the PC through the line store and the predecoder to the next
instruction's register numbers; and a load's or store's address through hit and `advance` to all that waits for it. They end within 0.1 ns of
each other, and most of each is wire. Smaller areas than those in `place.py` cannot be routed any more: Gowin stops without a message.

A change of the hardware, even another VERSION, can still bring the area in `area.txt` below 50. Then
`make board` stops with TOO SLOW, and `make tries` looks further: it tries six areas side by side, and
writes the first one that is fast enough into `area.txt`; the others are stopped then, and all of them after 40 minutes. That takes about 30 minutes and
13 GB of memory; a run that takes more than 4 GB is stopped. With VERSION in a block RAM all six were at 41 or less (before
the ways were shortened); that was taken back. That is why VERSION is a line in `version.txt` and not the day
of the build. Another program in the boot RAM does not change the logic, and the speed stays
the same (tried).

On the slowest ways the logic takes a quarter of the time, and the wires make detours of up to 5 ns where the design is crowded.
So a change that only saves logic may well make it slower; the area must be big enough.

What helped: the changes in the stack caches (`../cpu/cpu.md`, "What is built"); an area,
as the placer otherwise scatters the design over the chip; Gowin's placement 3 with
copies of registers; a register behind the D-cache's tags, for 1 tick more in a load (`../cache/cache.md`).

## The assembler `asm.py`

It assembles the FORTH kernel too, so a toolchain of its own is not needed for that. It makes the four files of the boot RAM or, with `--image`, an image for
the boot loader (`make build/name.img` from `name.s`). It knows all mnemonics of `../cpu/isa.md`, puts an
instruction that does not fit into its line into the next one, behind a SKIP, and writes a listing
(`build/test.lst`). Its first lines say how a source looks. `make PROG=name` puts `name.s` into
the boot RAM; the bitstream is then `build/flo64_name.fs`.

Since 2026-12-27, for the kernel:

- **Jumps grow:** CALL, GOTO, B and NEXT take their long form (JSRL, JMPL, CBRL, NEXT3) where the short one does not reach.
- **Macros** (`.macro`, with labels of their own, `@@l`), **local labels** (`@l`), `.include`, `.incbin`, `.ifdef` with `-D NAME`, `.res`, `.half`.
- **FORTH's words:** `HEAD xt, "NAME", flags, inl` lays down the header and links it into one of the 32 threads of its word list;
  `.chain` chooses the list, `.threads` puts down its 32 cells (`../forth/forth.md`, "A word"). It is an error when no RET follows the
  bytes that INL says can be copied.

`make test-asm` checks it in a second: 415 checks, 0 wrong. The bytes of the new instructions were worked out by hand from `isa.md`; the 307 words of
flo32's kernel give the same threads as flo32's own table; and `boot.s`, `test.s` and `hello.s` give the same bytes as before.
