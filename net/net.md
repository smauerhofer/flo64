# flo64: Ethernet

A MAC of our own for a LAN8720 module on RMII, 10 or 100 Mbit/s, full duplex (2026-12-23;
not built yet). It is flo32's (`../../flo32/net/eth.v`; wiring and bring-up:
`../../flo32/net/README.md`) with more frame buffers, windows of 64 bits, frames that lie
right for IP, and the PHY's registers read by hardware.

## Wiring

Nine wires on the second 40-pin header (J10; `../docs/plan.md`, step 5; which ones is not
decided yet, the header's pins are in `../computer/board.md`): REF_CLK, CRS_DV, RXD0, RXD1, TX_EN, TXD0, TXD1, MDC, MDIO, and
GND. **The header has no 3.3 V:** the module gets it from a PMOD.

- **REF_CLK** (50 MHz, from the module's nINT/RETCLK) needs a pin that can carry a clock: U20, V20, Y18 or Y19.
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
| `0x18` | TXGO | write bits 10..0, the length: send the frame in the send window, and show the next free buffer |
| `0x1C` | MDIO | the PHY's registers (below) |
| `0x20` | RXDROP | read: frames lost because all buffers were full; a write clears it |
| `0x24` | RXBAD | read: frames with a bad checksum, too short or too long; a write clears it |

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

The buffers take 20 of the 340 block RAMs.

## The PHY

Its registers (IEEE 802.3, clause 22) are reached through MDIO; the hardware makes the 64
bits on the wire, at 2.5 MHz at most, in about 26 us.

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
