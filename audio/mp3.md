# flo64: the MP3 decoder

**Built, in the computer, and simulated (2026-12-31); not yet on the board.** The FORTH player is still to come.
A device that decodes MP3 streams by itself: a program writes the file's bytes into it and hears the music. Its filters can also be used alone,
by a program that has worked out the frequency values itself.

    bytes -> input 4 KB -> header, side data -> reservoir 2 KB -> Huffman -> scaling, stereo -+
                                                                                               |
                                         a program's own values (filter mode) ----------------+-> values
    values -> alias reduction -> IMDCT, overlap -> filter bank -> samples -> the sound, or read by the program

- **What it decodes:** MPEG-1 and MPEG-2, Layer III: 16,000 to 48,000 samples a second, mono, stereo, joint stereo (middle / side, intensity),
  constant and variable bit rate, free format (frames up to 1,536 bytes). **Not:** Layers I and II, MPEG-2.5 (8,000 to 12,000). A CRC is skipped, not checked.
- **What the program does:** it brings the bytes, at most 40 KB a second: 5,000 stores of 8 bytes. The device has no way of its own to the DDR3.
- What is no frame (ID3 tags, damaged bytes) is skipped until two headers in a row fit together.

## Interrupts

**One interrupt, number 26** (`../cpu/irqc.md`), with four reasons, each with its own enable bit. It is low in the order; the buffers give its
handler time.

| reason | comes while | the handler | time left |
|---|---|---|---|
| IN | the input has room for 2 KB or more | writes bytes | 50 ms at 320 kbit/s |
| OUT | 512 samples or more wait, or the stream has ended and some are left (only with PLAY = 0) | reads samples | any: the decoder waits |
| DONE | the filters are through with a block (filter mode) | next values | the filters wait |
| ERR | a frame was left out, or the format changed; the first frame counts as a change | reads FORMAT, sets RATE | 3 ms before the first sample |

IN and OUT are levels: they go when the reason goes. DONE and ERR stay until a 1 is written to their bit in STATUS.

## Registers

Base address `7004_0000`, 32 bits each (LDRW, STRW).

| offset | register | |
|---|---|---|
| `0x00` | CTRL | bit 0 ON; 1 FILTER: filter mode; 2 PLAY: the samples go to the sound; 3 END: no more bytes come, play what is there; 4 .. 7 the enables of IN, OUT, DONE, ERR; 8 CLEAR: everything empty (reads as 0). ON = 0 and a change of FILTER empty everything, too |
| `0x04` | STATUS | bits 0 .. 3 IN, OUT, DONE, ERR; 4 BUSY: the filters work; 5 SYNC: frames are found; 6 EMPTY: END is set, and all samples are played or read |
| `0x08` | ROOM | the bytes the input can take, up to 4,096; 0 while off and in filter mode |
| `0x0C` | FORMAT | the last frame's: bits 16..0 samples a second; 17 stereo; 18 MPEG-2; 27..19 kbit/s (0: free format). 0 before the first |
| `0x10` | FRAMES | frames decoded since CLEAR |
| `0x14` | BAD | frames left out since CLEAR |
| `0x18` | GO | filter mode: work out a block (below) |
| `0x1C` | COUNT | the samples that wait, up to 1,024 |
| `0x20` | SAMPLE | read: the next sample, left in bits 15..0, right in 31..16; a mono one on both sides. 0 if there is none, and with PLAY = 1 |

| address | |
|---|---|
| `7004_1000 - 7004_1FFF` | the stream: a store of 1, 2, 4 or 8 bytes anywhere here adds them, the lowest address first. No room for all of them: exception 7, and none is taken |
| `7004_2000 - 7004_28FF` | the values of the left channel, 576 of 32 bits |
| `7004_3000 - 7004_38FF` | the values of the right channel |

## The filters alone

With FILTER = 1 the stream's part stands still. The program writes 576 values of a channel (signed; 1.0 is 2^26), then GO:

| GO's bits | |
|---|---|
| 0 | the channel |
| 2, 1 | the window: 0 long, 1 start, 2 short, 3 stop |
| 3 | mixed: the two lowest bands long |
| 4 | with alias reduction |
| 5 | with IMDCT and overlap |
| 6 | with the filter bank |
| 7 | MONO: the samples are for both sides |

- **Any of the three steps may be left out.** With bit 6 alone it is the filter bank of Layers I and II: 18 times 32 values.
- Without bit 6 the result stands in the values, to be read. With it the samples go the way of the decoder's:
  they count when the right channel's are there, so the left channel goes first; with MONO at once. The GO waits until there is room for 576.
- Each channel keeps its overlap and its filter bank's past until CLEAR.
- **While BUSY** a GO or a store of a value raises exception 7, and a value reads as 0. BUSY is also 1 for 41 us after ON, CLEAR or a change of FILTER.

## The way to the sound

`sound.v` has a third source beside the queue and the banks: with PLAY = 1 it takes the device's samples at the pace of its RATE. All three
have the same RATE, so the program sets it to the stream's (FORMAT); other sounds must be made for that rate then. The tone does not depend on it.

## The work

At 50 MHz a granule of one channel (576 samples) lasts 300,000 ticks at 48,000 stereo.

| step | how | ticks for a granule |
|---|---|---|
| Huffman | two ticks a bit through a tree in block RAM | up to 8,200 |
| scaling | x^(4/3) from a table of 257 entries, a line between them for large x: 16 to 24 ticks a value, 2 for a 0 | up to 14,000 |
| stereo | 15 ticks for a pair of values; nothing if the frame has neither kind | 8,600 for both channels |
| order | nothing: the values are written where they belong | 0 |
| alias reduction | 31 borders, 8 pairs, 4 products each | 1,000 |
| IMDCT, window, overlap | the plain formula: 32 times 18 x 18; the other 18 outputs are the same ones mirrored | 13,700 |
| filter bank | the plain formula: 18 times 32 x 32 (32 of the 64 are mirrored), and the window of 512 | 28,200 |

The three filters take 42,879 ticks a channel. The stream's part took at most 52,650 for a granule of both channels in the simulation, with random streams
that are harder than music (four pieces of the test streams: 2,500 to 7,900). Together at most about 139,000 of the 600,000 ticks a stereo granule lasts: less than a quarter.
So no fast algorithm is needed, whose rounding would be harder to test.

| Gowin's synthesis, not placed | `mp3filter.v` | `mp3stream.v` | all, with `mp3.v` |
|---|---|---|---|
| LUTs | 1,159 | 3,178 | 4,608 |
| registers | 570 | 1,097 | 1,946 |
| block RAMs | 12 | 8 | 22 of the 36 that are free |
| multipliers 27 x 36 | 1 (and one 12 x 12) | 1 | 2 (and one 12 x 12) |
| clock, estimated (50 MHz are needed) | 83 MHz | 81 MHz | 71 MHz |

## The numbers

The model and the hardware work the same way, bit for bit:

- Values have 32 bits, 1.0 is 2^26. What does not fit is held at the largest value. Coefficients have 24 binary places, the filter bank's window 16.
- Behind a granule's last bit only zeros are read. Values read partly behind it do not count.
- A sum is kept whole and rounded once, a half goes up: after the alias reduction, the IMDCT's sum, its window, the filter bank's sum, and the sample.
- Every second sample of every second band is turned over at the end of the IMDCT's step (bit 5 of GO).

## The files

| file | |
|---|---|
| `mp3tables.py` | the tables: the standard's (taken from minimp3, CC0) and the calculated ones; writes `build/mp3tab.h` and `build/mp3_*.hex` |
| `mp3model.c` | the whole decoder in whole numbers; also writes blocks for the simulation |
| `mp3streams.py` | `make streams`: the model against known results |
| `mp3stream.v`, `mp3stream_tb.v` | the stream's part; `make -j8 mp3`: all parts against the model |
| `mp3.v`, `mp3_tb.v` | the device: registers, the samples' buffer, the interrupt |
| `mp3random.py` | random streams that use everything the format has |
| `mp3filter.v`, `mp3filter_tb.v` | the filters |

**Tested:**
- The model decodes the 37 test streams of minimp3. In the 19 regular ones no sample is off by more than 1 of 65,536 steps;
  the reference calculates with floating point and rounds differently. The other 18 are damaged, very short or have tags: there only that it gets through.
- The filters give the model's values and samples, bit for bit: 240 random blocks (any steps, any window, values far too large, sums at exactly a half)
  and 60 of real music. 11 of 12 mistakes put in on purpose are found; the twelfth, a shorter wait between two steps, does no harm.
- The stream's part gives the model's values, bit for bit, and counts the same frames: 49 random streams with some 4,700 blocks (every rate, bit rate,
  block type and kind of stereo, the reservoir, free format, damaged bytes; the bytes come fast or with pauses), and the beginnings of 8 test streams.
  The `make` runs also empty it in the middle of a stream first.
- Both parts together: the same 8 beginnings, from the file's bytes to the samples, as the model.
- 22 mistakes put into the stream's part on purpose are all found by the nine streams of `make mp3` (stream 15 is there for the rarest case:
  MPEG-2, intensity stereo, mixed blocks).
- The whole device, as a program sees it: 4 random files go in when the interrupt asks for them, with stores of all sizes, and come out through SAMPLE or
  to the sound; 48 random blocks go through the filter mode. Also: a full input, CLEAR in the middle of a file, damaged frames, a GO that waits for room.
- 23 mistakes put into `mp3.v` on purpose are all found.
- In the computer the test program (`../computer/test.s`) plays `test.mp3`, 170 bytes, 4 frames of noise at 24,000 stereo from `mp3random.py`: interrupt 26
  when there is room, all 2,304 samples read through SAMPLE with the model's sum, FORMAT and FRAMES. Then once more with PLAY for 1 ms, where the
  test bench compares what goes to HDMI with what the decoder gave.

The streams are not in the repository: 18 MB from https://github.com/lieff/minimp3 (commit 928adbc), the folder `vectors` into `build/minimp3`.

**Differs from minimp3** in files with tags: a file of a single frame with a tag behind it gives nothing, because no second header fits;
and an encoder's information frame (Xing, LAME) is played as silence, and the encoder's delay is not cut off.

## The steps

1. Done: the model. 2. Done: `mp3filter.v`. 3. Done: `mp3stream.v`, from the bytes to the values. 4. Done: `mp3.v`, registers, buffers, the interrupt.
   Each with its simulation.
5. Done: in the computer, and to the sound. 6. FORTH: a player for files on the card.
