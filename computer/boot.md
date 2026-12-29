# flo64: the boot loader

`boot.s`, in the boot RAM of the bitstream: 3.7 KB. It loads an image (the FORTH kernel, later) into the DDR3 and starts it. Simulated
(2026-12-25), not yet on the board. It is flo32's idea (`../../flo32/computer/boot.s`) with another header, and with retries.

| file | |
|---|---|
| `boot.s` | the boot loader |
| `image.py` | makes an image of a program, or checks one (`--info`) |
| `send.py` | sends an image over the serial port, then a terminal; also to FORTH's `INSTALL` and `RECEIVE` (`../forth/forth.md`) |
| `hello.s` | a small program to boot, until the kernel is there: it says what the loader gave it, tries to write into the boot RAM, and sends back what is typed |
| `boot_tb.v`, `boot_test.py` | the test (`make test-boot`) |

## What it does

1. It waits for the DDR3, 2 seconds at most; if that is not ready it says so and stops.
2. **The microSD card,** from block 8 on (blocks of 512 bytes; block 0 to 7 are left for the card's own table).
3. If that fails, for whatever reason, **the SPI flash**, at `$60_0000`: behind the bitstream, which is in it too. A place for a kernel that starts without a card,
   or when the card's is broken. (In flo32 the flash came first; then a kernel in it hides every newer one on the card.)
4. If that fails too, **the serial port**, 115,200 baud. It asks again until a good image came.

**S2 held at the reset** passes over the card and the flash: the way out of a bad kernel there.

    flo64 boot, hardware 20261229
    sd card: loading 000009A0 bytes to 00010000  ok, start at 00010000

A dot comes at each 64 KB. With an image from the serial port nothing is said until it is all there: flo32 found that
the board's USB bridge (BL616) loses bytes that go both ways at the same time.

| it says | |
|---|---|
| `no card` | no answer at all |
| `the card does not start` | an answer, but not the right one, or not within a second |
| `no answer` | from the flash came only ones |
| `it stays busy` | the flash was still erasing or writing after 2 seconds |
| `no image` | block 8 of the card, or the flash's place, does not begin with `flo64img` |
| `bad header` | the header does not add up, or asks for what cannot be |
| `read error` | a block did not come, three times |
| `bad sum` | what lies in the DDR3 now is not what the image's maker saw |
| `the DDR3 gave no answer` | a line did not come from the DDR3 (MEM_STATUS bit 1, `address-map.md`) |
| `it stopped coming` | the serial port was silent for a second in the middle of an image |
| `unexpected exception n at a` | a mistake in the loader or the hardware; it stops |

After a failure on the serial port it waits until the line has been quiet for 1/4 second, then asks again. S1 starts all over.

## The image

A header of 8 cells (64 bytes, the lowest byte first), then the program.

| offset | cell | |
|---|---|---|
| `0x00` | magic | the text `flo64img` |
| `0x08` | load | where the program goes: a multiple of 2 KB (it begins with its vector table), at least `0001_0000` |
| `0x10` | size | its bytes, a multiple of 8, not 0; it must end at or below `3BFF_0000`; in the flash at most `$9F_FFC0` |
| `0x18` | entry | where it starts, normally load: entry 0 of its table |
| `0x20` | sum | of the program's cells: s = 0, then for each cell s = (s xor cell) * `$9E37_79B9_7F4A_7C15`, modulo 2^64 |
| `0x28`, `0x30` | 0 | |
| `0x38` | check | makes the 8 cells add up to 0 |

One wrong cell always changes the sum, and so, but for a chance of 2^-64, do two that changed places (in flo32's plain addition they do not). It is
worked out from the memory after all is loaded, so it checks the DDR3 too.

    python image.py -o kernel.img kernel.bin            a program that lies at $0001_0000
    python image.py --info kernel.img
    python asm.py hello.s build/hello --image           asm.py makes one at once; .org says where it lies

## The handover

| | |
|---|---|
| VEC | load |
| PC | entry |
| r1 | where it came from: 1 the flash, 2 the card, 3 the serial port, as in flo32 |
| r2 | size |
| PSP, RSP | `3BFF_7FF8`, `3BFF_FFF8`: two empty stacks of 32 KB just below the write-through region; their limits are off |
| E | 0, and every interrupt off |
| BOOT_LOCK | 1: the boot RAM is read-only until the next reset |
| the card, the flash | started (25 MHz) if they were tried, their chip selects off |

All other registers hold anything. The program sets up its own stacks first; the loader's code is not needed any more.

## Getting an image there

- **Over the serial port:** `make send PORT=COM4 IMAGE=file`, then press S1 with S2 held (or have no card in the slot). `make send` alone
  sends `hello.img`. 1 MB takes 91 seconds.
- **Onto the card:** the FORTH kernel will do it itself (INSTALL, as in flo32). The image begins at byte 4096 of the card. **An image
  destroys a GPT table,** which has blocks 1 to 33. With the older MBR table (block 0 only) the blocks before the first partition are free, normally 1 MB or more.

- **Into the flash:** `make burn-image IMAGE=file`. The bitstream stays. An image that is to go away again: write 4096 bytes of `$FF` over it.
  The flash is not looked at while the card has a good image.

## The card

CMD0, CMD8, ACMD41, CMD58 at 400 kHz, then CMD17 for one block after the other at 25 MHz at most (DIV
comes from CLK_HZ, so a faster processor changes nothing here). Cards that count bytes (2 GB or less) work too. Nothing is ever written.

**S1 in the middle of a block:** the card goes on sending it and hears no command. If the card does not start, the loader takes
600 bytes from it and tries once more.

## The flash

First 16 ones, which end the continuous reading that another bitstream may have left it in, then `$AB` wakes it up. S1 may have come while a program
erased a sector, so the loader waits until it is not busy, up to 2 seconds. Then READ (`$03`) at 25 MHz, 512 bytes at a time, as many as from the card. There is no
second try: a wrong byte shows in the sum. Nothing is ever written.

## The test

`make test-boot`: the whole computer in simulation, 38 runs, one for each kind of card, flash and serial port, 8 side by side (with Verilator in WSL, 1 minute); each must say exactly what
`boot_test.py` has written down. For the simulation a second of the loader is 1.2 ms, and the serial port is faster.

- A card that counts blocks, one that counts bytes, none, an empty one; S2; S1 in the middle of a block.
- A block that fails twice and then comes, one that fails three times, one that never comes.
- A wrong byte in the header and in the program; nine headers that add up but ask for nonsense (load, size and entry out of range).
- 35 KB, more than the D-cache holds; a program for another address.
- Over the serial port: rubbish before the image, a wrong byte, a bad header with the program still coming, an image that stops in the middle or in its header.
- From the flash: an image while it sleeps, is busy, stays busy, is not there; a wrong byte; the largest size it can have and one cell more; S1 in the middle of
  a block; after a bad image on the card, and not at all after a good one. In all runs any command but the four that read is a mistake.
- A DDR3 that never gets ready, and one that misses a line.
- `hello.s` runs after each good load and checks the handover: r1, r2, both stacks, VEC (exception 3 must reach its table) and BOOT_LOCK.
- A run also ends, and is wrong, when nothing moves on any wire for 4 ms, or when the loader reads more than 100 blocks (the longest image here has 70) or 10 KB of the flash.
- 10 mistakes put into the loader on purpose are all found. Two of them needed a better test: the run with the bad header whose program still
  comes (no pause after a failure), and the limit of 100 blocks (no size check: the loader read on and on).
- 7 more in the part for the flash: six were found at once, the seventh (no pause after waking it up) after the simulated flash got a longer sleep.
