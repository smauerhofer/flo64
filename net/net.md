# flo64: Ethernet

A MAC of our own for a LAN8720 module on RMII, 10 or 100 Mbit/s, full duplex (2026-12-23;
built 2026-12-27, not yet on the board). It is flo32's (`../../flo32/net/eth.v`; wiring and bring-up:
`../../flo32/net/README.md`) with more frame buffers, windows of 64 bits, frames that lie
right for IP, and the PHY's registers read by hardware.

## Wiring

Nine wires on the second 40-pin header, J10 (`../computer/board.md`, "The headers and the PMODs"), side by side:

| J10 | FPGA | module | |
|---|---|---|---|
| pin 12 | | GND | |
| pin 23 | AB22 | CRS (CRS_DV) | from the module |
| pin 24 | AB21 | RX0 | from the module |
| pin 25 | AA21 | RX1 | from the module |
| pin 26 | AA20 | TX_EN | to the module |
| pin 27 | AB20 | TX0 | to the module |
| pin 28 | AA19 | TX1 | to the module |
| pin 29 | AA18 | MDC | to the module |
| pin 30 | AB18 | MDIO | both |
| pin 32 | Y18 | nINT/RETCLK (REF_CLK) | from the module, 50 MHz |

**The header has no 3.3 V:** the module's VCC comes from a PMOD, pin 6 or 12. **Never from the header's pin 11: that is 5 V.**

- **REF_CLK** needs a pin that can carry a clock, and Y18 is the one of J10's four whose clock reaches the whole chip.
- Wires of 10 cm or less, a GND wire beside REF_CLK. If RXBAD counts, 22 to 33 Ohm in series
  with REF_CLK at the module.

## Registers

Base address `7000_E000`, interrupt 6. 32 bits each (LDRW, STRW), MAC 64 (LDR, STR).

| offset | register | |
|---|---|---|
| `0x00` | CTRL | below |
| `0x04` | STATUS | below |
| `0x08` | RXSTAT | read: the frame in the receive window: bits 10..0 its length without the checksum, bit 16 broadcast, bit 17 multicast, bit 31 VALID; no frame: 0 |
| `0x0C` | RXNEXT | write anything: give the frame back; the next one shows. Without a frame: nothing |
| `0x10` | MAC | bits 47..0 our address: 02:00:12:34:56:78 is `$0200_1234_5678` |
| `0x18` | TXGO | write bits 10..0, the length, 0 .. 2,046: send the frame in the send window, and show the next free buffer |
| `0x1C` | MDIO | the PHY's registers (below) |
| `0x20` | RXDROP | read: good frames for us that were lost because all buffers were full; stays at 65,535; a write clears it |
| `0x24` | RXBAD | read: frames for us with a bad checksum, too short or too long; stays at 65,535; a write clears it |

CTRL, after reset SPEED100 only:

| bit | name | |
|---|---|---|
| 0 | RXEN | receive |
| 2 | SPEED100 | 1: 100 Mbit/s, 0: 10 Mbit/s: what the PHY has negotiated |
| 3 | PROMISC | keep every frame |
| 4 | ALLMULTI | keep every multicast frame |
| 8 | RXIE | interrupt while a frame waits |
| 9 | TXIE | interrupt while TXDONE = 1 |

Kept are the frames to MAC, to all (broadcast), and those of PROMISC and ALLMULTI. MAC,
SPEED100, PROMISC and ALLMULTI are changed only while RXEN = 0 and TXIDLE = 1.

STATUS:

| bit | name | |
|---|---|---|
| 0 | RXAVAIL | a frame is in the receive window |
| 1 | TXREADY | the send window shows a free buffer |
| 2 | TXDONE | a frame has gone (stays 1); writing 1 clears it |
| 3 | TXIDLE | all frames have gone |
| 4 | CLKOK | REF_CLK runs: the module is there |
| 12..8 | | how many frames wait, 0 .. 16 |

## The windows

| address | | buffers behind it |
|---|---|---|
| `7002_0000 - 7002_07FF` | the receive window: the oldest frame; read only | 16 of 2 KB |
| `7002_1000 - 7002_17FF` | the send window: the frame to send next; write only | 4 of 2 KB |

**A frame begins at offset 2**, in both windows. So what matters lies at multiples of 4,
and no load of it raises exception 2:

| offset | |
|---|---|
| 0 | 2 free bytes |
| 2 | the destination's address, 6 bytes |
| 8 | the source's address, 6 bytes |
| 14 | the type, 2 bytes |
| 16 | the data: the IP header; its addresses at 28 and 32 |
| 36 | TCP's or UDP's header (after an IP header of 20 bytes) |

Any width may be read or written; LDR and STR copy 8 bytes at a time. The numbers in IP
have their high byte first, unlike the processor's.

- **Receiving:** while RXAVAIL = 1, read RXSTAT and the window, then write RXNEXT. The 16
  buffers hold 2 ms of full frames, or 0.1 ms of the shortest ones without a gap.
- **Sending:** while TXREADY = 1, write the frame, then TXGO. The hardware adds the padding
  to 60 bytes and the checksum.
- **When no send buffer is free,** a store into the send window or to TXGO raises exception 7
  (`../cpu/isa.md`): nothing is lost, RTI tries it again.

The buffers take 20 of the 340 block RAMs. Frames of 60 to 2,042 bytes are received (Ethernet's own limit is 1,514).

## The PHY

Its registers (IEEE 802.3, clause 22) are reached through MDIO; the hardware makes the 64
bits on the wire, at 2.5 MHz at most, in 26 us.

    MDIO    write:  bits 15..0 the value, 20..16 the register, 25..21 the PHY's address,
                    26: 1 write, 0 read
            read:   bits 15..0 the value read, 31 BUSY

A write while BUSY = 1 raises exception 7. The LAN8720 answers at address 0 or 1.

| register | |
|---|---|
| 0 | bit 15 reset, 12 negotiate, 9 negotiate again |
| 1 | bit 2 the link is up (read it twice: it keeps a loss), 5 negotiated |
| 2, 3 | its ID: `$0007`, `$C0Fx` |
| 31 | bits 4..2: 001, 101 10 Mbit/s; 010, 110 100 Mbit/s |

**At the start:** CLKOK = 1; wait for the link (register 1); read register 31 and set
SPEED100; write MAC; set RXEN and RXIE.

## How it is built

| file | |
|---|---|
| `eth.v` | the registers, the buffers, MDIO, and what crosses between the clocks |
| `rmii_rx.v`, `rmii_tx.v` | receiving and sending, on REF_CLK |
| `crc32.v` | the checksum, two bits at a time |
| `eth_tb.v`, `phy_model.v`, `Makefile` | the simulation; the model of the chip is for the whole computer's test |

About 910 LUTs, 750 registers and the 20 block RAMs.

- **RXEN = 0** stops at once: a frame that is coming in is not kept. Those that wait stay. With RXEN = 1 the first frame is one that begins after that.
- **Before RXAVAIL = 1** RXSTAT and the receive window are 0. Behind the frame's end is what was there before, first its checksum.
- **Without the module, or without its clock,** nothing goes out and nothing comes in: a program that sends more than four frames gets exception 7 again and
  again. So look at CLKOK first. The clock may come and go at any time.
- **A reset** forgets all frames, also with REF_CLK standing still. It does not reset the chip: register 0 does.
- **MDIO** while BUSY: bits 15..0 change. After a write they keep what was read last.

### The pins' timing

There are two kinds of modules: with an oscillator of 50 MHz, or with a crystal of 25 MHz from which the chip makes REF_CLK. The numbers are from the
chip's data sheet (SMSC, revision 1.0), after the rising edge of REF_CLK:

| | the oscillator | the chip |
|---|---|---|
| its data changes | 3 to 10 ns | 1.5 to 5 ns |
| it wants ours before the edge | 4 ns | 7 ns |
| and after it | 2 ns | 2.5 ns |

Inside the FPGA the clock comes 2 to 5 ns late. **So the pins are taken at the falling edge** (flo32: the rising one): there the data stands in both cases.
`../computer/place.py` gives Gowin the worst of both columns, and refuses a bitstream that misses them.

### Tested

`make -j8 test` (half a minute):

- `eth_tb.v`: a PHY written from the standard, on a clock a little off ours, at 100 and 10 Mbit/s. It sends frames of all lengths, good ones, broken ones, those
  for others, with CRS_DV as it is at a frame's end, while the unit sends; each byte is compared, in all widths; preamble, padding, checksum and
  gap on the wire; 20 frames that nobody takes; full send buffers; MDIO; the exact limits; a reset while REF_CLK stands.
- 22 mistakes put in on purpose are all found.

### On the board

The test program (`../computer/computer.md`) needs the module, but no cable: it shows the chip's number and lets it send two frames back (register 0, bit 14). So
all nine wires are tested.

| `Ethernet:` | |
|---|---|
| `no module` | no 50 MHz at Y18: the wire, or the module's 3.3 V |
| `FFFFFFFF FAILED` | nothing answers on MDIO: MDC, MDIO |
| `0007C0F1 FAILED` (the last digit may be another) | the number is right, but no frame comes back: the other seven wires |
| `0007C0F1 ok` | all is well. Then the cable: register 1, bit 2 |
