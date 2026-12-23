# flo64: SPI

One SPI master, four times (2026-12-23; not built yet). It is flo32's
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
| 2 | BUSY | bytes are going out, or wait in the send FIFO or in READ |
| 3 | DONE | BUSY went to 0 (stays 1); writing 1 clears it |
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

## The chip selects

Bus 0 and 1 have three address pins and an enable pin for the 74HC138
(`../docs/plan.md`, step 5). When CTRL changes DEV with CS = 1, the hardware takes the
enable away, changes the address, and gives the enable again, half an SCLK period
between each: no other device sees a glitch, and no program needs to care.

## The speed

| | at 50 MHz | at 100 MHz |
|---|---|---|
| DIV after reset | 62: 397 kHz | 124: 400 kHz |
| 25 MHz, the card's highest | 0 | 1 |
| 10 MHz | 2: 8.3 MHz | 4: 10 MHz |

Every pin comes from a flip-flop or goes into one, as in flo32. How fast the wires and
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
