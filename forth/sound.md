# Sound

`sound.fs`, part of the kernel: COLD compiles it. Tried in simulation only. The hardware is described in `../audio/audio.md`.

    440 500 TONE                                a tone of half a second; the program goes on
    262 200 NOTE 330 200 NOTE 392 400 NOTE      a tune
    PLAY song.wav                               a sound from the card; a key stops it

Everything can sound at the same time: a tone, samples from the queue and samples from the ring are added.

## Where to, how loud

| word | what |
|---|---|
| `SOUND-TO` ( n -- ) | `SPEAKER`, `HDMI` or both (`SPEAKER HDMI OR`, as after COLD), 0: none |
| `SOUND-OUT` ( -- a ) | the variable that holds it |
| `SOUND-ON` ( -- ) | the outputs on. `TONE`, `PLAY` and `SND-START` do it themselves |
| `SOUND-OFF` ( -- ) | the tone ends, the speaker's amplifier is off. The HDMI cable goes on, silent |
| `GAIN` ( l r -- ), `GAIN@` ( -- l r ) | the volume of everything, left and right: 32768 is 1.0, 0 silent, 65535 almost 2 |

Until the first sound the picture goes out as DVI. The first sound switches the cable to HDMI, and some monitors are dark for a moment then. A monitor that
does not show HDMI: `SPEAKER SOUND-TO`.

## Tones

| word | what |
|---|---|
| `TONE` ( hz ms -- ) | a square wave; the program goes on, a new tone ends the old one. hz 0: silence; ms -1: until the next one |
| `NOTE` ( hz ms -- ) | the same, and waits for its end; hz 0: a rest |
| `TONE?` ( -- f ) | does it still sound? |
| `LOUDNESS` ( -- a ) | a variable: the height of the wave, 0 .. 32767; 8000 after COLD |
| `BEEP` ( -- ) | 880 Hz, 0.1 s |

Half a wave is a whole number of 1/48,000 s, so high tones are not exact: 440 Hz becomes 436, 880 becomes 889. For music in tune take samples.

## Samples, one by one

| word | what |
|---|---|
| `SAMPLE` ( n -- ) | -32768 .. 32767, for both sides |
| `SAMPLE2` ( l r -- ) | left and right; do `STEREO` first |
| `STEREO` `MONO` ( -- ), `STEREO?` ( -- f ) | which of the two; `MONO` after COLD |
| `SAMPLE-RATE!` ( hz -- ), `SAMPLE-RATE` ( -- hz ) | the samples a second, 1 .. 48,000; 48,000 after COLD. Lower rates are smoothed with straight lines |

They go into a queue of 64 (1.3 ms). When it is full, the word waits and other tasks run. Do `SOUND-ON` before.

## The ring: sound without gaps

A ring is a piece of memory. The program puts samples in, and an interrupt takes them out as they are played, so the program may do something else in between.

    65536 ALLOCATE THROW CONSTANT RING
    RING 65536 SND-START   SONG 48000 SND-WRITE   SND-WAIT   SND-STOP

| word | what |
|---|---|
| `SND-START` ( a u -- ) | a ring of u bytes at a, a power of 2 from 4096 on; silent as long as it is empty. 64 KB are 0.34 s at 48,000 |
| `SND-WRITE` ( a n -- ) | n samples from memory, 32 bits each: left in the lower half, right in the upper one, as in a WAV file |
| `SND-PUT` ( x -- ), `SND-PUT2` ( l r -- ) | one sample |
| `SND-ROOM` ( -- n ) | how many it takes without waiting |
| `SND-EMPTY?` `SND-DONE?` ( -- f ) | all taken; all heard |
| `SND-WAIT` ( -- ) | until all has been heard |
| `SND-UNDER` ( -- n ) | samples of silence in the middle of the sound: the ring was empty too early. What comes behind `SND-WAIT` is a new sound |
| `SND-STOP` ( -- ) | the end, at once. Only then the ring's memory is free again |

Set `SAMPLE-RATE!` before `SND-START`. There is one ring; a new `SND-START` ends the old one. The ring is always stereo.

## PLAY

`PLAY path` ( -- ), from the vocabulary FILE on the card, plays

- **WAV** files with 8 or 16 bits, mono or stereo, up to 48,000 samples a second. Send one with `make file FILE=song.wav`, and on the board
  `0 RECEIVE-FILE song.wav`;
- **PCM**, flo32's own format: only samples of 16 bits. Its rate and 2 for stereo must be known: `44100 2 SET-SIZE song.pcm`; without, 48,000 and mono.

Other sounds, MP3 too, give error -273 (`not a file for this word`). While one plays, another `PLAY` is refused.

**In a task** it plays beside the program, and keys do not stop it; `SND-STOP` does:

    TASK MUSIC   : PLAYS ( -- )  MUSIC ACTIVATE S" PLAY song.wav" EVALUATE ;   PLAYS

It goes on while the program does something that never pauses, but only for 0.34 s.

## Against flo32

- `SAMPLE-RAM` and `SND-VARS` as addresses to write to are gone; `SND-WRITE` is new, and `PLAY` knows WAV.
- The rate can be set (`SAMPLE-RATE!`), also with HDMI.
- `SND-UNDER` does not count the silence before and after a sound.
- After COLD both outputs are chosen, not HDMI alone.

## How it is made

- **The interrupt** (5; `irq_sound` in `forth.s`) comes when a bank has been played. It copies the next samples from the ring into it, 512 at 48,000 and
  fewer at lower rates, so a bank always lasts 10.7 ms. What is written into an empty ring is heard 10 to 21 ms later.
- When it comes so late that both banks are over, it fills the one first that is waited for, so the order stays right.
- `PLAY` takes 68 KB of the FORTH heap for each sound and gives them back, also after an error.
- After COLD the sound is off.

Tested: 26 tests (`soundtest.fs`, `playtest.fs`). The bench keeps each sample that goes out, and `test.py` compares all of them with what should be heard:
a tone, both kinds of single samples, a ring that goes round, a gap, an interrupt that comes too late, and WAV and PCM files with 8 and 16 bits, mono and
stereo, from the start to the end, with 48,000 and 24,000 samples a second. Eight mistakes put in on purpose were all found.
Not tested: a real speaker or monitor; how it sounds at rates such as 44,100 (only the register); a long file from a real card.
