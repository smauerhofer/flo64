# flo64: the video unit

The design of the video unit (2026-12-22). Nothing is built yet; this is what
`video.v` and its parts are to do. The decisions behind it are in `../docs/plan.md`,
"Video and blitter". The blitter gets its own description, `blitter.md`.

## Overview

    timing generator ──> fetch (DDR3, line buffers) ──> text ──> graphics ──> sprites ──> HDMI
         (mode)              (block RAM)                layer    layer (α)    (α)     └─> RGB LCD
                                  ^
                     copper: register writes in the horizontal blank

- One **timing generator** makes the picture for both outputs, HDMI and the RGB LCD
  connector.
- The **fetch** reads the screens from the DDR3 in 32-byte bursts into line buffers in
  block RAM, one line ahead. The video unit has the highest priority at the DDR3
  controller.
- Two **layers**, text and graphics, whose order each text cell chooses for itself
  (its flags GFX and FRONT, after flo32's LAYER), and the **sprites** with alpha in
  front of both.
- The **copper** writes registers at given lines, in the horizontal blank.

## Output modes

| MODE | output | refresh | pixel clock | H: visible, front, sync, back (total) | V: visible, front, sync, back (total) | sync |
|---|---|---|---|---|---|---|
| 0 | 640 x 480 | 60 Hz | 25.2 MHz | 640, 16, 96, 48 (800) | 480, 10, 2, 33 (525) | − − |
| 1 | 800 x 600 | 60 Hz | 40.0 MHz | 800, 40, 128, 88 (1056) | 600, 1, 4, 23 (628) | + + |
| 2 | 1024 x 768 | 60 Hz | 65.0 MHz | 1024, 24, 136, 160 (1344) | 768, 3, 6, 29 (806) | − − |
| 3 | 1280 x 720 | 60 Hz | 74.25 MHz | 1280, 110, 40, 220 (1650) | 720, 5, 5, 20 (750) | + + |
| 4 | 1920 x 1080 | 30 Hz | 74.25 MHz | 1920, 88, 44, 148 (2200) | 1080, 4, 5, 36 (1125) | + + |

- The HDMI serializers run at 5 times the pixel clock (126, 200, 325, 371.25 MHz).
  Each pixel clock comes from its own PLL output; a glitch-free clock switch picks one.
- **HDMI sound** at 48 kHz: N = 6144, CTS about the pixel clock / 1000 (25,200, 40,000,
  65,000, 74,250).
  The sound has a clock of its own (`../audio/audio.md`), so the hardware counts CTS: the
  pixel clocks in 6144 / 128 = 48 samples.
- *Open:* modes for an RGB LCD panel (its own timing, for example 800 x 480), added
  when a panel is chosen.

### Scaling

Each mode shows the picture **x1, x2 or x3** (MODE's SCALE): every pixel of the
picture is SCALE x SCALE pixels on the output. All coordinates below (viewports,
scrolling, sprites) are in the picture's pixels. A scale is allowed only where it
divides the output evenly:

| MODE | x1 | x2 | x3 |
|---|---|---|---|
| 0 | 640 x 480 | 320 x 240 | − |
| 1 | 800 x 600 | 400 x 300 | − |
| 2 | 1024 x 768 | 512 x 384 | − |
| 3 | 1280 x 720 | 640 x 360 | − |
| 4 | 1920 x 1080 | 960 x 540 | 640 x 360 |

A line of the picture is fetched once and shown SCALE times.

## The layers

Every layer has a **viewport**: a rectangle of the picture (X, Y, W, H) where it is
drawn. Outside its viewport a layer is transparent. Text and graphics each have a
**virtual area** larger than the screen if wanted, and **pixel-smooth scrolling** in X
and Y that wraps round it.

### Composition

Each text cell says, with two flags in byte 1, what its pixels show:

| bit | name | what |
|---|---|---|
| 5 | GFX | the graphics are drawn in this cell, with their alpha |
| 4 | FRONT | with GFX: the ink is in front of the graphics; without GFX: no effect |

| GFX, FRONT | the cell shows, front to back | flo32's LAYER |
|---|---|---|
| 0, 0 | the text alone: ink, paper | 0 |
| 0, 1 | the text alone (FRONT does nothing without GFX) | (1 was "graphics alone") |
| 1, 0 | the graphics over the text: the pixel with its alpha, over ink and paper | 2 |
| 1, 1 | the ink over the graphics: ink, else the pixel with its alpha over the paper | 3 |

- The flags are independent: `OR GFX` puts the graphics into cells and `AND NOT GFX`
  takes them out, the text always stays; FRONT can be set beforehand and counts only
  where GFX is set.
- A character written the usual way (both flags 0) is plain text.
- **The graphics alone** (flo32's LAYER 1): GFX with a blank character, a space: the
  graphics over the paper.
- With a palette whose entry 0 is transparent (alpha 0), an 8-bit picture behaves as
  flo32's, where a pixel 0 lets the text through.
- The flags belong to the character: they move with the text (smooth scrolling, the
  text window, another TXT_BASE); the pixels do not.
- Where there is no text (outside the text layer's viewport, or text off), the
  graphics are drawn over the background colour BACK. Where there are no graphics
  (outside their viewport, or graphics off), the pixel is transparent.
- The sprites are in front of everything, sprite 127 at the back, sprite 0 in front:

      c = sprite 127 over c, ... , sprite 0 over c

**Alpha:** 8 bits, 255 opaque, 0 transparent. "src over dst" is
`(a' · src + (256 − a') · dst) / 256` per colour, with a' = a + (a >> 7) (0 .. 256, as in
flo32), so that 255 is fully opaque; in DSP slices. A layer's or a
sprite's global alpha (ALPHA, 255 after reset) multiplies each pixel's own alpha.

### The text layer

**A cell** is 32 bits, as in flo32:

| byte | what |
|---|---|
| 0 | the character's code (0 .. 255) |
| 1 | bits 3..0 the font (0 .. 15); bit 4 FRONT, bit 5 GFX (see Composition); bit 6 FLASH (bit 14 of the word); bit 7 BLINK (bit 15 of the word) |
| 2 | the paper colour (a palette number) |
| 3 | the ink colour (a palette number) |

The paper and the ink come from the palette; their alpha does not count (the text is
opaque).

- **Cells of 8 x 8 or 8 x 16** (TXT_CTRL bit 1). At 1280 x 720 x1 with 8 x 16:
  160 x 45 cells; at 640 x 360 with 8 x 8: 80 x 45.
- **The cells in memory:** row r, column c of the virtual area at
  `TXT_BASE + r * TXT_STRIDE + c * 4`. The virtual area is TXT_VW x TXT_VH cells;
  scrolling (TXT_SX, TXT_SY, in pixels) wraps round it.
- **The text window**, as in flo32: a band of TXT_ROWS rows from TXT_TOP whose text
  goes round by TXT_OFFSET rows; scrolling the band up one row is OFFSET + 1 and one
  new row written. TXT_ROWS = 0: no band. The band counts in the rows of the screen,
  after the smooth scrolling.
- **BLINK and FLASH**, as in flo32: blinking characters are shown for RATE frames, then
  hidden for RATE frames (30 after reset: once a second at 60 frames; 0: always shown).
  HIDDEN (TXT_BLINK bit 8) changes in the vertical blank only.
  - A **BLINK** character that is hidden is drawn all in its paper colour, and its ink
    counts for no collision. With GFX and FRONT a hidden character lets the graphics
    through.
  - A **FLASH** character (a cursor) is drawn with ink and paper swapped while HIDDEN
    is 0, and as it is while HIDDEN is 1; with RATE 0 it stays swapped. It changes its
    colours, not its shape: its collisions are its ink's, whichever way it is drawn.
- **The fetch:** a line's graphics are fetched only if they can be seen: a cell of it
  that is shown has GFX set (known once its text row is in), or part of the graphics'
  viewport on this line has no text over it (outside the text's viewport, or text off).
  So, as in flo32, rows of plain text cost no graphics from the DDR3.

**The fonts:** 16 fonts of 256 characters in block RAM (the font RAM, 64 KB). Each
character has 16 bytes, one a row, the top row first, bit 7 the pixel on the left;
a font of 8 x 8 uses rows 0 .. 7 and leaves 8 .. 15 unused. Character ch of font f,
row y: font RAM byte `f * 4096 + ch * 16 + y`. FORTH loads fonts from the SD card into
it, as in flo32.

### The graphics layer

- **The pixels in memory:** line y of the virtual area at `GFX_BASE + y * GFX_STRIDE`
  (GFX_STRIDE in bytes, a multiple of 32). The virtual area is GFX_VW x GFX_VH pixels;
  scrolling (GFX_SX, GFX_SY) wraps round it.
- **Formats** (GFX_CTRL's FMT):

| FMT | bits a pixel | what |
|---|---|---|
| 0 | 1 | palette number PAL_OFS + p; bit 7 of a byte the pixel on the left |
| 1 | 2 | palette number PAL_OFS + p; bits 7..6 the pixel on the left |
| 2 | 4 | palette number PAL_OFS + p; bits 7..4 the pixel on the left |
| 3 | 8 | palette number p |
| 4 | 16 | RGB565, opaque but for the colour KEY (transparent) |
| 5 | 32 | ARGB8888: bits 31..24 alpha, 23..16 red, 15..8 green, 7..0 blue |

  Paletted pixels take their alpha from the palette entry.

### The palette

256 entries of 32 bits, ARGB8888, shared by the text, the paletted graphics and the
8-bit sprites. It can be written at any time; the copper changes it between lines.

### The sprites

**128 sprites**, up to **32 on a line**. A line with more shows the 32 with the lowest
numbers and sets SPR_STATUS bit 0 (OVERFLOW).

**The sprite table** (in block RAM): 16 bytes a sprite, sprite n at `SPR_TABLE + 16 n`:

| offset | bits | what |
|---|---|---|
| +0 | 15..0 | X (signed, picture pixels; the sprite's left edge) |
| | 31..16 | Y (signed; its top edge) |
| +4 | 31..0 | PATTERN: the pattern's address in DDR3 (a multiple of 32; for 16 x 16 with 8 bits, of 16) |
| +8 | 0 | ENABLE |
| | 2..1 | SIZE: 0 16 x 16, 1 32 x 32, 2 64 x 64 |
| | 3 | FMT: 0 8 bits through the palette (0 transparent, as in flo32), 1 ARGB8888 |
| | 4, 5 | FLIPX, FLIPY |
| | 7..6 | SCALEX: 0 x1, 1 x2, 2 x4 |
| | 9..8 | SCALEY: the same |
| | 23..16 | PAL_OFS: added to an 8-bit pattern's numbers (but 0) |
| | 31..24 | ALPHA: the sprite's global alpha |
| +12 | 15..0 | PSTRIDE: bytes from one pattern row to the next (0: the rows packed, SIZE x bytes a pixel); a sprite sheet with several patterns side by side. A multiple of 32; for 16 x 16 with 8 bits, of 16 |
| | 31..16 | not used |

- **The patterns are in DDR3** (in the write-through region). For each line the video
  unit finds the sprites on the next line and fetches their pattern rows into a
  sprite line buffer. At most 32 sprites of 64 pixels in 32 bits: 8 KB a line.
  *Later:* patterns in block RAM, if enough is left.
- **A frame shows one table:** the table is copied for the display at the start of the
  vertical blank, unless SPR_CTRL's HOLD is set.
- **Collisions**, as in flo32: sprite with sprite (SS_COLL) and sprite with background
  (SB_COLL: an opaque sprite pixel over a graphics pixel with alpha > 0 or a text ink
  pixel), one bit a sprite, 128 bits each in 4 registers, collected until read.

## No tearing

BACK and all registers of the two layers (TXT_CTRL .. TXT_WIN, GFX_CTRL .. GFX_KEY)
are **shadowed**: a write goes into the shadow, and at the start of every vertical blank
all the shadows are taken into the registers. STATUS bit 1 (PENDING) says a written
shadow is waiting; the frame interrupt comes when it has been taken. Double buffering:
draw into the hidden screen, write GFX_BASE, wait for the frame interrupt. Registers
that belong together (a new format, stride and base) are written right after a frame
interrupt, so that one vertical blank takes them all.

The copper writes the registers themselves, not their shadows, so what it writes into a
shadowed register lasts until the end of the frame: the next vertical blank takes the
shadows again. The palette has no shadow: a colour the copper changes stays, until the
copper or the program writes it again. When the copper's writes count
depends on what the register does, as the fetch is a line of the picture ahead:

- what is used while a line is drawn (the palette, BACK, GFX_CTRL's ALPHA and PAL_OFS,
  GFX_KEY):
  on the next output line;
- what steers the graphics' fetch (GFX_BASE, GFX_STRIDE, GFX_VSIZE, GFX_SCROLL): on the
  first line of the picture not fetched yet, the one after the next. For a new
  GFX_BASE from output line n on, WAIT for line n - 1 - SCALE (SCALE 1, 2 or 3);
- what steers the text's fetch (TXT_BASE, TXT_STRIDE, TXT_VSIZE): on the first row of
  cells not fetched yet.

## The copper

A list of up to **1024 commands** in block RAM (COP_LIST), 8 bytes each (+0 the low
word, +4 the high word):

| high bits 31..30 | command | what |
|---|---|---|
| 00 | MOVE | write the low word into the register at offset high bits 13..0 (the video unit's registers and the palette) |
| 01 | WAIT | wait for the horizontal blank after line high bits 11..0 of the output |
| 10 | IRQ | the copper interrupt (IRQ_STATUS bit 3) |
| 11 | END | stop until the next frame |

The copper starts at entry COP_START at the start of each vertical blank, after the
shadows are taken, when COP_CTRL bit 0 is set. MOVEs after a WAIT run in that line's horizontal blank, one a
pixel clock (the shortest blank, mode 0, has 160).

## Interrupts

| IRQ_STATUS bit | interrupt | when | cleared by |
|---|---|---|---|
| 0 | 1 | the line interrupt: the end of the visible pixels of line IRQ_LINE (or every line, IRQ_CTRL bit 2) | writing 1 to bit 0 |
| 1 | 4 | the frame interrupt: the start of the vertical blank, after the shadows are taken | writing 1 to bit 1 |
| 2 | 4 | a sprite collision (SPR_CTRL bits 1, 2) | writing 1 to bit 2 |
| 3 | 1 | the copper's IRQ | writing 1 to bit 3 |

IRQ_CTRL bits 0, 1, 3 enable them; bit 2 makes the line interrupt come on every line.

The video unit has two numbers of the interrupt controller: 1 (urgent: line, copper) and
4 (frame, collisions), so the line interrupt can interrupt a frame handler. Each handler
clears only its own bits.

## Registers

Offsets from the video unit's base address, `7010_0000` (`../computer/address-map.md`).
All registers are 32 bits wide.

| offset | name | what |
|---|---|---|
| `0x000` | ID | read: the video unit's version |
| `0x004` | MODE | bits 2..0 the output mode; bits 5..4 SCALE (0 x1, 1 x2, 2 x3); bit 8 HDMI on, bit 9 LCD on |
| `0x008` | STATUS | read: bit 0 in the vertical blank, bit 1 PENDING (a shadow waits) |
| `0x00C` | LINE | read: the output line being shown |
| `0x010` | FRAME | read: frames since reset |
| `0x014` | BACK | the background colour (ARGB, alpha not used) |
| `0x020` | IRQ_LINE | bits 11..0: the line of the line interrupt |
| `0x024` | IRQ_CTRL | see Interrupts |
| `0x028` | IRQ_STATUS | see Interrupts |
| `0x040` | TXT_CTRL | bit 0 on; bit 1 cells of 8 x 16 (0: 8 x 8) |
| `0x044` | TXT_BASE | the cells' address in DDR3 (a multiple of 32) |
| `0x048` | TXT_STRIDE | bytes from one row of cells to the next (a multiple of 32) |
| `0x04C` | TXT_VSIZE | bits 15..0 TXT_VW, 31..16 TXT_VH: the virtual area in cells |
| `0x050` | TXT_SCROLL | bits 15..0 TXT_SX, 31..16 TXT_SY: in pixels |
| `0x054` | TXT_VIEW_POS | bits 15..0 X, 31..16 Y: the viewport's top left |
| `0x058` | TXT_VIEW_SIZE | bits 15..0 W, 31..16 H |
| `0x05C` | TXT_WIN | bits 7..0 TOP, 15..8 ROWS, 23..16 OFFSET: the text window |
| `0x060` | TXT_BLINK | bits 7..0 RATE; bit 8 HIDDEN (read) |
| `0x080` | GFX_CTRL | bit 0 on; bits 3..1 FMT; bits 15..8 ALPHA; bits 23..16 PAL_OFS |
| `0x084` | GFX_BASE | the pixels' address in DDR3 (a multiple of 32) |
| `0x088` | GFX_STRIDE | bytes from one line to the next (a multiple of 32) |
| `0x08C` | GFX_VSIZE | bits 15..0 GFX_VW, 31..16 GFX_VH: in pixels |
| `0x090` | GFX_SCROLL | bits 15..0 GFX_SX, 31..16 GFX_SY |
| `0x094` | GFX_VIEW_POS | bits 15..0 X, 31..16 Y |
| `0x098` | GFX_VIEW_SIZE | bits 15..0 W, 31..16 H |
| `0x09C` | GFX_KEY | FMT 4: the RGB565 colour that is transparent |
| `0x0C0` | SPR_CTRL | bit 0 on; bit 1 SS collision interrupt, bit 2 SB collision interrupt; bit 3 HOLD |
| `0x0C4` | SPR_STATUS | read: bit 0 OVERFLOW (a line had more than 32); cleared by the read |
| `0x0D0 .. 0x0DC` | SS_COLL | 128 bits, sprite n in bit n % 32 of word n / 32; cleared by reading |
| `0x0E0 .. 0x0EC` | SB_COLL | the same |
| `0x100` | COP_CTRL | bit 0 on |
| `0x104` | COP_START | bits 9..0: the first entry |
| `0x108` | COP_PC | read: the entry being run |
| `0x400 .. 0x7FF` | PALETTE | 256 entries, ARGB8888 |
| `0x800 .. 0xFFF` | SPR_TABLE | 128 sprites of 16 bytes |
| `0x2000 .. 0x3FFF` | COP_LIST | 1024 commands of 8 bytes |
| `0x10000 .. 0x1FFFF` | FONTS | 16 fonts of 4 KB |

After reset: MODE 3 (1280 x 720), SCALE x2 (640 x 360), HDMI on; text on with 8 x 8
cells, 80 x 45, viewport the whole picture; graphics, sprites and copper off; the
palette's colours and fonts 0 .. 4 as in flo32 (flo32's palette entries are ABGR: red
and blue change places).

## Memory and bandwidth

- Screens and patterns must be in the **write-through region** (WT_BASE and WT_SIZE,
  `../computer/address-map.md`): writes go to the DDR3 through flo32's write-combining,
  gathered and sent after a short delay or when a line is complete.
- What a line takes from the DDR3 (32-bit graphics, x1):

| MODE | graphics | text (8 x 8) | sprites (worst) | a second | |
|---|---|---|---|---|---|
| 3 (720p60) | 5,120 bytes | 640 bytes per cell row | 8 KB | about 230 MB/s + sprites | |
| 4 (1080p30) | 7,680 bytes | 960 bytes per cell row | 8 KB | about 250 MB/s + sprites | |

  The DDR3 gives about 2 GB/s in practice; the processor and the blitter have the rest.
- Line buffers in block RAM: two lines of the widest graphics (2 x 7.5 KB), two rows of
  text cells, the sprite line buffer.
