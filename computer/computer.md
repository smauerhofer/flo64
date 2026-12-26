# flo64: the computer

What is built of it so far (2026-12-26): the processor, the boot RAM, the DDR3 with the I-cache and the D-cache,
the interrupt controller, the timers, the microSD card, the two SPI buses, the SPI flash, the two I2C buses, the interrupt inputs, the keyboard with the mouse, UART0 to UART8 and a test program. Not yet on the board.

| file | |
|---|---|
| `computer.v` | the processor, the boot RAM, the caches, the DDR3 and the devices, connected |
| `memregs.v` | the memory's registers (`address-map.md`, "The memory") |
| `../cache`, `../ddr3` | the caches, the DDR3 (`../cache/cache.md`, `../ddr3/ddr3.md`) |
| `board.v` | the board's registers: VERSION, CLK_HZ, BUTTONS and LED (`board.md`) |
| `../cpu/irqc.v` | the interrupt controller (`../cpu/irqc.md`) |
| `../timer/timer.v` | the four timers and TICKS (`../timer/timer.md`) |
| `../spi/spi.v` | the microSD card, the SPI buses 0 and 1 and the SPI flash (`../spi/spi.md`) |
| `../i2c/i2c.v` | the I2C buses 0 and 1 (`../i2c/i2c.md`) |
| `../extint/extint.v` | the interrupt inputs XINT0 to XINT17 (`../extint/extint.md`) |
| `../keyboard/keyboard.v` | the USB keyboard and the USB mouse (`../keyboard/keyboard.md`) |
| `../uart/uart.v`, `../uart/uarts.v` | the serial ports: UART0, and UART1 to 8 (`../uart/uart.md`) |
| `top.v`, `top.cst` | the Tang Console 138K around it: the reset, the pins |
| `boot.s`, `image.py`, `send.py`, `hello.s` | the boot loader and what it loads (`boot.md`) |
| `asm.py` | a small assembler for programs in the boot RAM, or for the boot loader to load |
| `test.s` | the test program |
| `computer_tb.v` | the test bench |
| `Makefile` | `make test`, `make test-boot`, `make test-nocard` (no card in the slot), `make board`, `make tries`, `make load`, `make hello`, `make send`, `make burn`, `make burn-image` |
| `place.py`, `area.txt`, `build.tcl` | the bitstream, in an area of the chip that makes it fast (below) |
| `version.txt`, `version.py` | VERSION: the day of the hardware |

**Not here yet:**

- The other devices; their pages read as 0. The test program does not set BOOT_LOCK.
- The button S1 is always the reset. `board.md` has the rest of the board's registers.

**The reset** lasts 1.3 ms after the FPGA is loaded, and as long as S1 is pressed and 1.3 ms more.

## The test program

**Two bitstreams:** `build/flo64.fs` has the boot loader in its boot RAM, `build/flo64_test.fs` this test program: `make board PROG=test`, then
`make load PROG=test`. The hardware is the same. A new board gets the test program first.

It runs at once, and again after every reset. On the serial port (115,200 baud, 8N1):

    flo64, built 20261226, clock 02FAF080
    arithmetic, shifts ........ ok
    64 x 64 = 128 bits ........ ok
    whole divisions ........... ok
    floating point ............ ok
    100 cells on the stack .... ok
    60 calls deep ............. ok
    28 KB of the boot RAM ..... ok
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
    the DDR3 is ready ......... ok
    the DDR3's address lines .. ok
    48 KB of the DDR3 ......... ok
    the write-through region .. ok
    code written in the DDR3 .. ok
    tests run from the DDR3 ... ok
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

**The SPI flash** says its number: the maker (`EF` is Winbond), the kind, the size (`17`: 8 MB, `18`: 16 MB). FAILED: only zeros or only ones came. It is never written.

**The keyboard's line** shows its STATUS; without a module it is `0000FF00`, no failure. FAILED: LEDS or CTRL did not keep what was written.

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
| all good, but nothing comes back | `uart_rx` (V14, as in Sipeed's example), UART0's interrupt, or the terminal |

## The speed

The board's clock is 50 MHz. `make board` gives a bitstream only if Gowin's timing report says that
it reaches them at the slow corner, and the DDR3's clocks theirs; `build/flo64.fs` does, with **51.2 MHz**, and 103 MHz for
the DDR3 controller, which needs 100.

**The size:** 43,841 LUTs and 1,124 of LUT RAM (37 % of the chip's logic), 17,026 registers, 20 DSP blocks, and 86 block RAMs:
32 for the boot RAM, 38 for the caches, 16 for the DDR3 controller. Place and route counts the wide ones twice and says 134
of 340. The DDR3 controller alone has about 3,000 LUTs and 5,700 registers, the
FPU with the divider and the second copy of r0 .. r31 about 9,100 LUTs and 1,800 registers, the timers 940 and 400,
the interrupt controller about 200 of each.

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

**The last lines show how much is luck:** a few LUTs more or less, and every placement is another one. The shorter ways took what stood out off
the list (the FPU's sum, the divider, the stack limits, the timers), and the DDR3 controller was fast enough in all six of the
line with 4 of 6. But the next new device can bring all six below 50 again; then other areas and times in `place.py` (`OTHERS`) are as good a remedy as a
shorter way. The same sources in the same area give the same speed again (tried).

**The time asked for** (the fifth number in `area.txt`, in ns) matters: Gowin ends about 1.1 ns behind it in every good placement. So
19 gives at most 49.9, and 18.5 can give 50.7. But then the DDR3 controller gets less care: in the line "18 to 18.7 ns" two of the
failed ones had 51 MHz for the processor. `place.py` takes none in which any clock is too slow.

**The area.** The DDR3's pins are at the chip's left edge, so its controller must be there. `area.txt` keeps the columns up to 44 free
for it in all rows, and beside it 99 rows by 106 columns for the rest. The larger area
helps: with the FPU the computer is faster than without it in a smaller one.

**The slowest ways now:** the operands through the ALU to the result and the flags; the PC through the line store and the predecoder to the next
instruction's register numbers; and a load's or store's address through hit and `advance` to all that waits for it. They end within 0.1 ns of
each other, and most of each is wire. Smaller areas than those in `place.py` cannot be routed any more: Gowin stops without a message.

A change of the hardware, even another VERSION, can still bring the area in `area.txt` below 50. Then
`make board` stops with TOO SLOW, and `make tries` looks further: it tries six areas side by side, and
writes the best one into `area.txt`. With VERSION in a block RAM all six were at 41 or less (before
the ways were shortened); that was taken back. That is why VERSION is a line in `version.txt` and not the day
of the build. Another program in the boot RAM does not change the logic, and the speed stays
the same (tried).

On the slowest ways the logic takes a quarter of the time, and the wires make detours of up to 5 ns where the design is crowded.
So a change that only saves logic may well make it slower; the area must be big enough.

What helped: the changes in the stack caches (`../cpu/cpu.md`, "What is built"); an area,
as the placer otherwise scatters the design over the chip; Gowin's placement 3 with
copies of registers; a register behind the D-cache's tags, for 1 tick more in a load (`../cache/cache.md`).

## The assembler `asm.py`

Until the toolchain is built (`../docs/plan.md`, step 6). It makes the four files of the boot RAM or, with `--image`, an image for
the boot loader (`make build/name.img` from `name.s`). It knows the mnemonics of `../cpu/isa.md` without Lisp, puts an
instruction that does not fit into its line into the next one, behind a SKIP, and writes a listing
(`build/test.lst`). Its first lines say how a source looks. `make PROG=name` puts `name.s` into
the boot RAM; the bitstream is then `build/flo64_name.fs`.
