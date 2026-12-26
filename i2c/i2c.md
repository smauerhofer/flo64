# flo64: I2C

One I2C master, twice: `i2c.v`, built and simulated (2026-12-26), not yet on the board. It is flo32's (`../../flo32/rtc/i2c.v`)
with FIFOs, so a whole transfer is written at once and runs by itself.

| | base address | interrupt | devices |
|---|---|---|---|
| I2C bus 0, PMOD 2 | `7000_A000` | 12 | the DS3231 clock (`$68`), its EEPROM (`$57`), PCA9685, ... |
| I2C bus 1, expansion header | `7000_B000` | 13 | |

| | SCL | SDA | GND | 3.3 V |
|---|---|---|---|---|
| bus 0: PMOD 2 (J7, "PMOD1" on the board's schematic) | pin 3, E22 | pin 4, E21 | pin 5 or 11 | pin 6 or 12 |
| bus 1: header J9 | pin 9, B16 | pin 10, B15 | pin 12 | none: from a PMOD |

**On J9 pin 11, beside SCL and SDA, is 5 V.** A module's pull-ups go to its own supply, so a module at 5 V would pull the FPGA's pins to 5 V:
every module gets 3.3 V.

SCL and SDA are open drain, with pull-ups of about 4.7 kOhm to 3.3 V on the modules. The
clock module's 1 Hz output (SQW) goes to one of the interrupt inputs, best XINT1 (PMOD 2, pin 1; `../extint/extint.md`).

## Registers

32 bits each: LDRW and STRW.

| offset | register | |
|---|---|---|
| `0x00` | CMD | write: a command into the command FIFO (below) |
| `0x04` | DATA | read: the next received byte in bits 7..0 and bit 8 VALID = 1; none there: 0 |
| `0x08` | STATUS | below |
| `0x0C` | CTRL | bit 0 RXIE, interrupt: 8 bytes or more in the receive FIFO; bit 1 DONEIE, interrupt: DONE; bit 8 CLEAR (write 1): free the bus (below) |
| `0x10` | DIV | bits 15..0: the clock ticks of a quarter of SCL's period |

CMD, as in flo32:

| bits | name | |
|---|---|---|
| 7..0 | | the byte to write |
| 8 | START | first a START (a repeated one if the bus is ours) |
| 9 | XFER | a byte: 8 bits, the highest first, and the acknowledge |
| 10 | READ | the byte comes from the device, into the receive FIFO |
| 11 | NACK | with READ: this is the last byte |
| 12 | STOP | last a STOP: the bus is free |

STATUS:

| bit | name | |
|---|---|---|
| 0 | RXA | a received byte waits |
| 1 | CMDF | the command FIFO is full |
| 2 | BUSY | a command runs or waits, or the bus is ours (no STOP yet) |
| 3 | NAK | a device did not acknowledge, or SDA was held low at a START (stays 1) |
| 4 | TIMEOUT | a device held SCL low for more than 25 ms (stays 1) |
| 5 | DONE | a transfer has ended with its STOP and no command waits (stays 1) |
| 6, 7 | SCL, SDA | the pins now |
| 12..8 | COUNT | how many bytes the receive FIFO holds, 0 .. 16 |
| 20..16 | WAIT | how many commands wait, 0 .. 16 |

Writing 1 to bit 3, 4 or 5 clears it. After reset all is 0, and DIV gives 100 kHz.

## A transfer

    write:  START XFER address * 2,  XFER register,  XFER data ...,  the last with STOP
    read:   START XFER address * 2,  XFER register,
            START XFER address * 2 + 1,  XFER READ ...,  the last with NACK and STOP

The program writes these commands one after the other and waits for DONE, or sleeps until
the interrupt.

- **The command FIFO holds 16.** A write to CMD without room raises exception 7
  (`../cpu/isa.md`); RTI writes it again.
- **The receive FIFO holds 16 bytes.** When it is full, SCL stays low before the next byte
  until there is room; nothing is lost.
- **After a NAK** the commands up to the next STOP are thrown away, also those that are
  still to be written; then the hardware makes the STOP and sets DONE. So a missing device
  gets no half transfers, and a program looks at NAK once, at the end.
- **Slow devices** may hold SCL low (stretch it; flo32 did not allow that). After 25 ms the
  hardware gives up: TIMEOUT, and it goes on as after a NAK.
- **SDA held low** at a START, by a device that was cut off in the middle of a read (S1 was pressed): no START is possible. That ends as a NAK, with
  SDA = 0 in STATUS after the STOP. CLEAR helps.
- **CLEAR** empties both FIFOs and frees a bus that a device holds in the middle of a byte:
  nine clocks, then a STOP and DONE. It may be written at any time.

## The speed

    DIV = CLK_HZ / (4 * speed), rounded up

| | DIV at 50 MHz | DIV at 100 MHz |
|---|---|---|
| 100 kHz | 125 | 250 |
| 400 kHz | 32: 391 kHz | 63: 397 kHz |

A byte with its acknowledge takes 90 us at 100 kHz, 23 us at 400 kHz. DIV is changed only
while BUSY = 0; else the write raises exception 7.

These are the times of the quarters alone. SCL must be seen high before its quarter counts, which adds 3 ticks and the time the wire takes to
rise: with 0.3 us, 400 kHz becomes about 340.

## What is built

- **Accesses** of another width than 32 bits, or behind DIV, read as 0 and store nothing. A command without START, XFER and STOP does nothing.
- **An XFER on a free bus** without a START is sent as it is; the bus counts as ours until a STOP.
- **SCL held during a STOP** for 25 ms more: the hardware lets both lines go, and the bus counts as free. So everything ends, with DONE.
- **One master only:** nobody else may start a transfer on these buses.

## Tested

`make -j4 test` in `i2c` (15 seconds): four runs with 300 random transfers each against two devices (`i2c_model.v`) that sometimes hold SCL. A
monitor on the wires must see exactly what the commands ask for, no more and no less, with the times of the quarters; missing devices and bytes that are not
acknowledged, full FIFOs, two transfers at once, SCL and SDA held for ever, a reset in the middle of a read, CLEAR. 19 mistakes put in on purpose: six were
not found at first; five are now, after the bench got sharper, and the sixth is none (SDA read at the end of SCL's high time instead of its middle).

In the computer the test program calls each address from `$08` to `$77` once on both buses and shows who answers. It writes nothing into a device.
