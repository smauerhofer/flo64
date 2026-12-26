# flo64: SPI

One SPI master (`spi.v`), five times: built and simulated for the microSD card, SPI bus 0 (2026-12-24), the flash (2026-12-25) and SPI bus 1 (2026-12-26),
not yet on the board. It is flo32's idea
(`../../flo32/sdcard/sdcard.v`) with FIFOs, eight chip selects and an interrupt.

| | base address | interrupt | devices |
|---|---|---|---|
| SPI bus 0, PMOD 1 | `7000_8000` | 10 | 8, through a 74HC138 |
| SPI bus 1, expansion header | `7000_9000` | 11 | 8, through a second 74HC138 |
| microSD card | `7000_7000` | 9 | the card |
| SPI flash | `7000_D000` | none | the flash the FPGA loads itself from |

The hardware only moves bytes; the protocol of a device (the card's commands, for
example) is up to the program. Every byte sent brings one in at the same time. The
highest bit goes first.

## Registers

32 bits each (LDRW, STRW), but DATA64 has 64 (LDR, STR).

| offset | register | |
|---|---|---|
| `0x00` | DATA | write: send the byte in bits 7..0. Read: the next received byte in bits 7..0 and bit 8 VALID = 1; none there: 0 |
| `0x04` | DATA32 | write: send four bytes, bits 7..0 first. Read: the next four received bytes, the first in bits 7..0; fewer than four there: 0, and none is taken |
| `0x08` | DATA64 | the same with eight bytes |
| `0x10` | STATUS | below |
| `0x14` | CTRL | below |
| `0x18` | DIV | bits 15..0: SCLK = CLK_HZ / (2 * (DIV + 1)) |
| `0x1C` | READ | write n, 1 .. 65,535: send n bytes of `$FF` and keep what comes in. Read: how many of them are left |
| `0x20` | IE | the interrupts: bit 0 RXIE: RX8; bit 1 DONEIE: DONE. It can be written at any time |

DATA32 and DATA64 keep the order of the bytes in memory: what LDR reads can be stored
with STR as it is.

STATUS:

| bit | name | |
|---|---|---|
| 0 | RXA | a received byte waits |
| 1 | TXF | the send FIFO is full |
| 2 | BUSY | bytes are going out, or wait in the send FIFO or in READ; or the chip select is still settling (below) |
| 3 | DONE | the last byte is out, and what came in with it is in the receive FIFO (stays 1); writing 1 clears it |
| 4 | RX8 | 8 received bytes or more wait |
| 12..8 | | how many bytes the receive FIFO holds, 0 .. 16 |
| 20..16 | | how many bytes the send FIFO holds, 0 .. 16 |

CTRL:

| bit | name | |
|---|---|---|
| 2..0 | DEV | which device, 0 .. 7 (the card and the flash have one: 0) |
| 3 | CS | 1: its chip select is on |
| 4 | CPHA | the SPI mode; 0, 0 is mode 0 |
| 5 | CPOL | |
| 6 | RXOFF | 1: received bytes are not kept (for sending only) |

After reset CTRL and IE are 0, and DIV gives 400 kHz at most (a card must start slowly).

## The FIFOs

16 bytes to send, 16 received.

- **When the receive FIFO is full, SCLK stops** after a byte, until there is room. So
  nothing is lost, however late the handler comes.
- **A store without room raises exception 7** (`../cpu/isa.md`): DATA, DATA32, DATA64 when
  the send FIFO has no room for all their bytes; READ, CTRL and DIV while BUSY = 1 (they
  count for bytes on their way). Nothing is lost: RTI tries again.
- **A program that only sends sets RXOFF.** Else the receive FIFO fills up, SCLK stops, the
  send FIFO fills up too, and exception 7 would come forever.
- **Bytes stored while READ runs go out first,** then the rest of READ.
- DATA, DATA32 and DATA64 move a byte a tick between the FIFO and the processor: they take 3, 6 and 10 ticks, all other registers 2.

## The chip selects

Bus 0 and 1 have three address pins and an enable pin for the 74HC138
(`../docs/plan.md`, step 5). When CTRL changes DEV with CS = 1, the hardware takes the
enable away, changes the address, and gives the enable again, half an SCLK period
between each: no other device sees a glitch, and no program needs to care. The first byte waits until that is done, so a
program may store it right after CTRL. A change of CPOL waits half a period, too. The card has only a chip select; its DEV reads as 0.

## The speed

| | at 50 MHz | at 100 MHz |
|---|---|---|
| DIV after reset | 62: 397 kHz | 124: 400 kHz |
| 25 MHz, the card's highest | 0 | 1 |
| 10 MHz | 2: 8.3 MHz | 4: 10 MHz |

Every pin comes from a flip-flop or goes into one, as in flo32. MISO is taken at the very end of its bit, a whole period of SCLK after
the edge that made the device send it: 40 ns at 25 MHz, for the wires both ways and the device. How fast the wires and
the 74HC138 allow bus 0 and 1 to be, only the board will show.

## Reading a block of the card

    ; r3 = the base address, r5 = where to; the card has just sent its start byte
            LIT16   514                 ; 512 bytes and the CRC
            STRW3   T, r3, 0x1C         ; READ: the hardware asks for them
            MOVI2   r6, 63              ; 64 cells
    next:   LDRW3   T, r3, 0x10         ; STATUS
            LSRI    5                   ; C = RX8
            CJMPL   CC, next
            LDR3    T, r3, 8            ; DATA64
            STR     T, r5
            ADDI2   r5, 8
            NEXT2   r6, next
            ...                         ; wait until BUSY = 0, then take the CRC: DATA twice

At 25 MHz the 512 bytes take 164 us, 8 bytes 2.6 us.

## The flash

It holds the bitstream, and an image for the boot loader:

| byte | what | |
|---|---|---|
| `00_0000` to about `4B_5400` | the bitstream; its length changes by some KB from build to build | `make burn` in `../computer` |
| `60_0000` on | an image (`../computer/boot.md`) | `make burn-image` in `../computer` |

**Its size** is 64 Mbit (8 MB) on Sipeed's modules from before October 2025 and 128 Mbit (16 MB) since then (Sipeed's page of the module). The image's
place fits both: there are 2 MB for it in the small one, 10 MB in the large one. The test program shows which one it is: the last two digits
of its number are 17 or 18.

**Nothing in the hardware protects the bitstream.** A program that erases or writes below `60_0000` leaves a board that does not start by itself;
`make load` and `make burn` over USB still repair it. The boot loader and the test program only read.

| command | bytes | |
|---|---|---|
| `$AB` | 1 | wakes it up; it listens 30 us later |
| `$9F` | 1, then 3 back | its number: maker, kind, size |
| `$05` | 1, then its status | bit 0 = 1: it is busy with erasing or writing and hears nothing else |
| `$03` | 1, three of address, the highest first | READ, for as long as the chip select is on; up to 50 MHz |

DIV = 0, 25 MHz: 3 MB a second. **After a reset** the chip select is off, and that ends a READ anywhere, unlike the card's.

## The pins

| microSD card | pin | | SPI bus 0 on PMOD 1 | pin | PMOD |
|---|---|---|---|---|---|
| CLK | V15 | | /CS_EN | V18 | 1 (IO0) |
| CMD (MOSI) | Y16 | | MOSI | G21 | 2 (IO2) |
| DAT0 (MISO) | AA15 | | MISO | F18 | 3 (IO4) |
| DAT3 (chip select) | W15 | | SCK | C22 | 4 (IO6) |
| DAT1, DAT2 (not used) | AB15, W14 | | A0, A1, A2 | V19, G22, E18 | 7, 8, 9 (IO1, IO3, IO5) |

SPI bus 1 is on the expansion header J9, seven pins side by side next to the header's ground and 5 V (`../computer/board.md`):

| | GND | SCK1 | MOSI1 | MISO1 | /CS_EN1 | A0_1 | A1_1 | A2_1 |
|---|---|---|---|---|---|---|---|---|
| J9 | 12 | 13 | 14 | 15 | 16 | 17 | 18 | 19 |
| FPGA | | A16 | A15 | B20 | A20 | A21 | B21 | B18 |

**J9 has no 3.3 V:** the 74HC138 and the devices take it from a PMOD (its pins 6 and 12), never from the header's 5 V: a 74HC138 at 5 V may not
take the FPGA's 3.3 V for a 1, and a device at 5 V would drive MISO1 too high.

- **The card:** the project C64Nano (its file for the Console 138K); CLK, CMD and DAT0 are the same in Sipeed's example `sd_card`.
- **PMOD 1** is what the projects snestang and C64Nano call PMOD0; IO0 .. IO7 are their names. Sipeed's
  schematic confirms them, the pins, and that IO0, 2, 4, 6 are pins 1 .. 4 (`../computer/board.md`, "The headers and the PMODs"). The card's pins are the same there, too.
- **The flash:** /CS T19, CLK L12, DI P22, DO R22, as in C64Nano; Gowin's table of pins calls them MCS_N, CCLK, MOSI and DIN. The FPGA loads itself through them;
  `use_mspi_as_gpio` and `use_cpu_as_gpio` in `../computer/build.tcl` give them to the computer afterwards. /WP and /HOLD (P21, R21) are not used and pulled up.

## Tested

- `spi_tb.v` (`make -j4 test`): random programs in all four modes, 28,000 bytes in 4 runs, against a device that sees only the wires; also the
  lengths of SCLK's halves, the order of the enable and DEV, exception 7, BUSY, DONE. 20 mistakes put in on purpose: at first four were not found; the
  test now covers them.
- `sd_model.v` is flo32's model of a card, now with real CRCs. In the computer (`../computer/computer.md`) the test program starts it and reads a block, and
  the boot loader (`../computer/boot.md`) reads whole images from it, also with blocks that fail.
- `flash_model.v` is a model of the flash that can also sleep, be busy or be missing. It counts every command that is not a reading one, so a test in which
  anything tried to write fails.
