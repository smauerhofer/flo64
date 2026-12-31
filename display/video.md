# flo64: the video unit

The design of the video unit (2026-12-22; how it is built: 2026-12-26, at the end). This is what
`video.v` and its parts are to do; built are the HDMI output, the text, the graphics and the sprites. The decisions behind it are in `../docs/plan.md`,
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
  One PLL makes them all; writing MODE sets its dividers anew ("How it is built").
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

  They are worked out from the front to the back, which gives the same but for the rounding ("Step 4"): each sprite pixel adds
  k = (256 − cover) · a' / 256 of its colour and k to the cover, and what is behind gets (256 − cover) / 256; all rounded down.

**Alpha:** 8 bits, 255 opaque, 0 transparent. "src over dst" is
`(a' · src + (256 − a') · dst) / 256` per colour, with a' = a + (a >> 7) (0 .. 256, as in
flo32), so that 255 is fully opaque; in DSP slices. A layer's or a
sprite's global alpha (ALPHA, 255 after reset) multiplies each pixel's own alpha.

### The text layer

**A cell** is 32 bits, as in flo32:

| byte | what |
|---|---|
| 0 | the character's code (0 .. 255) |
| 1 | bits 2..0 the font (0 .. 7), bit 3: each row twice (see The fonts); bit 4 FRONT, bit 5 GFX (see Composition); bit 6 FLASH (bit 14 of the word); bit 7 BLINK (bit 15 of the word) |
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

**The fonts:** 8 fonts of 256 characters in block RAM (the font RAM, 32 KB). Each
character has 16 bytes, one a row, the top row first, bit 7 the pixel on the left;
a font of 8 x 8 uses rows 0 .. 7 and leaves 8 .. 15 unused.
**Fonts 8 .. 15 are fonts 0 .. 7 with each row twice:** row y of the cell shows row y / 2 of the character. So a font of 8 x 8 fills cells of
8 x 16 without a second copy, as font f + 8; a font that has 16 rows of its own is shown there as font f. (Until 2026-12-31 there were 16 fonts,
and fonts 8 .. 12 were such copies.) Character ch of font f,
row y: font RAM byte `f * 4096 + ch * 16 + y`, f = 0 .. 7. FORTH loads fonts from the SD card into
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
numbers and sets SPR_STATUS bit 0 (OVERFLOW). So does a line with more pixels than there is time to draw ("Step 4"); there
the sprites with the highest numbers are missing, the last one perhaps in part. A sprite wholly left or right of the picture does not count.

**The sprite table** (in block RAM): 16 bytes a sprite, sprite n at `SPR_TABLE + 16 n`:

| offset | bits | what |
|---|---|---|
| +0 | 15..0 | X (signed, picture pixels; the sprite's left edge) |
| | 31..16 | Y (signed; its top edge) |
| +4 | 31..0 | PATTERN: the pattern's address in DDR3 (a multiple of 32; for 16 x 16 with 8 bits, of 16) |
| +8 | 0 | ENABLE |
| | 2..1 | SIZE: 0 16 x 16, 1 32 x 32, 2 64 x 64 (3 counts as 2) |
| | 3 | FMT: 0 8 bits through the palette (0 transparent, as in flo32), 1 ARGB8888 |
| | 4, 5 | FLIPX, FLIPY |
| | 7..6 | SCALEX: 0 x1, 1 x2, 2 x4 (3 counts as 2) |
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
  vertical blank, before the frame interrupt, unless SPR_CTRL's HOLD is set (or the sprites are off). So a handler
  of that interrupt may write the table at once.
- **Collisions**, as in flo32: sprite with sprite (SS_COLL) and sprite with background
  (SB_COLL: over a graphics pixel with alpha > 0 or a text ink pixel), one bit a sprite, 128 bits each in 4 registers,
  collected until read. A sprite pixel counts if its alpha, with the sprite's ALPHA, is not 0. SS_COLL gets all sprites that meet
  at a pixel, SB_COLL only the front one there. A frame's collisions arrive about three lines after its end, so after the
  frame interrupt; at the interrupt for them (SPR_CTRL bits 1, 2) the first ones are there, and all of them about 40 us later at most.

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

- **what is used while a line is shown** (BACK, the palette, GFX_CTRL's ALPHA and PAL_OFS, GFX_KEY): on the next output line;
- **what the graphics' fetch uses** (GFX_BASE, GFX_STRIDE, GFX_VSIZE, GFX_SCROLL, GFX_CTRL's on and FMT; and the palette for the
  sprites): the fetch of a picture line begins with the first output line of the one before it. For new values from output line n on, WAIT for
  line n - 1 - SCALE (SCALE 1, 2 or 3; n the first output line of a picture line). A line keeps what it was fetched with until it has been shown;
- **what the text's fetch uses** (TXT_BASE, TXT_STRIDE, TXT_VSIZE, TXT_WIN, TXT_SCROLL): a row of cells is fetched when the first line of the row before it begins,
  so a change counts for the first row whose fetch has not begun. TXT_SY's lines within a cell cannot change in the middle of a frame, only its whole cells;
- **at the start of the list, before the first WAIT**: all of them for the whole frame;
- the viewports, TXT_CTRL and TXT_BLINK are for the start of the list only: later the text or the graphics may be wrong until the end of the frame.
  To switch the text off for some lines, use TXT_BASE with empty cells.

## The copper

A list of up to **1024 commands** in block RAM (COP_LIST), 8 bytes each (+0 the low
word, +4 the high word):

| high bits 31..30 | command | what |
|---|---|---|
| 00 | MOVE | write the low word into the register at offset high bits 13..0: BACK, TXT_CTRL .. TXT_BLINK, GFX_CTRL .. GFX_KEY or a colour of the palette; for all others nothing happens |
| 01 | WAIT | wait for the horizontal blank after line high bits 11..0 of the output; if that line is over, go on at once |
| 10 | IRQ | the copper interrupt (IRQ_STATUS bit 3) |
| 11 | END | stop until the next frame |

The copper starts at entry COP_START at the start of each vertical blank, after the
shadows are taken, when COP_CTRL bit 0 is set, and stops at an END, behind entry 1023, or when the next vertical blank begins. COP_CTRL bit 0 = 0 stops it at once.
A command takes 2 ticks of the processor's clock, 40 ns. The MOVEs after a WAIT run in that line's horizontal blank, if there are not too many: up to **80** fit into the shortest one (mode 4).
Of colours that the sprites are to have on their next line, up to 40.

The list has no shadow. To change it while it runs, write the new one elsewhere in COP_LIST and then COP_START, which counts at the next vertical blank.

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
| `0x008` | STATUS | read: bit 0 in the vertical blank, bit 1 PENDING (a shadow waits), bit 2 LATE (the DDR3 was too slow for a line; cleared by the read) |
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
| `0x0C4` | SPR_STATUS | read: bit 0 OVERFLOW (a line had more than 32, or more than there was time for); cleared by the read |
| `0x0D0 .. 0x0DC` | SS_COLL | 128 bits, sprite n in bit n % 32 of word n / 32; cleared by reading |
| `0x0E0 .. 0x0EC` | SB_COLL | the same |
| `0x100` | COP_CTRL | bit 0 on |
| `0x104` | COP_START | bits 9..0: the first entry |
| `0x108` | COP_PC | read: the entry being run |
| `0x400 .. 0x7FF` | PALETTE | 256 entries, ARGB8888 |
| `0x800 .. 0xFFF` | SPR_TABLE | 128 sprites of 16 bytes |
| `0x2000 .. 0x3FFF` | COP_LIST | 1024 commands of 8 bytes |
| `0x10000 .. 0x17FFF` | FONTS | 8 fonts of 4 KB. Behind them, up to `0x1FFFF`, nothing: it reads as 0 |

All registers are written and read in 32 bits; other sizes store nothing and read 0.

After reset: MODE 3 (1280 x 720), SCALE x2 (640 x 360), HDMI on; the text off, as the DDR3 holds
anything until it is written, but ready for 8 x 8 cells at `3C00_0000`: 80 x 45, STRIDE 320, viewport the whole picture. So a program
clears the screen and writes 1 into TXT_CTRL. The graphics are off, but ready for 640 x 360 in 32 bits at `3C10_0000`: ALPHA 255, STRIDE 2560; sprites and copper off; the
palette's colours and fonts 0 .. 4 as in flo32 (flo32's palette entries are ABGR: red
and blue change places). Fonts 5 .. 7 are empty, for programs.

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

## How it is built

*Steps 1 to 3 are built and simulated (2026-12-26), not yet on the board; the rest is a proposal.*

### The pins

From the Console's schematic, and the same in Sipeed's example (github.com/sipeed/TangMega-138K-example, `hdmi_colorbar`), which
leaves PSV alone. All in bank 3, `LVCMOS33D`, 3.3 V, with capacitors of 100 nF in the wires to the socket:

| signal | FPGA, + and - | |
|---|---|---|
| D0 (blue, syncs) | J14, H14 | |
| D1 (green) | J15, H15 | |
| D2 (red) | K17, J17 | |
| clock | G15, G16 | |
| PSV | K14 | switches on the 499 ohms from the eight wires to ground; as I read the schematic: 1 for a picture, and off if nobody drives it |
| HPD | K13 | a monitor is plugged in |
| DDC clock, data | M13, L13 | the monitor's EDID, over I2C; not used at first |

### The clocks

**One PLL for all modes** (`clocks.v`). Its dividers are set from outside (the GW5A's `DYN_MDIV_SEL`, `DYN_ODIV0_SEL`):

| MODE | multiplier | the PLL's own oscillator | divider | 5 x pixel clock | pixel clock | against the table above |
|---|---|---|---|---|---|---|
| 0 | 30.25 | 1512.5 MHz | 12 | 126.04 MHz | 25.208 MHz | + 0.03 % |
| 1 | 24 | 1200 MHz | 6 | 200 MHz | 40 MHz | exact |
| 2 | 26 | 1300 MHz | 4 | 325 MHz | 65 MHz | exact |
| 3, 4 | 22.25 | 1112.5 MHz | 3 | 370.83 MHz | 74.167 MHz | - 0.11 % |

- **Why not exact:** 126 and 371.25 MHz would need a last divider with a fraction (9.375 and 2.5). The serializer sends a bit on each edge
  of this clock, and whether such a divider gives even halves is not known. Monitors take 0.5 %; 59.94 Hz instead of 60 is 0.1 % too.
- `CLKDIV` makes the pixel clock (a fifth), `OSER10` the serial bits, as in flo32.
- **A new MODE** stops the picture, sets the dividers, waits until the PLL has locked, and begins with a new frame. A monitor
  needs a second or two for a new mode anyway.
- Gowin's tools take the PLL with these settings. That it locks in every mode, only the board can say.

### Three clocks

| clock | what runs on it |
|---|---|
| the processor's, 50 MHz | its accesses, the registers, the interrupts, the copper |
| the DDR3 controller's, 100 MHz | the fetch: only addresses and the write side of the line buffers |
| the pixel clock, up to 74.25 MHz | the raster, the layers, the registers' copies that count |

- **The registers are on the processor's clock** (first all were to be on the pixel clock). The pixel clock stands still for 20 ms
  after a new MODE, and an access would have to wait that long. Now each takes 4 ticks, always. The shadows are a small RAM; at the start
  of the vertical blank they go over to the pixel clock one after the other, in about 4 us, and then comes the frame interrupt.
- What crosses goes as in `../ddr3/ddr3.v`: the data stand still, one bit turns over. The line buffers have a clock on each side.

### The fetch

The processor's port of the DDR3 (`../ddr3/ddr3.v`) does one order at a time, about 70 MB/s; 1280 x 720 in 32 bits needs 230. So the
video unit has **a second port, on the controller's clock** (`../ddr3/ddr3.md`): the orders go out one after the other
without waiting for the answers, and the lines go straight into the line buffer.

| MODE, x1, 32 bits | lines of 32 bytes for a line of the picture | ticks of 100 MHz it lasts | ticks for each |
|---|---|---|---|
| 3, text and graphics | 180 | 2,222 | 12.3 |
| 3, and the most sprites | 436 | 2,222 | 5.1 |
| 4, text and graphics | 270 | 2,963 | 11.0 |
| 4, and the most sprites | 526 | 2,963 | 5.6 |

One line of 32 bytes is on the DDR3's pins for one tick. How close Gowin's controller comes to that, only the board can say.

- **Who comes first:** the video unit; but after 16 of its lines the processor gets one order in, if it waits.
- **If the lines come too late** the picture shows what the buffer had before, and STATUS bit 2 (LATE) stays 1 until it is read.

### Block RAM

The chip has 340. The computer had 134 of them before the video unit, and 268 with it (2026-12-27, as place and route counts): 134 for the video unit. With 8 fonts
instead of 16 (2026-12-31) it has **118**. Synthesis counts fewer: a RAM of 512 cells or less that is 32 bits wide takes one block RAM there, but two after place and route.

| | about |
|---|---|
| fonts, 32 KB | 16 |
| two lines of graphics, two rows of text | 32 |
| sprites: patterns and two finished lines, 128 entries twice, their copies of the palette | 58 |
| copper, 1024 commands | 4 |
| the text's and the graphics' palettes, and small ones | 8 |

### The order

Each step has its test bench and gives a picture on the board:

1. **HDMI alone:** the PLL, the raster, TMDS and a test pattern in all five modes, as a bitstream of its own. *Built (2026-12-26), below.*
2. **The text layer:** the DDR3's second port, the registers, fonts, palette, interrupts; in the computer. The test program shows text. *Built (2026-12-26), at the end.*
3. **The graphics layer:** six formats, alpha, scrolling, viewports. *Built (2026-12-26), at the end.*
4. **The sprites.** *Built (2026-12-26), at the end.*
5. **The copper.** *Built (2026-12-26), at the end.*
6. **The sound** in the HDMI signal, together with the sound unit. *Built (2026-12-27), at the end.*

The RGB LCD connector follows when a panel is chosen.

## Step 1: HDMI alone

| file | |
|---|---|
| `clocks.v` | the PLL for all modes, the pixel clock |
| `raster.v` | the timing of the five modes |
| `tmds.v` | the encoder of one pair of wires, in two ticks |
| `hdmi.v` | three encoders, the serializers and the pins; DVI, or HDMI with the sound (step 6) |
| `pattern.v` | the test picture |
| `hdmitest.v`, `.cst`, `.sdc`, `build.tcl` | the test for the board |
| `frame_tb.v`, `tmds_tb.v`, `pins_tb.v`, `picture.py` | the simulation |

`make board`, `make load`. The picture begins in mode 0 (640 x 480, which every monitor takes). **S2 goes to the next mode, S1 back to mode 0.**
What there is to see:

- a white frame, one pixel wide, at the very edge: if a side is missing, the monitor cuts the picture or the timing is wrong;
- bands of 64 lines: eight colours; red, green, blue and grey from dark to bright; single pixels; single upright lines; and as many
  white squares as the mode's number + 1. Below line 512 again from the top;
- a white line that walks to the right, 4 pixels a frame, without a jump.

And once a second on the serial port, 115,200 baud:

    mode 3  1280 x  720  74167 kHz  60 Hz  monitor

The kHz and Hz are measured, against the board's 50 MHz. `nothing` instead of `monitor`: HPD is 0.

| what it shows | what it says |
|---|---|
| no line at all | the serial port, or the reset (S1 and S2 the other way round?) |
| `00000 kHz` or wrong ones | the PLL does not lock in this mode |
| the right kHz, `nothing`, no picture | the plug or the cable |
| the right kHz, `monitor`, no picture | PSV (try 0 in `hdmitest.v`), the pins, or a monitor that does not take this mode |
| a picture with sparks, only in modes 3 and 4 | the bits are too fast for the pins or the cable |

**Size and speed:** 771 LUTs, 758 registers, one PLL; the pixel clock's logic reaches 149 MHz, and 74.2 are needed.

### Tested

`make -j9 test`, together with step 2's:

- `frame_tb.v`: two frames of each mode; the syncs measured against the table above, every pixel compared.
- `tmds_tb.v`: 300,000 codes against the encoder of the DVI standard, written down a second time.
- `pins_tb.v`: the whole test with Gowin's own models of the PLL, the divider and the serializer. The bits are read from the pins as a
  monitor does it: pixel clock, lines, colours; also the button and the serial port.

18 mistakes put in on purpose are all found. **What it cannot say:** whether the PLL locks, and how good the signal is on the cable.
`make picture MODE=3` writes a frame as `build/mode3.png`.

**The start of the serializers** (changed 2026-12-29). All four, and the divider that makes the pixel clock, must leave their reset in the same tick of the fast clock,
2.7 ns long. Before, the reset ended on the pixel clock, and Gowin's report ("Recovery") said it came up to 3.6 ns too late, so one pair of wires might have started a tick
behind the others. In Gowin's model of the serializer each word was also loaded exactly at the pixel clock's edge, with nothing to spare. Now the PLL lets its clock out only
when the reset has ended (`ENCLK0`, `clocks.v`): 16 ticks of 20 ns after it. So all start with the clock's first edge, and a word is loaded in the middle of a pixel, 5.4 ns before
the edge at 74 MHz. While there is no picture (`hdmi_psv` off, a new mode) the wires stand still, as before. `pins_tb.v` checks all this, and finds both parts of it undone.
Gowin's tools have not seen it yet. If a mode still comes up with wrong colours sometimes, or without a picture, look here first.

## Step 2: the text layer

| file | |
|---|---|
| `video.v` | the video unit: registers, shadows, interrupts, and what crosses between the clocks (now for step 3, too) |
| `text.v` | the text layer: which row comes next, its fetch, and the way of a pixel from the cell to the colour, 8 ticks |
| `videofetch.v` | reads the lines from the DDR3 into the line buffers, for the text and the graphics |
| `vram.v` | the block RAMs: fonts, palette, line buffer |
| `fonts.hex`, `fonts.py`, `palette.hex` | flo32's fonts and colours |
| `video_tb.v`, `model.v` | the simulation |

**Built:** ID (1, with the graphics 2), MODE, STATUS, LINE, FRAME, BACK, the three IRQ registers, TXT_CTRL .. TXT_BLINK, PALETTE, FONTS; interrupt 1 for
the line, 4 for the frame. The registers of what is not built read as 0. MODE bit 9 (LCD) only keeps its value.

- **While row n is shown, row n + 1 is fetched** into the other half of the line buffer (2 x 64 lines of 32 bytes). Row 0 is fetched in
  the blank. So a row has 8 lines of time, at the least.
- **What the program must keep to:** TXT_VW from 8 cells on; TXT_SX and TXT_SY not much larger than the virtual area, as "goes round" is
  a subtraction a tick; a screen no wider than the picture's 1920 pixels.
- **A new MODE** begins with a vertical blank. So the registers written with it count from the first picture on.
- **BLINK and FLASH** turn over one line after the start of the blank, already with a new RATE.
- A store into the fonts or the palette counts at once, also in the middle of a picture.

A screen of text, in FORTH's words: write the cells from `3C00_0000` on, then 1 into `7010_0040`, and wait until bit 1 of IRQ_STATUS is 1.

### Tested

- `video_tb.v`: the unit with `../ddr3/ddr3.v` and its model behind it. The registers get values at random, new ones at the end of each frame; a
  second description of the text layer, in divisions and remainders as above, says what each pixel must be. All five modes and x1 to x4 with
  whole frames or the first 400 lines; and 72 frames of a small raster, which also tests BLINK and FLASH, the line interrupt of
  every line, and a DDR3 that is too slow (LATE).
- Found by it: the last two pixels at the right edge took the next line's dots.
- 17 of 18 mistakes put in on purpose are found, some only by one of several random runs, and one by `../ddr3/port_tb.v`. The 18th: of the two places
  that set LATE one was taken out, and the other still set it.
- In the computer (`../computer`, `make test`) the test program writes a screen, and the bench compares its first rows. `make screen` there gives the
  whole picture as `build/screen.png`.

**Size and speed:** in the computer about 2,100 LUTs, 1,500 registers and 52 block RAMs (36 since there are 8 fonts); the pixel clock's logic reaches 94 MHz, and 74.2 are needed.

**What it cannot say:** how fast the real DDR3 answers. If it is too slow, LATE says so.

## Step 3: the graphics layer

| file | |
|---|---|
| `gfx.v` | the graphics layer: the fetch of a line, and the way from its bits to a colour with alpha, 7 ticks (one more in `video.v`) |
| `mix.v` | text, graphics and BACK over one another (Composition), 5 ticks |
| `videofetch.v` | one fetch for both; the graphics come first |

**Built:** GFX_CTRL .. GFX_KEY, all six formats, ALPHA, the flags GFX and FRONT. The palette has a copy for the graphics; a store goes into both.

- **While line n is shown, line n + 1 is fetched** into the other half of the line buffer (2 x 256 lines of 32 bytes; 1920 pixels of 32 bits take
  240). Line 0 is fetched in the blank, after the text's row 0.
- **Every line is worked out anew** from the registers, so the copper can change them later in the middle of a picture.
- **Plain text costs nothing:** while the cells come in, their GFX flags are looked at. A line of the graphics that lies wholly behind text
  without a GFX flag in the row is not fetched. One cell with the flag, and the whole line is.
  (If the first row shows only its last line, the next row's flags come too late: that one line is fetched.)
- **What the program must keep to:** GFX_VW from 64 pixels on, GFX_VH from 32 lines on: "goes round" is a subtraction a tick, and each time
  the area goes round within a line is an order of its own. GFX_SX and GFX_SY not much larger than the virtual area. FMT 6 and 7 count as 5.
- In FMT 4 the pixel is made 8 bits wide by repeating its upper bits, so white is white.

### Tested

- `video_tb.v` now has both layers at random, and a second description of the graphics and of the mixing: 160 frames of the small raster in all
  formats, and the frames in the five modes, with full HD in 32 bits x1. With plain text over all it checks that no line is fetched.
- Found by it: whether the graphics can be seen was decided a tick too early, when the text's first row shows only one line; that line was then missing.
- 24 mistakes put in on purpose are all found; three of them only after the bench got more pictures where the text covers all the graphics.
- In the computer the test program shows x XOR y in 256 colours behind its text, and the bench compares the first rows.

**Size and speed:** about 1,300 LUTs, 900 registers and 20 block RAMs more than with the text alone. The pixel clock's logic reaches 99 MHz, and 74.2
are needed; the fetch on the DDR3 controller's clock 119, and 100 are needed. The address counter there is in two parts for that, and since Ethernet the place counter is there twice. To reach 50 MHz
again, four ways outside of the video unit had to be made shorter, too (`../computer/computer.md`, "The speed").
Gowin's synthesis stops at registers with names like `n4` ("error bus name set"): it gives such names to its own wires.

## Step 4: the sprites

| file | |
|---|---|
| `sprites.v` | the table that is shown, which sprites are on a line, drawing them, the two finished lines, the collisions |
| `videofetch.v` | a third client: a list of up to 32 orders in one go. The graphics come first, then the sprites, then the text |
| `mix.v` | says, too, where there is something that a sprite can collide with |
| `verilate.sh` | the tests with Verilator |

**Built:** everything above: 128 sprites, 32 on a line, both formats, sizes, scales, flips, PAL_OFS, ALPHA, PSTRIDE, HOLD, OVERFLOW, both collisions and
their interrupt. ID is now 3.

- **While line n is shown, line n + 1 is drawn** into the other half of a line buffer; line 0 in the blank. A pixel there is not a sprite's, but what all of them
  give together: the colour, its cover (0 .. 256) and the front sprite. So the mixing with the picture takes 2 ticks, however many sprites there are.
- **First the list:** 128 ticks for the 128 sprites, the first 32 on the line are taken, and the 33rd sets OVERFLOW. Then their pattern rows are ordered, and each sprite is drawn as soon as its row is there.
- **Drawing goes from the front to the back, 4 pixels a tick.** A sprite of W pixels (SIZE x SCALEX) takes W / 4 + 1 ticks, and up to 6 more if it begins where the last one ended.
- **The time:** a line of the picture has 800, 1056, 1344, 1650 or 2200 ticks in the MODEs 0 to 4, times SCALE. About 200 of them pass before the first pixel. So in MODE 3 and
  4 there is always time for 32 sprites of 64 pixels, also with 32-bit graphics at x1. 32 of them at SCALEX x4 are 8,192 pixels and take 2,100 ticks: enough with SCALE x2, too many with x1.
- **If the DDR3 is so slow** that a line's patterns are not there when the next line begins, that next line has no sprites, and OVERFLOW is set.
- PATTERN's bits below 5 (below 4 for 16 x 16 with 8 bits) are not looked at.

### Tested

- `video_tb.v` has a second description of the sprites and their collisions, beside those of the text and the graphics. Every pixel of every frame, SS_COLL, SB_COLL, OVERFLOW
  and the interrupt are compared: 100 runs of the small raster with 4 frames each, 20 of them with a slower DDR3, and 15 of the five real modes, up to full HD at x1. Two of these have 32 sprites of 64 x 64 in 32 bits on
  every line, over text and 32-bit graphics.
- **The tests now run with Verilator,** about 200 times as fast; Icarus Verilog took minutes for a frame with sprites. Verilator is in the OSS CAD Suite; its C++ is compiled and run in WSL.
  Two small runs are still done with Icarus Verilog, as only that knows undefined values.
- Found by it: a sprite over the picture's left edge was not drawn (a comparison without the sign); right behind an order of the graphics the fetch began the sprites' list in the wrong place.
- 62 mistakes put in on purpose: 56 are found, some only after the bench got sprites just at the edges, more lines with over 32 sprites, a DDR3 that is a little or much too slow, and
  register reads while the collisions come over. 5 change nothing that can be seen (a second check of the same thing, for example). One is not found: a collision
  counted while the drawing waits for a pattern; nearly always the same sprites meet somewhere else in the frame anyway.
- In the computer the test program shows 8 sprites that cover one another, and the bench compares them.

**Size and speed:** about 3,600 LUTs, 2,600 registers, 13 DSP slices and 58 block RAMs more than without the sprites (as place and route counts them, the wide ones twice; the
synthesis says 21 for `sprites.v` alone). In the computer the pixel clock's logic reaches 86 MHz, and 74.2 are needed. For that the drawing reads the
buffer 2 ticks earlier than at first (a subtraction and a multiplication stood behind the block RAM in one tick, 60 MHz), and the text has a register in front of the fonts, whose
block RAMs are far away: the text and the graphics are 8 ticks behind the raster now, not 7.

## Step 5: the copper

| file | |
|---|---|
| `copper.v` | the list, the commands, the way to the palette and the registers |

- **It runs on the processor's clock**, not on the pixel clock as planned: the palette's writing side and the interrupts are there. For a WAIT the raster reports each visible line that is over,
  12 ticks after its last pixel, when that has its colour.
- **A colour** goes into the palette when the processor is not at it, which may be a tick later. **A register** goes through a queue of 8 to the pixel clock, and there into the same
  wires as the shadows; these wait at the vertical blank until the queue is empty.
- **What a line was fetched with goes with it to its display:** FMT, GFX_VW, the first pixel; for the text TXT_VW, the first cell and the column within it. Before the copper
  these could change only in the blank. The text's row after the next one is now ordered when the next line begins, not in the blank before it, so that the blank's MOVEs count for it.

**Tests:** `video_tb.v` makes copper lists at random (three of four seeds): all registers it can write, colours, places it must not write, WAITs for lines long past and behind the picture, IRQs,
up to 80 MOVEs in a blank, lists up to the last entry, in turns in the two halves of COP_LIST. Its second description runs the list, too, and works out each pixel. Meanwhile the processor
reads and writes the palette. All 18 whole-frame runs and 102 runs of a small picture are right.
34 mistakes planted in the copper and in what it needed in the layers: 29 are found. The other five change nothing a simulation can show: two let the queue overflow (the pixel clock would have
to stand still for that), one leaves out the wait for the queue at the blank, one a register between the two clocks, and one the wait for a colour that is never late by more than a tick.

**Size:** 4 block RAMs, about 400 registers; the LUTs go under in the differences between two placements.

## Step 6: the sound

| file | |
|---|---|
| `packets.v` | the packets, and where they are in a line |
| `hdmi.v` | the encoders and the pins, as before; the picture now goes through 11 ticks of delay |
| `hdmi_tb.v` | the simulation |

**With HDMI = 0 in the sound's CTRL (`../audio/audio.md`) the signal is DVI, as before;** with 1 it is HDMI, from the next vertical blank on. So a monitor
that only knows DVI has its picture as long as no program turns the sound on. After that it may show nothing, or coloured dots at the left edge.

- **Before each line of pixels** HDMI wants a preamble of 8 ticks and a guard band of 2. That is why the picture is held back.
- **In every line, from the beginning of HSYNC on,** there is room for an island: a preamble, a guard band, one or two packets of 32 ticks, a guard band.
  86 ticks at the most; the shortest way to the next pixels is 144 (mode 0).
- **The first packet** is the sound: up to 4 samples, out of a queue of 8. In the slowest mode for that, mode 0, a line brings 1.5 samples.
- **The second one** is the clock (after every 48 samples: N = 6144, and CTS as counted), or once a frame one of the two InfoFrames.
  Without samples these come alone.
- **The AVI InfoFrame** says: RGB, all 256 values, 4:3 or 16:9, and CTA-861's number for the mode: 1, 4 and 34 for modes 0, 3, 4, none for 1 and 2.
- The samples cross from the processor's clock with a bit that changes when a new one stands.

### Tested

`make sounds` (with Verilator, 15 seconds, in `make test`), all five modes: the bench reads the ten bits of the three pairs as a monitor does it. The picture and the
syncs in every tick, all preambles and guard bands, each packet with its check bytes, the samples one by one, blocks of 192 with the channel's bits,
N and CTS, the InfoFrames; DVI before the sound is switched on and after it is off. 12 mistakes put in on purpose are all found.

**What it cannot say:** what a real monitor thinks of it.
