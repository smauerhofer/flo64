# flo64: the sound

16-bit stereo at 48,000 samples a second, on the HDMI cable and the board's speaker
(2026-12-23; not built yet). It is flo32's sound (`../../flo32/audio/audio.v`) with longer
banks, any sample rate, and a clock of its own.

    the queue (DATA) ---+
    the banks ----------+-- sum, held at 16 bits -- volume --+-- HDMI, left and right
    the tone -----------+                                    +-- speaker, (L + R) / 2

## The outputs

- **HDMI:** the samples travel in the picture's blanking, in every video mode
  (`../display/video.md`).
- **The speaker:** Sipeed's page gives the Console one speaker connector, mono, 2 W. **To
  be found in the schematic:** which amplifier drives it, and its pins. Sipeed's example
  for the 138K module uses I2S (PA_EN AB16, DIN AA16, WS AB17, BCK Y17), but it may be
  meant for another carrier board. The I2S sender of flo32 (a MAX98357A) is planned.

**The clock:** a PLL of its own makes 12.288 MHz (256 * 48,000), for example 50 MHz * 29 /
118 = 12.28814 MHz, 11 ppm fast. So the rate does not depend on the processor's clock or the
video mode; the HDMI sender measures it against the pixel clock (N and CTS).

## Registers

Base address `7000_5000`, 32 bits each (LDRW, STRW), interrupt 5.

| offset | register | |
|---|---|---|
| `0x00` | DATA | write: a sample into the queue. STEREO = 0: bits 15..0, for both sides; 1: bits 15..0 left, 31..16 right. Queue full: exception 7 |
| `0x04` | STATUS | below |
| `0x08` | CTRL | below |
| `0x0C` | RATE | bits 16..0: the samples' rate, 65,536 * rate / 48,000; `1_0000` (48,000) after reset, the highest |
| `0x10` | TONE | bits 15..0 half the period of the square wave in 1/48,000 s, 0: silent; bits 30..16 its height |
| `0x14` | LEN | bits 23..0: how long the tone lasts, in 1/48,000 s; `FF_FFFF`: until LEN is written again |
| `0x18` | BSTATUS | below |
| `0x1C` | BLEN | bits 13..0: the samples played from each bank, 1 up to the bank's size; 0: all of it (after reset) |
| `0x20` | READY | write: bit 0 bank 0 is filled, bit 1 bank 1 |
| `0x24` | VOL | bits 15..0 the left volume, 31..16 the right one: `8000` = 1.0 (after reset), 0 silent, `FFFF` almost 2.0 |

CTRL, after reset 0:

| bit | name | |
|---|---|---|
| 0 | ON | the speaker's amplifier is on |
| 1 | IE | interrupt while the queue is at most half full |
| 2 | PLAY | play the banks; 0: silent, the next PLAY begins at bank 0, sample 0 |
| 3 | BIE | interrupt while DONE0 or DONE1 is 1 |
| 4 | HDMI | the sound on the HDMI cable |
| 5 | STEREO | DATA and the banks hold stereo samples; 0: mono |

STATUS: bit 0 EMPTY, 1 FULL, 2 HALF (at most half full), 3 UNDER (the queue ran empty while
it was playing; stays 1, writing 1 clears it), 4 TONE (it sounds), 15..8 how many samples
the queue holds (0 .. 64).

BSTATUS: bits 0, 1 FULL0, FULL1; 2 BANK (the one playing); 3 BUNDER (a bank ended and the
other was not filled); 4 BPLAYS; 5, 6 DONE0, DONE1 (played to its end: fill it); 28..16 the
sample played next. Writing 1 to bits 3, 5, 6 clears them.

## The banks

Two banks of 16 KB in block RAM (16 of the 340; flo32: 2 KB each):

| | address | stereo | mono |
|---|---|---|---|
| bank 0 | `7003_0000 - 7003_3FFF` | 4,096 samples | 8,192 samples |
| bank 1 | `7003_4000 - 7003_7FFF` | the same | the same |

- **Stereo:** a sample is 32 bits, left in bits 15..0, right in 31..16, as in a WAV file.
  **Mono:** 16 bits, for both sides.
- Written with STRW or STR (a cell is two stereo or four mono samples); narrower stores do
  nothing. Reads give 0.
- The sound plays one bank to its end and goes on with the other by itself. The program
  fills the one that is not playing and then writes READY.
- **A full stereo bank lasts 85 ms** at 48,000. That is the time to fill the other one; for a
  short delay (games) BLEN makes the banks shorter: 512 samples are 10.7 ms.

The interrupt's handler: for each DONE bit fill that bank, write READY, clear DONE. For a
long sound it wakes a task instead, which has 85 ms.

## The rate

Outside it is always 48,000 samples a second. The queue and the banks may have any lower
rate: the hardware steps through them by RATE / 65,536 and draws a straight line between
two samples.

| the samples' rate | RATE |
|---|---|
| 48,000 | 65,536 |
| 44,100 (a CD) | 60,211 |
| 22,050 | 30,106 |
| 16,000 | 21,845 |
| 8,000 | 10,923 |

(flo32 set the rate with the divider of the speaker's clock, and HDMI had only 48,000.) The
tone always counts in 1/48,000 s: half a period of 55 is 436 Hz.
