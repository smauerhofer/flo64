# flo64: the serial ports

Nine equal ones, UART0 .. UART8. Each is flo32's (`../../flo32/uart/uart.v`) with a new receive
interrupt and a finer DIV.

Built (2026-12-23): `uart.v` with `uart_rx.v`, `uart_tx.v` and `fifo.v`; UART0 is in the computer
(`../computer/computer.md`), with its interrupt. UART1 to 8 are there since 2026-12-26: `uarts.v`, eight copies of `uart.v`.
Not yet on the board. `make -j2 test` runs `uarts_tb.v` (bytes through all eight, each back from its own port) and
`uart_tb.v`: both ways at 115,200, 921,600, 1,000,000 and 3,000,000 baud, with the far end up to 2 %
off, the FIFOs, the errors, the interrupt. Of 19 mistakes put in on purpose it finds 17; the others
are a rounding that changes nothing at 50 MHz, and a change of DIV in the middle of a byte.

| | base address | interrupt | wires |
|---|---|---|---|
| UART0 | `7001_0000` | 14 | the BL616: the serial port on the board's USB-C, the console |
| UART n, n = 1 .. 8 | `7001_0000 + n * 1000` | 14 + n | TXn, RXn on the expansion header, 3.3 V |

The bytes go 8N1: a start bit, eight bits (the lowest first), no parity, one stop bit.

**UART1 to 8 are on the header J9**, TXn and RXn across from each other; pin 12 is the ground (`../computer/board.md`):

| n | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---|---|---|---|---|---|---|---|
| TXn, J9 pin | 21 | 23 | 25 | 27 | 29 | 31 | 33 | 35 |
| RXn, J9 pin | 22 | 24 | 26 | 28 | 30 | 32 | 34 | 36 |
| TXn, FPGA | C17 | A18 | D15 | D16 | F14 | E17 | F21 | C20 |
| RXn, FPGA | D17 | A19 | D14 | E16 | F13 | F16 | F15 | D20 |

A jumper across a pair sends a port's bytes back to itself; the test program shows it.

An access to UART1 to 8 takes 4 ticks, to UART0 2: a register on the way in and one on the way out keep them off the processor's slow ways.

There are no handshake wires (RTS, CTS). RS-232 needs a level shifter, RS-485 a
transceiver (`../docs/plan.md`, step 5).

## Registers

32 bits each: LDRW and STRW.

| offset | register | |
|---|---|---|
| `0x00` | DATA | write: bits 7..0 into the send FIFO. Read: the next received byte, taken from the FIFO: bits 7..0, and bit 8 VALID = 1; with the FIFO empty 0 (VALID = 0). A read never waits |
| `0x04` | STATUS | below |
| `0x08` | DIV | bits 19..0: the clock ticks of one bit, in 1/16 ticks; at least 16 ticks (256) |
| `0x0C` | CTRL | bit 0 RXIE, bit 1 TXIE: the interrupts; after reset 0 |

STATUS:

| bit | name | 1 when |
|---|---|---|
| 0 | RXA | a received byte waits |
| 1 | TXF | the send FIFO is full |
| 2 | TXE | all is sent: the send FIFO is empty and the last stop bit is out |
| 3 | OVR | a byte came while the receive FIFO was full, and was lost (stays 1) |
| 4 | FERR | a byte came without its stop bit (stays 1) |
| 5 | QUIET | a byte waits and the line was quiet for 4 characters; 0 again when the FIFO is empty |
| 15..8 | | how many bytes the receive FIFO holds, 0 .. 64 |
| 23..16 | | how many bytes the send FIFO holds, 0 .. 16 |

Writing 1 to bit 3 or 4 clears it.

## The FIFOs

- **Receive: 64 bytes.** At 115,200 baud they last 5.5 ms, at 3 Mbaud 0.2 ms.
- **Send: 16 bytes.** A program looks at TXF (or the count) before it writes.
- **A write to DATA while the send FIFO is full raises exception 7** (`../cpu/isa.md`, "A
  device without room"); the byte is not lost, the handler's RTI writes it again. In
  flo32 the write waited for room. But an access that waits holds the whole processor,
  interrupts too: at 115,200 baud up to 87 us, and the video line interrupt has 4 to 6 us.

## The interrupt

    irq = RXIE and (32 bytes or more in the receive FIFO, or QUIET)
          or TXIE and the send FIFO is empty

- **Receive:** the handler reads DATA until VALID = 0. That also ends QUIET. If it stops
  earlier, nothing is lost: QUIET reports the rest after the next pause.
- **QUIET** counts 40 bit times from the last stop bit; a new start bit begins it anew. It
  counts only while a byte waits.
- **Send:** the handler writes up to 16 bytes, or clears TXIE when it has none left.

## The speed

    DIV = 16 * CLK_HZ / baud, rounded

CLK_HZ is the processor's clock in Hz. A program reads it from the board's register
(`7000_0004`), so it need not change when the clock is raised. After reset DIV gives
115,200 baud at whatever clock the FPGA was built for.

| baud | DIV at 50 MHz | error | DIV at 100 MHz | error |
|---|---|---|---|---|
| 9,600 | 83,333 | 0.00 % | 166,667 | 0.00 % |
| 115,200 | 6,944 | 0.01 % | 13,889 | 0.00 % |
| 921,600 | 868 | 0.01 % | 1,736 | 0.01 % |
| 1,000,000 | 800 | 0.00 % | 1,600 | 0.00 % |
| 3,000,000 | 267 | 0.12 % | 533 | 0.06 % |

With whole ticks (flo32) 3 Mbaud would be 2 % off at 50 MHz. The parts of a tick are added
up from bit to bit, so single bits differ by one tick. The receiver takes a new DIV at the
next byte, the sender at the next bit: change it when TXE = 1 and nothing comes.

## Example

    ; send the byte in r1; r3 = the base address
    wait:   LDRW3   T, r3, 4            ; STATUS
            LSRI    2                   ; C = TXF, the last bit shifted out
            CJMPL   CS, wait
            STRW3   r1, r3, 0           ; DATA

    ; the receive handler's loop
    next:   LDRW3   T, r3, 0            ; DATA
            MOVR    r2, T               ; r2 = the byte (bits 7..0) and VALID
            LSRI    9                   ; C = VALID
            CJMPL   CC, done
            ...                         ; use r2
            GOTO    next
