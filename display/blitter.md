# flo64: the blitter

The design of the blitter (2026-12-22). Nothing is built yet; this is what
`blitter.v` is to do. The decisions behind it are in `../docs/plan.md`, "Video and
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
- A graphics layer's screen (`video.md`) is a surface: BASE = GFX_BASE, STRIDE =
  GFX_STRIDE.

## Clipping

With CMD's CLIP set, only pixels inside the clipping rectangle (CLIP_MIN to CLIP_MAX,
both included, in destination coordinates) are written. The rest of the command is
skipped, not drawn and thrown away: a rectangle mostly outside the window costs only
its inside. For COPY, COPY-KEY, BLEND, ROP and EXPAND the source moves with it. STRETCH
keeps its scaling, that of the whole W x H: the pixels inside the rectangle are the same
as without CLIP.

## The operations

| OP | name | what | needs |
|---|---|---|---|
| 0 | FILL | the rectangle W x H at (DST_X, DST_Y) gets COLOUR | DST, SIZE, COLOUR |
| 1 | COPY | the source rectangle to the destination; any overlap: the blitter copies forwards or backwards, as the two positions need | DST, SRC, SIZE |
| 2 | COPY-KEY | as COPY, but a source pixel equal to KEY is not written (transparent; 8 bits: KEY 0 as flo32's pixel 0) | + KEY |
| 3 | BLEND | the source (ARGB8888) over the destination with its alpha, times ALPHA | DST (FMT 1 or 2), SRC, SIZE, ALPHA |
| 4 | FILL-BLEND | COLOUR (ARGB8888) over the rectangle with its alpha, times ALPHA: a see-through panel | DST, SIZE, COLOUR, ALPHA |
| 5 | ROP | each destination pixel's bits = ROP(source bits, destination bits) | DST, SRC, SIZE, ROP |
| 6 | EXPAND | a 1-bit source: 1 is COLOUR (ink), 0 is COLOUR2 (paper), or not written with TRANSPARENT; text in any font, also proportional, into a graphics layer | DST, SRC (1 bit), SIZE, COLOUR, COLOUR2 |
| 7 | LINE | a line from (DST_X, DST_Y) to (X2, Y2), both ends drawn, in COLOUR (Bresenham) | DST, XY2, COLOUR |
| 8 | FRAME | the outline of the rectangle, THICK pixels wide (1 .. 255), in COLOUR | DST, SIZE, THICK, COLOUR |
| 9 | STRETCH | the source rectangle SW x SH onto the destination W x H, nearest pixel; with KEY, as COPY-KEY | DST, SRC, SIZE, SRC_SIZE |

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

**Alpha** (BLEND, FILL-BLEND), as in the video unit: 255 opaque, 0 transparent;
`(a' · src + (256 − a') · dst) / 256` per colour with a' = a + (a >> 7), in DSP slices.
On a 32-bit destination its alpha becomes `a + (dst_a · b' + 128) / 256` with b = 255 − a
and b' = b + (b >> 7): an opaque destination stays opaque. A 16-bit destination has no
alpha.

**LINE** and **FRAME** keep the destination line they are in and write it when they
leave it: a flat line goes at the speed of a fill, a steep one about one DDR3 access a
pixel.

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
- **DONE** is set when the queue is empty and the last command has finished; with
  CTRL's IE it is an interrupt. A command with CMD's IRQ set also sets DONE when it
  finishes, though more may follow.
- **ERROR**: a command whose destination (or source) is outside the write-through
  region is skipped, and ERROR is set; with CTRL's EIE, an interrupt.
- CTRL's ABORT (write) empties the queue and stops the command being drawn; what is
  drawn so far stays.

*Open:* also a chained list of commands in the DDR3.

## Waiting for the screen

CMD's SYNC makes a command wait before it starts:

| SYNC | the command starts |
|---|---|
| 0 | at once |
| 1 | at the start of the next vertical blank |
| 2 | when the video unit's output line reaches SYNC_LINE |

So a picture can be drawn behind the beam in a single screen, without tearing.

## Memory and coherence

- The blitter works only in the cache's **write-through region** (as flo32's in the
  screen's region): screens, tiles, sprite patterns, fonts for EXPAND.
- Before a command starts, the write-combining buffer writes out what the processor
  wrote, so the blitter sees it. The cache keeps no line of the region but the one
  read last, and drops that when the blitter writes it: a read after a blit sees what
  the blitter wrote.
- While a command works, the processor must not write the pixels it works on.
- At the DDR3 the video unit comes first, then the cache, then the blitter. The
  blitter asks for one line at a time, so the processor waits at most one of its
  accesses.

**Speed** (to be measured on the board; the user side of the DDR3 controller at
100 MHz, 32 bytes a tick at most):

| | about |
|---|---|
| FILL | several hundred MB/s to 1 GB/s: a 1280 x 720 32-bit screen in a few ms |
| COPY, COPY-KEY | half of FILL (a read and a write a line) |
| FILL-BLEND | about COPY's (a read and a write a line) |
| BLEND, ROP | about two thirds of COPY's: the destination is read as well (two reads and a write a line) |

## Registers

Offsets from the blitter's base address, `7000_F000` (`../computer/address-map.md`). All
registers are 32 bits wide.

| offset | name | what |
|---|---|---|
| `0x00` | ID | read: the blitter's version |
| `0x04` | STATUS | read: bit 0 BUSY (a command is being drawn), 1 DONE, 2 IE, 3 0, 4 ERROR; bits 12..8 FREE (0 .. 16) |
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
