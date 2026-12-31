# flo64: the picture decoder (JPEG)

**Built, simulated, and in the computer (2026-12-31).** Not yet on the board.
A device that decodes JPEG pictures by itself: a program writes the file's bytes into it, and the finished pixels stand in the DDR3, ready for the screen
or the blitter. Its parts are to serve MPEG-1/2 video later.

    bytes -> input 4 KB -> header -> Huffman -> times the table -> 8 x 8 transform -> smaller -> colour -> pixels -> DDR3

- **What it decodes:** baseline JPEG (SOF0, and SOF1 with 8 bits): grey or three colours, YCbCr or RGB; luma with 1 or 2 times the columns and
  the rows of the chroma (4:4:4, 4:2:2, 4:4:0, 4:2:0); restart intervals; up to 65,535 x 65,535 pixels. That is what cameras and telephones make.
- **Not:** progressive JPEG (many pictures from the web), arithmetic coding, 12 bits, lossless, four colours (CMYK), a picture in several scans,
  a height that is given only behind the picture (DNL). For these ERROR says so, before a pixel is drawn.
- **Motion JPEG** is one picture after the other. Tables stay from picture to picture, so pictures without tables of their own work;
  but after CLEAR a picture must bring its tables.
- **Smaller at once:** SHRINK gives 1/2, 1/4 or 1/8 of the width and height. A photo of 4,000 x 3,000 as 1,000 x 750 takes 1.5 MB instead of 24.
  Any other size: the blitter's STRETCH.
- **What the program does:** it brings the bytes, and says where the picture is to go once its size is known. The turning that a camera notes (EXIF) is not done.

## How a picture goes

1. The program sets ON and writes bytes, whenever there is room.
2. The device reads the header and stops: **HEAD**. The program reads SIZE and KIND, sets BASE, STRIDE, FORM, and writes GO.
   Or it writes SKIP, and the device looks for the next picture.
3. The device draws, the program goes on bringing bytes.
4. The last pixel is in the DDR3: **DONE**. The device goes on to the next picture's header, step 2.

- What is no picture between two of them is skipped, up to the next `FF D8`.
- END says that no more bytes come. Without it a file that is cut off would be waited for.
- **The memory must take the whole picture** in its size after SHRINK. The device does not cut it at the edge of a screen.

## Interrupt

**One interrupt, number 27** (`../cpu/irqc.md`), with four reasons, each with its own enable bit:

| reason | comes while |
|---|---|
| IN | the input has room for 2 KB or more |
| HEAD | a header has been read, and the device waits for GO or SKIP |
| DONE | a picture is finished, the damaged ones too |
| ERR | a picture is of a kind that is not decoded, or damaged: ERROR |

IN and HEAD are levels: they go when the reason goes. DONE and ERR stay until a 1 is written to their bit in STATUS.
Nothing is lost if a handler comes late: the decoder waits. Only a refused header does not wait: several of them, or one behind a damaged picture,
may come as one ERR. So the handler takes ERR away first and reads ERROR then.

## Registers

Base address `7005_0000`, 32 bits each (LDRW, STRW).

| offset | register | |
|---|---|---|
| `0x00` | CTRL | bit 0 ON; 3 END: no more bytes come; 4 .. 7 the enables of IN, HEAD, DONE, ERR; 8 CLEAR: everything empty, the tables too (reads as 0). ON = 0 empties everything, too |
| `0x04` | STATUS | bits 0 .. 3 IN, HEAD, DONE, ERR; 4 BUSY: a picture is being drawn; 6 EMPTY: END is set, and there is no further picture |
| `0x08` | ROOM | the bytes the input can take, up to 4,096; 0 while off |
| `0x0C` | SIZE | bits 15..0 the width, 31..16 the height, before SHRINK |
| `0x10` | KIND | bits 1..0 the luma has 1 or 2 times the columns (bit 0) and rows (bit 1); 2 three colours; 3 they are RGB; 31..16 the restart interval |
| `0x14` | ERROR | bits 1..0, the last picture that was drawn: 0 none, 3 damaged data; 5..4, the last header that was refused: 1 a kind that is not decoded, 2 a bad one, 0 none since CLEAR |
| `0x18` | BAD | the MCUs (8 x 8 to 16 x 16 pixels) left out in the last picture |
| `0x1C` | COUNT | pictures drawn since CLEAR |
| `0x20` | BASE | bits 29..0 the first pixel's address in the DDR3, a multiple of the pixel's size |
| `0x24` | STRIDE | bits 23..0 the bytes from one line to the next, a multiple of the pixel's size |
| `0x28` | FORM | bits 1..0 the pixels, as in the blitter: 1 RGB565, 2 ARGB8888 (alpha 255); 5..4 SHRINK: 0 .. 3 for 1/1, 1/2, 1/4, 1/8 |
| `0x2C` | GO | write: bit 0 GO, bit 1 SKIP. Without HEAD: exception 7. GO takes BASE, STRIDE and FORM along; the next picture's may be written at once |

BUSY is also 1 as long as the last pixels are not with the DDR3's controller, after CLEAR, too: up to 16 lines of 32 bytes may still be written then.
The memory is free when BUSY is 0.

| address | |
|---|---|
| `7005_1000 - 7005_1FFF` | the bytes: a store of 1, 2, 4 or 8 bytes anywhere here adds them, the lowest address first. No room for all of them: exception 7, and none is taken |

**The caches:** the device writes into the DDR3 past them, like the blitter. A picture that the processor wants to read belongs into the write-through region
or is taken out of the cache first (`../cache`).

## Damaged pictures

- An MCU is drawn when all its blocks are good. A code that does not exist, more than 64 values in a block, or an end of the data in the middle: it is
  left out, with all that follow up to the next restart marker, and the memory there stays as it was.
- At each restart marker it goes on. If up to 3 markers are missing, their number tells it, and the picture goes on at the right place.
- Without restart intervals the rest of the picture is left out.
- Damage often gives other good codes. Then wrong colours are drawn up to the next restart marker, and nothing is noticed: JPEG has no check sum.

## The work

At 50 MHz. Parts of the way work at the same time, each on another MCU, so the slowest one counts.

| step | how | ticks for a block of 64 |
|---|---|---|
| Huffman, times the table (built) | 3 ticks for a value that is not 0, some more for the start and the end; long codes wait for their bytes, one a tick | 26 to 60 in four photos |
| transform (built) | the plain formula: 8 products a tick, first the columns, then the rows | 128 |
| smaller, colour (built) | a pixel a tick | 43 at 4:2:0 (256 for an MCU of 6 blocks) |

- So the transform is the slowest, and a block takes some 130 ticks: a photo of 12 million pixels in 4:2:0 has 281,000 of them, **0.7 to 1 s**. A full screen of 1920 x 1080 takes 0.13 s;
  640 x 480 as Motion JPEG some 50 pictures a second. In the simulation, with a DDR3 that is never busy, a photo of 640 x 440 in 4:2:0 takes
  860,000 ticks: 17 ms, 128 ticks a block.
- MPEG-2 with 720 x 576 at 25 pictures a second has 243,000 blocks a second at most: 206 ticks each. The same transform is fast enough.
- The way to the DDR3: at most 200 MB/s (a pixel of 4 bytes a tick), usually far less. It comes after the video unit and the processor.

The size:

| Gowin's synthesis, not placed | `jpegstream.v` | `transform.v` | `pixels.v` | all, with `jpeg.v` |
|---|---|---|---|---|
| logic cells, with the small memories | 2,612 | 1,005 | 662 | 5,765 (4 % of the chip) |
| registers | 518 | 303 | 147 | 2,398 |
| block RAMs | 2 | 0 | 1 | 5 |
| multipliers | 2 of 27 x 18 | 8 of 27 x 18 | 4 of 12 x 12, 2 of 27 x 18 | 15 of 27 x 18, 4 of 12 x 12 |
| clock, estimated (50 MHz are needed) | 70 MHz | 158 MHz | 107 MHz | 66 MHz |

## How it is built

**The stream's part** (`jpegstream.v`):
- **The header** goes through at a byte a tick. The Huffman tables become, for each of the 16 lengths, the place where its codes end.
- **A code** is found at once: the next 16 bits are compared with all 16 ends; the first length that reaches far enough is the code's.
  Then its symbol is read (block RAM), and the bits behind it are the value. That makes 3 ticks. The product with the table's entry follows on its way out.
- **The bytes** go into 48 bits, a byte a tick, and stop at a marker or the file's end. Behind it come zeros; a code that needs them is damage.
- **The place** of the MCU goes along with each block. After damage it counts on, 2 ticks for an MCU, up to the next restart marker.
- The next header is read only when all pixels of the picture are drawn, as its kind is needed until then.
- **When a header is bad,** the search for the next picture begins behind the byte that showed it. The tables read until then stay.

**The transform** (`transform.v`) knows nothing of JPEG: MPEG-1/2 can use it as it is.
- It takes a block's values in any order; those that are not written are 0. So the stream's part writes only what the file holds.
- It has two places for blocks: while one is worked on, the next one comes in.
- The rows' first results are needed when the columns' last ones have just been written, so a block takes 128 ticks, not one more.
- The samples come out one a tick, from left to right and from the top down, -256 .. 255, with a tag that went in with the block.
  They do not wait: the rows begin only when there is room for all 64.

**The pixels** (`pixels.v`): 128 is added; the mean of 1 to 64 samples goes into the MCU's memory; from there come the pixels, line by line.
- The memory holds two MCUs: while one is drawn, the next one comes in. The pixels wait if the DDR3 is slow, and then the transform does, too.
- **A damaged MCU** ends with a block that is marked: its samples are overwritten by the next MCU's, and no pixel of it comes out.
- The MCU's place in the picture goes along, for the part that writes into the DDR3.

**The writer** (`jpegwrite.v`): from the pixel's place come its address and whether it is inside the picture. Pixels of the same line of 32 bytes
go into one order; it is given when a pixel of another line comes, or the MCU ends.

**The way to the DDR3** is the blitter's, `../display/blitport.v`, with orders that only write: 16 of them wait for the controller's clock.
In the computer both share the controller's third port, in turns (`../ddr3/share.v`): each slows the other when both work.

## The numbers

The model and the hardware must work the same way, bit for bit:

- **Values:** the DC's sum has 16 bits, and wraps. A value times its table's entry is held at -2048 .. 2047.
- **Transform:** cos(k pi / 16) / 2 with 17 binary places. Each sum is kept whole and rounded once, a half goes up: after the columns to 4 binary places,
  after the rows to whole numbers, held at -256 .. 255. Then 128 is added, and it is held at 0 .. 255.
  This keeps the limits of IEEE 1180, which MPEG-1/2 demands: the mean square error is 0.009, 0.02 are allowed.
- **Smaller:** the mean of 4, 16 or 64 samples, a half goes up. Chroma that has fewer samples than the luma is not made smaller before the luma has as few.
- **Chroma with fewer samples** is repeated, not made smooth between them. libjpeg makes it smooth; at sharp borders of strong colours one can see the difference.
- **Colour,** with 16 binary places, each rounded once: R = Y + 1.402 Cr, G = Y - 0.34414 Cb - 0.71414 Cr, B = Y + 1.772 Cb.
- **RGB** instead of YCbCr: an Adobe segment says so (transform 0), or without one the parts are called R, G, B.
- **RGB565** is ARGB8888 without the lower bits.
- 0 .. 7 filling bits before a marker are not checked. Behind a marker only zeros are read; an MCU that needs them is damaged.

## The files

| file | |
|---|---|
| `jpegmodel.c` | the whole decoder in whole numbers |
| `jpeg.v` | the device: registers, input, interrupt |
| `jpegwrite.v` | the pixels' way into the DDR3 |
| `jpeg_tb.v` | `make -j9 device`: the whole device against the model |
| `jpegstream.v` | headers, tables, Huffman codes, damaged data |
| `jpegstream_tb.v` | `make -j8 stream`: it against the model |
| `transform.v` | the 8 x 8 transform |
| `pixels.v` | smaller, the MCU's memory, the colours |
| `pixels_tb.v` | `make -j9 pixels`: both against the model |
| `jpegtest.py` | `make -j9 test`: the model against libjpeg (Python with Pillow) |
| `jpegrandom.py` | random pictures that use everything the format has; damaged ones; faults in headers |
| `jpegsafe.py`, `jpegsafe.sh` | `make safe`: damaged files through the model with the compiler's checks, in WSL |

**The model is tested:**
- 1,200 pictures made by libjpeg (all its samplings, grey, RGB, qualities 5 to 100, restart intervals) and 1,200 of random values and tables, in all four samplings: at most 3 of 255 steps
  away from what libjpeg decodes. It rounds differently. For this comparison the model makes the chroma smooth as libjpeg does (`fancy`).
- Eight photos up to 2560 x 1686: at most 3 steps.
- The same 1,200 seeds: RGB565, the three smaller sizes against the mean of the large picture, four pictures in a row with common tables,
  and a damaged interval or marker, where all other intervals must be as before.
- 300 files of 10 damaged pictures: always an end, no address outside its place, no overflow.
- 17 mistakes put into the model on purpose: 13 are found. The others: a colour's factor 0.1 % off, less than the rounding; a rare width in the part that
  only makes the comparison's smooth colours; and the two limits of -2048 .. 2047, as libjpeg does not hold such values the same way.
  So those limits are not compared with anything; they matter only for pictures no camera makes.

**The stream's part** gives the model's headers, values, places, errors and counts, in the same order and bit for bit (simulation, Icarus Verilog):
- 120 files of 60 random pictures each, 100 of them with many damaged ones and cut off: 113,000 blocks, 2,048 errors. `make` runs 19 files:
  12 of these, and 7 of 200 small pictures with faults in their headers. Bytes, GO and the transform's places come with pauses or late,
  every seventh picture is skipped, and each run begins with a reset in the middle of the file.
- The first 60,000 bytes of four photos, without pauses: 21,500 blocks.
- 45 mistakes put in on purpose: 41 are found. Three of the others change nothing (two waits that are never needed, a bit that is 0 there anyway);
  the fourth shows only when a skipped picture's data begins with the byte `D8`.

**The transform and the pixels** give the model's samples and pixels, bit for bit (simulation, Icarus Verilog):
- 5,300 random MCUs with 17,000 blocks in nine runs: all samplings, grey, RGB, the four sizes, damaged MCUs, the largest values and sums, sums at exactly a half;
  values in any order; pauses on both sides; a reset in the middle, after which nothing is left. Without pauses 131 ticks a block, with the waiting at each change of the picture's kind.
- 25 mistakes put in on purpose: 23 are found. The other two give no wrong pixel: a `ready` that comes too late now and then,
  and the blue factor off by 1 of 116,130, which is rounded away for every colour.

**The whole device,** as a program sees it (simulation, Icarus Verilog): the bytes go in when the interrupt asks for them, with stores of all sizes;
the memory must then hold the model's pixels, and everything around them must be as before.
- 33 files with some 800 pictures: both formats, the four sizes, any place in the lines, damaged pictures, refused headers, skipped pictures;
  the DDR3 is fast or slow. `make` runs 12 files. Each is first ended in the middle, with CLEAR or ON = 0, and begins again;
  in some the DDR3 stands still just then, and BUSY must stay 1.
- Also: a full input, bytes and GO at the wrong time, registers written while a picture is drawn.
- Two photos as a whole: 200 x 150, and 640 x 440 at half the size.
- 38 mistakes were put into copies of the parts, one at a time: 30 are found, the other 8 change nothing that can be seen.

## The steps

1. Done: this design and the model. 2. Done: the transform and the pixels in Verilog, with their simulation. 3. Done: the stream's part (header, tables, Huffman).
4. Done: the device: registers, input, the way to the DDR3, interrupt.
   Each with its simulation against the model.
5. Done: into the computer, at the blitter's port of the DDR3; `../computer/test.s` decodes a picture there. 6. Done: FORTH: `SHOW photo.jpg` shows a picture from the card (`../forth/picture.md`).
7. MPEG-1/2 video.
