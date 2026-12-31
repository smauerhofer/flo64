# Graphics

`graphics.fs`, part of the kernel: COLD compiles it. Tried in simulation only. The hardware is described in `../display/video.md` and
`../display/blitter.md`.

    8 G-MODE   GRAPHIC                          a screen of 8 bits a pixel; the characters give way
    100 100 200 80 $A1 G-RECT                   a red rectangle
    640 360 100 255 255 0 RGB G-DISC            a yellow disc
    S" flo64" 110 110 $F0 G-TYPE                text among the pixels
    0 G-MODE                                    no graphics

The screen has three layers: the **text** (as ever), the **graphics** where the characters let them through, and the **sprites** in front of both.
x counts from the left, y from the top. 160 columns: 1280 x 720 pixels; 80 columns: 640 x 360; `60-ROWS`:
640 x 480, flo32's screen. After each of these words do `G-MODE` again.

## The screen

| word | what |
|---|---|
| `G-MODE` ( bits -- ) | two empty screens with 8, 16 or 32 bits a pixel; the first is shown and drawn on. 0: no graphics |
| `FLIP` ( -- ) | shows the screen that was drawn, waits for the next picture; what follows is drawn on the other one. So nobody sees a half drawn picture. The first `FLIP` shows what is there already |
| `DISPLAY` ( s -- ) | shows any surface (below), from 64 x 32 pixels; one larger than the screen can be scrolled |
| `G-SCROLL` ( x y -- ) | which of its pixels is at the top left; it goes round |
| `G-VIEW` ( x y w h -- ) | the part of the screen where the graphics are |
| `LAYER-ALPHA` ( n -- ) | the whole layer from 0, unseen, to 255 |
| `BACKDROP` ( rgb -- ) | the colour where there is neither text nor graphics |

**Pixels and colours.** A pixel of 8 bits is a colour's number in the palette; one of 16 bits has 5, 6, 5 bits of red, green, blue; one of 32 bits
alpha, red, green, blue. **0 is transparent in all three**: there one sees the text behind.

| word | what |
|---|---|
| `RGB` ( r g b -- colour ) | 0 .. 255 each, as the canvas has its pixels; with 8 bits the nearest colour of the palette (37,000 ticks: do it once) |
| `>COLOUR` ( argb -- colour ) | the same from one number, `$FFrrggbb` |
| `PAL!` ( rgb n -- ), `PAL@` ( n -- argb ), `PALETTE` ( -- a ) | colour n of the palette. The text uses it too |
| `ALPHA!` ( a n -- ) | how solid colour n is: 0 .. 255 |
| `START-COLOUR` ( n -- argb ), `START-PALETTE` ( -- ) | the colours after a reset: `$VH`, V the brightness (10 the pure colour), H the hue: 0 grey, 1 red, 4 yellow, 7 green, 9 cyan, 12 blue, 14 magenta |

## The characters and the graphics

Each character says what its place shows (its layer): 0 the text alone, 2 the graphics over the text, 3 the ink over the graphics. (1, graphics alone
in flo32, is `GRAPHIC`'s: a space with layer 2.)

| word | what |
|---|---|
| `GRAPHIC` ( -- ) | the whole screen shows graphics; its text goes. The paper is seen where the pixels are transparent |
| `T-WINDOW` ( top rows -- ) | these rows are for text and scroll, all others show graphics |
| `LAYER` ( n -- ) | the layer of what is written from now on |
| `LAYER-ALL` ( n -- ), `LAYER-ROWS` ( n row rows -- ), `LAYER-XY` ( n col row -- ) | of what is there already; the characters stay |

What is written without `LAYER` is plain text, also over graphics; so the prompt is always readable.

## Drawing

| word | what |
|---|---|
| `CLG` ( -- ) | all pixels 0 |
| `P!` ( x y colour -- ), `P@` ( x y -- colour ) | a pixel; `P@` outside: 0 |
| `P-LINE` ( x0 y0 x1 y1 colour -- ) | with both ends |
| `G-RECT` ( x y w h colour -- ) | filled |
| `G-FRAME` ( x y w h thick colour -- ) | an outline, inside w x h |
| `G-CIRCLE`, `G-DISC` ( x y r colour -- ) | around x y; filled |
| `G-SHADE` ( x y w h argb -- ) | a see-through rectangle; 16 and 32 bits. Over transparent pixels it mixes with black |
| `G-TYPE` ( a n x y colour -- ) | text, only its ink. `G-FONT` ( -- a ): 0 .. 7 characters of 8 x 8, 8 .. 15 of 8 x 16: the same fonts, each row twice (8 at the start) |
| `FONTS-COPY` ( -- ) | after a font has been changed: `G-TYPE` has a copy |
| `CLIP` ( x y w h -- ), `NO-CLIP` ( -- ) | what is outside this rectangle stays as it is |

Whatever goes over the edge is cut off. **The blitter draws while the program goes on**; `P!`, `P@` and `FLIP` wait for it by themselves,
`BLIT-WAIT` ( -- ) does it before a program touches pixels with `C!` or `MOVE`.

## Surfaces

A surface is a picture in the video memory. The two screens are surfaces, and so are tiles and the patterns of sprites; all words above draw
on any of them.

| word | what |
|---|---|
| `SURFACE` ( w h bits -- s ) | a new one; its pixels are what the memory held, so `CLG` |
| `CANVAS` ( -- a ) | a variable: the surface that is drawn on; 0: the screen. Each task has its own |
| `PART` ( s x y w h -- s' ) | a part of one as a surface: a tile of a sheet, a window. The pixels are the same |
| `SURFACE-SIZE` ( s -- w h ) | |
| `V-ALLOT` ( n -- a ), `V-UNUSED` ( -- u ), `V-EMPTY` ( -- ) | the video memory: 55 MB. `V-EMPTY` makes all of it free again, but the screens |

    32 32 8 SURFACE CONSTANT TILE   TILE CANVAS !   CLG  16 16 12 $C1 G-DISC   0 CANVAS !
    TILE 0 0 32 32 200 100 G-STAMP

From surface s to the canvas; sx sy: where in s, x y: where on the canvas:

| word | what |
|---|---|
| `G-COPY` ( s sx sy w h x y -- ) | all pixels. s may be the canvas itself, also when the two places overlap: so one scrolls |
| `G-STAMP` ( s sx sy w h x y -- ) | not the pixels 0 |
| `G-STRETCH` ( s sx sy sw sh x y w h -- ) | sw x sh pixels become w x h, not the pixels 0 |
| `G-BLEND` ( s sx sy w h x y alpha -- ) | s with 32 bits, each pixel with its alpha, times alpha; onto 16 or 32 bits |
| `G-ROP` ( s sx sy w h x y rop -- ) | bit by bit: 6 XOR, 8 AND, 14 OR (`blitter.md`, "The operations") |

Both must have the same bits a pixel, but for `G-BLEND`. A place outside of s is not cut off: there one gets what the memory holds.

## Sprites

128 small pictures that move without drawing; sprite 0 is in front of all others. A line shows 32 of them at most. A sprite's pattern is
a surface of 16 x 16, 32 x 32 or 64 x 64 pixels with 8 or 32 bits; several sprites may have the same one.

    16 16 8 SURFACE CONSTANT BALL   BALL CANVAS !   CLG 7 7 7 $B4 G-DISC   0 CANVAS !
    100 100 BALL 5 SPRITE      104 100 5 SPRITE-XY

| word | what |
|---|---|
| `SPRITE` ( x y s n -- ) | sprite n shows s, on, not flipped, not enlarged |
| `SPRITE-XY` ( x y n -- ), `SPRITE-XY@` ( n -- x y ) | where; it may be partly or wholly outside |
| `SPRITE-PATTERN` ( s n -- ) | another pattern, the rest stays: for a film |
| `SPRITE-ON` `SPRITE-OFF` ( n -- ), `SPRITES-OFF` ( -- ) | |
| `SPRITE-SET` `SPRITE-CLEAR` ( x n -- ) | `S-HFLIP S-VFLIP` turned round; `S-X2 S-X4 S-Y2 S-Y4` enlarged; more than one with `OR` |
| `SPRITE-ALPHA` ( a n -- ) | how solid: 0 .. 255 |
| `SPRITE-COLOURS` ( c n -- ) | added to the colours' numbers of a pattern of 8 bits: the same pattern in another colour |
| `SPRITES-HOLD` `SPRITES-SHOW` ( -- ) | the screen keeps the sprites as they are, until all changes are made |
| `SPRITES-OVER?` ( -- f ) | a line had more sprites than can be shown |
| `COLLISIONS` ( -- ) | takes what has met since the last time, for the next two. A picture's collisions come some 0.1 ms after `VSYNC` |
| `HIT?` ( n -- f ) | sprite n and another one |
| `HIT-BACK?` ( n -- f ) | sprite n and a pixel of the graphics or the ink of a character |

## The copper

A list of changes that the video unit makes by itself in every picture, each at its line: more colours, a sky, a second picture below.

    COPPER   99 COP-WAIT $4080FF $20 COP-COLOUR   399 COP-WAIT $205010 $20 COP-COLOUR   COP-END

| word | what |
|---|---|
| `COPPER` ( -- ) | begins a new list; an old one goes on until `COP-END` |
| `COP-WAIT` ( line -- ) | until this line of the output is over; with 80 columns a pixel has two lines |
| `COP-COLOUR` ( rgb n -- ) | colour n of the palette. It stays until it is set again, so set it at the top, too (without a `COP-WAIT`) |
| `COP-MOVE` ( x off -- ) | x into a register: `video.md`, "Registers" and "No tearing" |
| `COP-END` ( -- ) | the list runs from the next picture on; at most 512 entries with the end |
| `COP-OFF` ( -- ) | |

## Pictures from the card

**JPEG**: `SHOW photo.jpg`, `picture.md`.

`SHOW picture.pix` (the vocabulary FILE) shows a picture of flo32's format: 256 colours of 32 bits, red in the lowest byte, then a byte a pixel. Its size must
be known: `640 480 SET-SIZE picture.pix`. It takes the palette, so the text's colours change; `START-PALETTE` gives them back.

## Against flo32

- `PIXEL-RAM`, `SPARE-RAM`, `BLIT`, `BFILL` and `BLIT-KEY` are gone: `SURFACE`, `G-COPY`, `G-RECT` and `G-STAMP`.
- The sprites' patterns are surfaces, not numbers 0 .. 31; so `PATTERN-RAM`, `PATTERN-FILL`, `PATTERN-PIXEL!`, `GRAB` and `SPRITE-LOOK!` are gone.
- Colours of the palette are red, green, blue from the top down; flo32's were the other way round.
- `CLG` fills with 0, not with the paper.

## How it is made

- **Tasks.** The blitter's registers belong to nobody for long: a word waits, with `PAUSE`, until the queue has room, then writes them all and the command without
  a `PAUSE`. So no other task comes between, and exception 14 does not happen.
- **Memory:** `3C0F_0000` the blitter's copy of the fonts, `3C10_0000` and `3C50_0000` the two screens, from `3C90_0000` on `V-ALLOT`.
- Two halves of the copper's list take turns: one runs, the other is written. A third list within one picture waits for the next picture.
- After COLD the graphics, sprites and copper are off; the palette stays as it was.

**Ticks**, in the simulation: `P!` 160, `P@` 220, `G-RECT` 410 until the program goes on, `G-TYPE` 510 a letter, `G-DISC` with radius 100 124,000, `SPRITE-XY` 60;
an empty screen of 1280 x 720 with 8 bits 31,000.

Tested: 63 tests, and 2 of `SHOW`; the bench keeps a picture of 1280 x 720 dots with every kind of drawing, sprites and the copper, and `test.py` compares 47 places and
each dot of a text; behind it `FLIP`, collisions and a second copper list with the picture running. Of eight
mistakes put in on purpose five were found at once, the other three (no wait for room in the queue, a circle a little wrong, a clip that reaches above the
surface) after sharper tests had been added: two tasks that fill the queue, a larger circle, a part of a surface as canvas.
Not tested: a real monitor; 16 bits, 8 bits and 80 columns as a picture (only registers and pixels).
