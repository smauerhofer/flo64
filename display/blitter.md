# flo64: the blitter

The blitter, designed 2026-12-22, built and simulated 2026-12-27 ("How it is built", at the end); **not yet on the
board.** The decisions behind it are in `../docs/plan.md`, "Video and
blitter"; the screens it draws into are in `video.md`.

## Overview

The blitter draws rectangles, lines and pictures in the DDR3 by itself while the
processor goes on. Compared with flo32's:

| | flo32 | flo64 |
|---|---|---|
| data path | a 32-bit word | a whole DDR3 line: 32 bytes |
| units | bytes | pixels of 8, 16 or 32 bits |
| sizes | up to 1023 x 1023 bytes | up to 4095 x 4095 pixels |
| operations | FILL, COPY, COPY-KEY | FILL, COPY, COPY-KEY, BLEND, FILL-BLEND, ROP, EXPAND, LINE, FRAME, STRETCH |
| overlap | only DST below SRC | any: the direction is chosen by itself |
| clipping | none | a rectangle in hardware |
| commands | one at a time, poll BUSY | a queue of 16, an interrupt when it is empty |
| start | at once | at once, at the vertical blank, or at a line |

## Surfaces and coordinates

A **surface** is a picture in the DDR3: its pixel (0, 0) at BASE, STRIDE bytes from
one line to the next. Pixel (x, y) of a surface of format FMT is at

    BASE + y * STRIDE + x * (1, 2 or 4 bytes)

- Every command has a destination surface (DST_BASE, DST_STRIDE) and a position on it
  (DST_X, DST_Y, signed); most have a size W x H (1 .. 4095 each).
- COPY, COPY-KEY, BLEND, ROP, EXPAND and STRETCH also have a source (SRC_BASE,
  SRC_STRIDE, SRC_X, SRC_Y).
- **FMT** (in CMD): 0 8 bits, 1 16 bits (RGB565), 2 32 bits (ARGB8888). Source and
  destination have the same format, but for EXPAND (a 1-bit source) and BLEND (a
  32-bit source onto 16 or 32 bits).
- A surface's lines start anywhere; the blitter handles the bytes at both ends of a
  line with the DDR3's byte masks, without reading first.
- **Whole pixels:** a BASE and a STRIDE are taken as multiples of the pixel's size; the lower bits do not count. (EXPAND's
  source may begin at any byte.) A STRIDE may be negative: the picture stands on its head.
- **The rows of the destination must not lie over each other** (STRIDE at least the width in bytes) for the operations that read
  the destination or may go backwards: COPY, COPY-KEY, BLEND, FILL-BLEND, ROP. Otherwise it is not defined which row wins.
- A size of 0 draws nothing.
- A graphics layer's screen (`video.md`) is a surface: BASE = GFX_BASE, STRIDE =
  GFX_STRIDE.

## Clipping

With CMD's CLIP set, only pixels inside the clipping rectangle (CLIP_MIN to CLIP_MAX,
both included, in destination coordinates) are written. The rest of the command is
skipped, not drawn and thrown away: a rectangle mostly outside the window costs only
its inside. (Only a slanted LINE goes along its pixels outside, a tick each.) For COPY, COPY-KEY, BLEND, ROP and EXPAND the source moves with it. STRETCH
keeps its scaling, that of the whole W x H: the pixels inside the rectangle are the same
as without CLIP.

## The operations

| OP | name | what | needs |
|---|---|---|---|
| 0 | FILL | the rectangle W x H at (DST_X, DST_Y) gets COLOUR | DST, SIZE, COLOUR |
| 1 | COPY | the source rectangle to the destination; any overlap on one surface (the same STRIDE, positive): the blitter copies forwards or backwards, as the two positions need. ROP and a BLEND of 32 bits too | DST, SRC, SIZE |
| 2 | COPY-KEY | as COPY, but a source pixel equal to KEY is not written (transparent; 8 bits: KEY 0 as flo32's pixel 0) | + KEY |
| 3 | BLEND | the source (ARGB8888) over the destination with its alpha, times ALPHA | DST (FMT 1 or 2), SRC, SIZE, ALPHA |
| 4 | FILL-BLEND | COLOUR (ARGB8888) over the rectangle with its alpha, times ALPHA: a see-through panel | DST, SIZE, COLOUR, ALPHA |
| 5 | ROP | each destination pixel's bits = ROP(source bits, destination bits) | DST, SRC, SIZE, ROP |
| 6 | EXPAND | a 1-bit source: 1 is COLOUR (ink), 0 is COLOUR2 (paper), or not written with TRANSPARENT; text in any font, also proportional, into a graphics layer | DST, SRC (1 bit), SIZE, COLOUR, COLOUR2 |
| 7 | LINE | a line from (DST_X, DST_Y) to (X2, Y2), both ends drawn, in COLOUR (Bresenham) | DST, XY2, COLOUR |
| 8 | FRAME | the outline of the rectangle, THICK pixels wide (1 .. 255), in COLOUR | DST, SIZE, THICK, COLOUR |
| 9 | STRETCH | the source rectangle SW x SH onto the destination W x H, nearest pixel: pixel i comes from (2 i + 1) SW / 2 W, rounded down; with KEY, as COPY-KEY | DST, SRC, SIZE, SRC_SIZE |

EXPAND's, STRETCH's and BLEND's (onto 16 bits) source must not overlap the destination. An OP above 9, FMT 3, or BLEND and FILL-BLEND with
FMT 0 draw nothing and set ERROR.

**EXPAND's source:** SRC_BASE and SRC_STRIDE in bytes, SRC_X in pixels (bits), bit 7
of a byte the pixel on the left, as the fonts. The source must be in the DDR3: a font
the blitter draws with is copied there (FORTH loads fonts from the SD card into both
the video unit's font RAM and the DDR3).

**ROP:** a truth table of 4 bits. Bit `2 s + d` of ROP is the result for source bit s
and destination bit d:

| ROP | result | | ROP | result |
|---|---|---|---|---|
| `0x0` | 0 | | `0x8` | src AND dst |
| `0x3` | NOT src | | `0xC` | src (a copy) |
| `0x5` | NOT dst | | `0xE` | src OR dst |
| `0x6` | src XOR dst | | `0xF` | 1 |

**Alpha** (BLEND, FILL-BLEND), as in the video unit: 255 opaque, 0 transparent; first a = src_a · (ALPHA + (ALPHA >> 7)) / 256, then
`(a' · src + (256 − a') · dst) / 256` per colour with a' = a + (a >> 7), in DSP slices.
On a 32-bit destination its alpha becomes `a + (dst_a · b' + 128) / 256` with b = 255 − a
and b' = b + (b >> 7): an opaque destination stays opaque. A 16-bit destination has no
alpha; its colours are widened to 8 bits as the video unit does it, and cut off again.

**LINE:** a flat or an upright one is drawn as a rectangle, so a flat one is as fast as a fill. A slanted one takes a tick a pixel, and a
DDR3 access whenever it comes into another line of 32 bytes. With dx, dy the distances, err = dx − dy at the start: after each pixel
e = 2 err; if e > −dy a step in x (err −= dy), if e < dx a step in y (err += dx).

**FRAME** is four rectangles, or one if nothing is left inside.

## The queue

Commands go into a **queue of 16**:

1. Write the parameters (DST_BASE .. SYNC_LINE). They stay as they are after a command,
   so the next one needs only what changes.
2. Write CMD: the parameters and CMD are copied into the queue, and the blitter takes
   the commands in order.

- STATUS's FREE says how many entries are free. A write to CMD with no entry free raises
  **exception 14**, the blitter's own (`../cpu/isa.md`, "A device without room"): nothing
  is queued and nothing lost, and the handler's RTI writes CMD again. The parameters must
  still be the same then: a program that shares the blitter with other tasks holds it
  from the first parameter to CMD.
- **BUSY** is 1 as long as a command is drawn or waits.
- **DONE** is set when the queue is empty and the last command has finished, with all it wrote at the DDR3: every later read sees it; with
  CTRL's IE it is an interrupt. A command with CMD's IRQ set also sets DONE when it
  finishes, though more may follow.
- **ERROR**: a command that comes to a DDR3 line outside the write-through region, of the destination or the source, ends there, and
  ERROR is set; with CTRL's EIE, an interrupt. What it drew before stays. Nothing outside is ever read or written. The next command goes on.
- CTRL's ABORT (write) empties the queue and stops the command being drawn; what is
  drawn so far stays, and BUSY goes to 0 when it is written. ABORT does not set DONE. A reset does the same.

*Open:* also a chained list of commands in the DDR3.

## Waiting for the screen

CMD's SYNC makes a command wait before it starts:

| SYNC | the command starts |
|---|---|
| 0 | at once |
| 1 | at the start of the next vertical blank |
| 2 | when the video unit's output line is SYNC_LINE: at once if it is there just now |

So a picture can be drawn behind the beam in a single screen, without tearing. If no picture runs, such a command waits for ever; ABORT ends that.

## Memory and coherence

- The blitter works only in the cache's **write-through region** (as flo32's in the
  screen's region): screens, tiles, sprite patterns, fonts for EXPAND.
- Before a command starts, the write-combining buffer writes out what the processor
  wrote, so the blitter sees it. The cache keeps no line of the region but the one
  read last, and drops that when the blitter writes it: a read after a blit sees what
  the blitter wrote.
- While a command works, the processor must not write the pixels it works on.
- At the DDR3 the video unit comes first, then the cache, then the blitter. The
  blitter has at most 16 reads on their way, whose lines may come before the processor's.

**Speed** on the DDR3's model, with nobody else at the DDR3 (`make speed`: 100 x 50 pixels at any place in the lines, with the start and the
end of the command). The real DDR3 needs time to turn between reading and writing, which the model does not know: **to be measured on the board.**

| | pixels a tick of 50 MHz | MB/s |
|---|---|---|
| FILL, 32 bits | 6.4 | 1285 |
| FILL, 8 bits | 15.3 | 766 |
| COPY, 32 bits | 3.2 | 654 |
| COPY-KEY, 16 bits | 5.9 | 594 |
| EXPAND, 32 bits | 3.8 | 762 |
| ROP, 32 bits | 2.1 | 431 |
| BLEND, FILL-BLEND, 32 bits | 1.8 | 362 |
| BLEND, 16 bits | 2.1 | 212 |
| STRETCH, LINE | 0.8 | 160 at 32 bits |

## Registers

Offsets from the blitter's base address, `7000_F000` (`../computer/address-map.md`). All
registers are 32 bits wide. Only ID, STATUS and CTRL can be read; the others give 0. After reset all are 0, but ALPHA 255 and THICK 1.

| offset | name | what |
|---|---|---|
| `0x00` | ID | read: the blitter's version, 1 |
| `0x04` | STATUS | read: bit 0 BUSY (a command is being drawn or waits), 1 DONE, 2 IE, 3 0, 4 ERROR; bits 12..8 FREE (0 .. 16) |
| `0x08` | ACK | write: bit 1 clears DONE, bit 4 ERROR |
| `0x0C` | CTRL | bit 0 IE (DONE interrupt), bit 1 EIE (ERROR interrupt); bit 31 ABORT (write 1) |
| `0x20` | DST_BASE | the destination's pixel (0, 0) in DDR3 |
| `0x24` | DST_STRIDE | bytes from one destination line to the next |
| `0x28` | DST_XY | bits 15..0 DST_X, 31..16 DST_Y (signed) |
| `0x2C` | SIZE | bits 11..0 W, 27..16 H (1 .. 4095) |
| `0x30` | SRC_BASE | the source's pixel (0, 0) in DDR3 |
| `0x34` | SRC_STRIDE | bytes from one source line to the next |
| `0x38` | SRC_XY | bits 15..0 SRC_X, 31..16 SRC_Y (signed) |
| `0x3C` | SRC_SIZE | STRETCH: bits 11..0 SW, 27..16 SH |
| `0x40` | COLOUR | the colour in the destination's format (BLEND's, FILL-BLEND's: ARGB8888); EXPAND's ink |
| `0x44` | COLOUR2 | EXPAND's paper |
| `0x48` | KEY | COPY-KEY's, STRETCH's transparent colour |
| `0x4C` | ALPHA | bits 7..0: the global alpha (255 after reset) |
| `0x50` | XY2 | LINE's other end: bits 15..0 X2, 31..16 Y2 (signed) |
| `0x54` | THICK | FRAME: bits 7..0, 1 .. 255 |
| `0x60` | CLIP_MIN | bits 15..0 X0, 31..16 Y0 |
| `0x64` | CLIP_MAX | bits 15..0 X1, 31..16 Y1 (included) |
| `0x68` | SYNC_LINE | bits 11..0: the output line for SYNC 2 |
| `0x70` | CMD | write: queue the command (exception 14 when the queue is full). bits 3..0 OP; 5..4 FMT; 9..6 ROP; 10 CLIP; 11 TRANSPARENT (EXPAND); 12 KEY (STRETCH); 14..13 SYNC; 15 IRQ |

The blitter's interrupt is number 7 of the interrupt controller (DONE and ERROR).

## How it is built

| file | |
|---|---|
| `blitter.v` | the registers, the queue, when a command starts and ends |
| `blitwalk.v` | works out what a command touches: clipping, addresses, direction, the rows and their groups of pixels; asks for the lines |
| `blitdraw.v` | draws: shifts the source to its place, works out the pixels, gathers the bytes of a line |
| `blitport.v` | the way to the DDR3 controller's clock: 16 orders there, 16 lines back |
| `blitter_tb.v` | the test |

- **It runs on the processor's clock,** 50 MHz, not on the DDR3 controller's 100, where there is no time to spare. One line of 32 bytes a tick
  is 1.6 GB/s, more than the DDR3 gives.
- **`blitwalk.v` runs ahead.** It cuts the rectangle, multiplies out the first addresses (about 15 ticks), and then gives a group of pixels a
  tick: a whole line of the destination, or 4 pixels with alpha (there are 4 x 5 multipliers for them), or one pixel for STRETCH and LINE. For each it asks for the
  lines that are not there yet and leaves a step for `blitdraw.v`. So up to 16 reads are on their way at once.
- **Of the source two lines are kept,** the last ones that came. A line that the next group or the next row needs again is not read again.
- **Whether there is room** for one more line to be asked for comes from a register, with two places kept back for it. That costs up to 10 % of the speed
  of EXPAND, 5 % of COPY's, and takes the blitter off the list of the computer's slowest ways.
- **`blitdraw.v`** takes a step when its lines have come. Nothing stops a step on its way: it goes only if `blitport.v` will have room for what it writes.
- **The next command starts** when all of the last one is on its way to the DDR3, in order; so it reads what that one wrote.
- **The processor's stores:** the D-cache says whether something from before the last access to a device still waits (`old`), `ddr3.v`
  whether it works for the processor (`busy`). A command starts after a tick without both.
- **The size:** about 10,800 LUTs, 6,500 registers, 12 of the 298 DSP blocks, and no block RAM: its small memories are LUT RAM.
- **STRETCH** divides four times for its start and its steps, 110 ticks a command.

## Tested

`make blits` (in `make test`, too): 240 runs with 218,000 commands at random, 117 million pixels: every operation and format, overlaps in all
directions, clipping, negative strides, sizes up to 4095, waiting for the picture, commands that leave the region, ABORT and resets in the middle. A second
description in the bench draws pixel by pixel; after each batch the whole region is compared, and no order may ever go outside. 40 more runs do one operation alone. The processor and
the video unit use the DDR3 at the same time and look at their lines. 0 wrong.

A short run also goes through Icarus Verilog, which knows undefined values.

49 mistakes put in on purpose: 44 are found, one of them (bytes left over after an error in the middle of a line) only by runs of one operation alone;
such runs are in `make blits` too. Five are not found:

- a line read that is not needed: it only costs time;
- two in FRAME, where its parts lie over each other in the same colour;
- the limit of 16 lines on their way, and the DDR3 port's limit for the blitter: other limits keep them already.

**After an ABORT** the blitter waits for the lines that are still on their way (2026-12-29: now a test shows that it does, and must). The bench took any pixel for right that the broken-off
command might have drawn, also one made of a line that came too late. Now a COPY follows the ABORT at once, from a place nobody has touched, and every byte of it must be right; and when BUSY ends, no order and no line may be on its way.
Four mistakes in this wait are found, three of them by the COPY in every one of 48 runs; the fourth, not waiting for the last writes, by the look at BUSY.

In the computer: `test.s` (`../computer/computer.md`), with the copy of what the processor stored just before, exception 14 and interrupt 7.
