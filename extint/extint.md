# flo64: the interrupt inputs

18 pins, XINT0 .. XINT17, on which devices outside can ask for an interrupt: `extint.v`, built and simulated
(2026-12-26), not yet on the board.

| input | interrupt | where | FPGA |
|---|---|---|---|
| XINT0 | 32 | PMOD 1, pin 10 | B22 |
| XINT1 .. XINT6 | 33 .. 38 | PMOD 2, pins 1, 2, 7, 8, 9, 10 | W19, F19, W20, F20, D22, D21 |
| XINT7 .. XINT14 | 39 .. 46 | header J9, pins 1 .. 8 | E14, E13, C15, C14, B13, C13, A14, A13 |
| XINT15 .. XINT17 | 47 .. 49 | header J9, pins 37 .. 39 | D19, E19, C19 |

The clock module's SQW fits XINT1 or XINT2, in the same row of PMOD 2 as its SCL and SDA. J9's pins 21 .. 36 are the eight serial ports, and 20 and 40 are free.

**The pins:** 3.3 V only, not 5 V. The FPGA's own weak pull-up holds a free input at 1. For
an open-drain output, put about 4.7 kOhm to 3.3 V on the wire.

Two places set an input up: this page prepares the signal, the interrupt controller
(`../cpu/irqc.md`) decides when it asks.

    pin -> two flip-flops -> FILTER -> INVERT -> the interrupt controller: IRQ_EDGE,
                                                 IRQ_FLAGS, IRQ_ENABLE

## Registers

Base address `7000_C000`, 32 bits each (LDRW, STRW); bit k is XINTk, bits 31..18 are 0.

| offset | register | |
|---|---|---|
| `0x00` | PINS | read: the inputs now, after FILTER, before INVERT: 1 high, 0 low |
| `0x04` | FILTER | 1: debounced, for switches: a change counts when it has lasted 10 to 11 ms |
| `0x08` | INVERT | 0: it asks when low, or at a falling edge; 1: when high, or at a rising edge |

After reset FILTER and INVERT are 0. Another width than 32 bits, or another address, reads as 0 and stores nothing.

**A change of INVERT is an edge, too,** for each input that turns by it: set INVERT and FILTER first, then clear the flags, then enable.

## Which setting

| the device | IRQ_EDGE | INVERT | FILTER |
|---|---|---|---|
| holds its output low until it is served (most chips' INT or IRQ) | 0 | 0 | 0 |
| several such devices on one wire | 0 | 0 | 0 |
| gives a short pulse, or a square wave (the DS3231's SQW, once a second) | 1 | 0 | 0 |
| a switch or a button to ground | 1 | 0 | 1 |

- **By level (IRQ_EDGE = 0)** the input asks as long as the device does. The handler serves
  the device, which then lets go; IRQ_FLAGS need not be cleared.
- **By edge (IRQ_EDGE = 1)** the edge is kept in IRQ_FLAGS until the handler clears it. It
  clears it first and then serves the device, so a new edge meanwhile is not lost.
- **Several devices on one wire need the level:** when the second asks while the first
  still holds the wire low, there is no new edge.
- Without FILTER a pulse must last at least 3 clock ticks (60 ns at 50 MHz).

An input that needs no interrupt is a plain input pin: read PINS.

## Tested

`make -j4 test` in `extint` (50 seconds): the pins change at random, some bounce, some pulses last about 10 ms, while a program reads and
writes at random; a model knows for each pin how long it has been as it is. With the interrupt controller behind it no edge is lost and none
invented. Of 9 mistakes put in on purpose 8 are found; the ninth does no harm (another value during the reset, gone a tick after it).

The test program in `computer` shows PINS (`0003FFFF`: nothing connected) and turns INVERT to see all 18 lines in IRQ_FLAGS, by level and by edge.
