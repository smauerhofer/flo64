# net: Ethernet for the flo64

flo32's Ethernet, with **2 receive slots** instead of 8 (`SLOT_BITS` = 1), so the
receive and send memories take 4 block RAMs, the chip's last 4. The addresses below
are flo32's 32-bit ones: in flo64 they are 0xFFFF_FFFF_ + the same (sign-extended).
The 32-bit device sits behind `../computer/io64.v`: a cell load or store moves 8 bytes
of a window in one instruction (two word accesses).

A MAC of our own for a **LAN8720 PHY module** on RMII: 10 or 100 Mbit/s, full duplex.
The PHY does the analogue part and the auto-negotiation; everything from the bits on
up is here (and in FORTH).

| file | what |
|---|---|
| `eth.v` | the I/O device: registers, the receive and send memories, MDIO, the clock crossings |
| `rmii_rx.v` | receiving on the module's 50 MHz: preamble, CRS_DV, bytes, CRC check, address filter, the slot ring |
| `rmii_tx.v` | sending on the module's 50 MHz: preamble, SFD, data, padding to 60 bytes, FCS, gap |
| `crc32.v` | the Ethernet CRC-32, a byte at a time |

## Wiring

| LAN8720 module | signal | | Tang Nano 20K pin |
|---|---|---|---|
| nINT/RETCLK (REFCLK) | `eth_ref_clk` 50 MHz | module → FPGA | **77** (GCLKT_1, a clock pin) |
| CRS (CRS_DV) | `eth_crs_dv` | module → FPGA | 29 |
| RX0 | `eth_rxd[0]` | module → FPGA | 27 |
| RX1 | `eth_rxd[1]` | module → FPGA | 28 |
| TX_EN | `eth_tx_en` | FPGA → module | 30 |
| TX0 | `eth_txd[0]` | FPGA → module | 31 |
| TX1 | `eth_txd[1]` | FPGA → module | 71 |
| MDC | `eth_mdc` | FPGA → module | 72 |
| MDIO | `eth_mdio` | both | 25 |
| VCC | 3.3 V (never 5 V) | | 3V3 |
| GND (both) | | | GND |

Wires of 10 cm or less, a GND wire next to REF_CLK. If CRC errors show up (RXBAD
counts), put 22 to 33 ohm in series with REF_CLK at the module. The module's reset pin
(if it has one) stays open. Not usable on the board: 75 (100 nF to GND), 26 (5.1k to
GND; the second serial port's TX now), 52 and 53 (pulled to 5 V), 73, 74, 76, 86 (the BL616).

## Addresses

| address | what |
|---|---|
| `FFFF_0800` | CTRL: bit 0 RXEN, 2 SPEED100 (1 after reset), 3 PROMISC, 4 ALLMULTI, 8 RXIE, 9 TXIE |
| `FFFF_0804` | STATUS: bit 0 RXAVAIL, 1 TXREADY, 2 TXDONE (write 1 to clear), 3 TXIDLE, 4 CLKOK, 11..8 RXCOUNT |
| `FFFF_0808` | RXNEXT (write): give the frame in the receive window back |
| `FFFF_080C` | TXGO (write): bits 10..0 the length; send the frame in the send window |
| `FFFF_0810` | MACHI: the first two bytes of our address (`02:00:..` = `$0200`) |
| `FFFF_0814` | MACLO: the last four |
| `FFFF_0818` | MDIO, the pins for the program: bit 0 MDC, bit 1 MDIO out, bit 2 MDIO driven, bit 3 MDIO in (read) |
| `FFFF_081C` | RXDROP: frames lost, all slots full (16 bits; write: clear) |
| `FFFF_0820` | RXBAD: frames with a bad CRC, too short or too long (16 bits; write: clear) |
| `FFFF_1000` | the receive window: status word (bit 31 1, 17 multicast, 16 broadcast, 10..0 length without FCS) |
| `FFFF_1004 - 17FF` | the frame: destination, source, type, data, FCS; first byte in bits 7..0 |
| `FFFF_1800 - 1FFF` | the send window: the frame from its destination on, no FCS, no padding (write only) |

Interrupt line 4, vector 20: `(RXIE & RXAVAIL) | (TXIE & TXDONE)`, a level.

Receiving: 2 slots of 2 KB (flo32: 8; flo64 has no block RAM for more). Kept are frames to MACHI:MACLO, to the broadcast address,
multicast with ALLMULTI, everything with PROMISC; only good ones (CRC, 64 .. 2044 bytes).
Sending: two slots of 2 KB; while one goes out the program fills the other.

## Bring-up

1. **The clock:** STATUS bit 4 (CLKOK) = 1. If 0: no 50 MHz on pin 77.
2. **MDIO:** read register 2 of PHY 1 (and 0): `$0007` is the right address.
   The program makes the access bit by bit through the MDIO register (see below).
   `$FFFF` = nothing answers: check MDC/MDIO (and the PHY address).
3. **The link:** cable to a switch, register 1 bit 2 = 1 (read it twice: it latches a
   loss). Register 31 bits 4..2: `001`/`101` 10 Mbit/s, `010`/`110` 100 Mbit/s: set CTRL.SPEED100.
4. **Receiving:** MAC address in MACHI/MACLO, CTRL.RXEN = 1. A ping from the PC to any
   address of the subnet sends an ARP request, a broadcast: RXCOUNT goes up.
5. **Sending:** a frame into the send window (destination FF:FF:FF:FF:FF:FF, our
   source, any type), TXGO with its length: Wireshark on the PC shows it.

### MDIO, bit by bit

The FPGA is nearly full, so the management interface is only pins; the program does
the rest (it is only needed at the start). An access is 64 bits, most significant
first; each bit goes out while MDC is low and the PHY takes it as MDC rises (MDC at
most 2.5 MHz: a few instructions per half period are plenty):

    32 x 1, 0 1, op (1 0 read, 0 1 write), PHY (5 bits), register (5 bits),
    write: 1 0, the 16 bits of the value       (MDIO driven all the time)
    read:  let MDIO go for 2 bits, then 16 bits from the PHY: read bit 3 while MDC is high

So for a bit: write `%110` + MDC low with the bit in bit 1, then the same with MDC
(bit 0) high. For the PHY's bits: write `%000` (MDC low, let go), `%001` (MDC high),
then read bit 3.

The PHY is in its auto-negotiation from power-on: nothing has to be written to it.
Its registers (clause 22): 0 BMCR (bit 15 reset, 9 restart negotiation), 1 BMSR,
2/3 ID `$0007`/`$C0Fx`, 31 the negotiated speed and duplex.

The next layers are FORTH's: ARP, IPv4, ICMP (ping), UDP (blocks from the PC).
