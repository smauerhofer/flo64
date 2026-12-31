# Pictures: JPEG

`picture.fs`, part of the kernel: COLD compiles it; and `SHOW` in the vocabulary FILE (`source/file.fb`). Tried in simulation only.
The decoder is hardware: `../picture/jpeg.md`.

    0 RECEIVE-FILE photo.jpg        on the PC: make file FILE=photo.jpg PORT=COM4
    GRAPHIC   SHOW photo.jpg

| word | what |
|---|---|
| `SHOW path` ( -- ) | the picture in the middle of the screen, the rest of it empty: as large as it is, or a half, a quarter or an eighth of its width and height, so that it fits |

- **The screen:** if it has 16 or 32 bits a pixel, it stays. Otherwise `SHOW` makes one: `32 G-MODE`. `GRAPHIC` or `T-WINDOW` says where the graphics are seen (`graphics.md`).
- **If an eighth is still too large,** the blitter makes that fit, with `G-STRETCH`: a photo of 4,000 x 3,000 on the screen of 640 x 360 becomes 480 x 360.
- With 16 bits a pixel black is 0, which is transparent: the paper is seen there. With 32 bits it is solid.
- The turning that a camera notes (EXIF) is not done.
- `SHOW` also shows flo32's own format (`graphics.md`, "Pictures from the card").

| error | |
|---|---|
| -281 a kind of JPEG that is not decoded | progressive, as many pictures from the web are, or CMYK. Nothing is drawn. Save it as a baseline JPEG on the PC |
| -282 a damaged picture | a bad header: nothing is drawn. Damaged data: what is good is on the screen |
| -273 not a file for this word | no picture is in the file, or its name ends in neither `.jpg`, `.jpeg` nor `.pix` |

## In a program

For pictures that are somewhere else, or not to go on the screen:

    A-FILE 48000 JPEG-FROM   JPEG-NEXT . 1 JPEG-SIZE 32 SURFACE CONSTANT PHOTO   PHOTO 1 JPEG-DRAW .   JPEG-CLOSE

| word | what |
|---|---|
| `JPEG-FROM` ( a n -- ) | the file is in the memory: n bytes at a |
| `JPEG-OPEN` ( xt n -- ) | it is anywhere: xt ( off -- a ) gives the bytes from off on, 2 KB of them or the last ones. off is a multiple of 2048; the bytes must stay until the task's next `PAUSE`, as those of `BLOCK` do |
| `JPEG-NEXT` ( -- f ) | to the first or next picture in it; false: there is none. Or error -281, -282 |
| `JPEG-SIZE` ( shrink -- w h ) | its size with shrink 0 as it is, 1 a half, 2 a quarter, 3 an eighth |
| `JPEG-DRAW` ( s shrink -- n ) | it, at the top left of surface s, which has 16 or 32 bits a pixel and is as large as the picture or larger. n: so many blocks are damaged, and the surface is as it was there; 0: it is good |
| `JPEG-SHOW` ( -- n ) | it on the canvas as `SHOW` does |
| `JPEG-SKIP` ( -- ) | not this one |
| `JPEG-CLOSE` ( -- ) | the decoder is free for others. Do it after an error, too |

- A place other than the top left: `PART` makes a surface of it. `CLIP` does not count, but for the blitter's part.
- **Several pictures** in one file (Motion JPEG): `JPEG-NEXT` and `JPEG-DRAW` again and again.
- After -281 `JPEG-NEXT` goes on with the next picture; but if one that is drawn later is damaged, it gives the error once more.

## How it is made

- **Tasks.** The decoder belongs to one task from `JPEG-OPEN` to `JPEG-CLOSE`; others wait in `JPEG-OPEN`. `HALT` and `KILL` set it free.
- **The task sleeps** while the decoder works: interrupt 27 wakes it when there is room for 2 KB, when a header has been read, when the picture is finished.
  It is one of `irq_event`'s in `forth.s`, by level, as Ethernet's: the handler switches it off, the next sleep on again.
- The bytes go straight from the block's buffer to the decoder, 8 at a time.
- `JPEG-DRAW` waits for the blitter before it begins, and ends when the last pixel is in the memory.
- For the eighth that is too large `JPEG-SHOW` takes video memory and gives it back.

Tested in simulation (`make jpegtest`, 7 minutes): 27 tests and 4 typed lines. `test.py` makes the files with Pillow: colour and grey, 4:4:4, 4:2:2 and 4:2:0, 1,500 and 1,400 pixels wide,
progressive, with damaged data, cut off in the data and in the header, empty, no picture at all, several in one file. The pixels' sums must be those that the decoder's model gives, in 16 and 32 bits
and all four sizes. At the end `SHOW` puts a picture of 1400 x 700 on the screen, and `test.py` compares 819,200 dots of what goes out with the model's.
Another task shows a picture beside the program, waits for its turn, and is stopped in the middle. Of five mistakes put in on purpose all were found.
Not tested: a photo of a camera, and how long one takes with the card.
