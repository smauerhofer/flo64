# flo64: the keyboard and the mouse

A USB keyboard and a USB mouse through a CH9350 module: `keyboard.v`, built and simulated (2026-12-25), not yet on the board. The
hardware is flo32's (`../../flo32/keyboard/keyboard.v`; the module, its switches and what
goes over the wire: `../../flo32/keyboard/README.md`); the registers are 64 bits now.

## Wiring

The module is on the header J10, the one near the PMODs, at four pins side by side (`../computer/board.md`, "The headers"):

| header J10 | FPGA | module |
|---|---|---|
| pin 11, 5 V | | 5V |
| pin 12, GND | | GND |
| pin 9, KBD_RX | W17 | TX, **through a divider**: 2.2 kOhm from TX to the pin, 3.3 kOhm from the pin to GND, as the module's TX swings to 5 V |
| pin 10, KBD_TX | V17 | RX |

The module's switches: only switch 5 (S0) on. It speaks 115,200 baud.

## Registers

Base address `7000_6000`, interrupt 8. KEYS and MOUSE have 64 bits (LDR), the others 32
(LDRW, STRW).

| offset | register | |
|---|---|---|
| `0x00` | KEYS | read: the next keyboard report, taken from the queue; none there: 0 |
| `0x08` | MOUSE | read: the mouse's movements since the last read |
| `0x10` | STATUS | below |
| `0x14` | CTRL | bit 0 KIE: interrupt while KEY = 1; bit 1 MIE: interrupt while MOUSE = 1; bit 2 TXEN: send to the module (needed for the LEDs) |
| `0x18` | LEDS | bit 0 Num Lock, 1 Caps Lock, 2 Scroll Lock. A write sends them; the last one counts, so it never waits |

After reset CTRL and LEDS are 0. The hardware sends the LEDs again about every second, as
the module expects.

### KEYS

| bits | |
|---|---|
| 7..0 | the modifiers: bit 0 left Ctrl, 1 left Shift, 2 left Alt, 3 left GUI; 4 .. 7 the same on the right |
| 15..8 | 1: VALID, a report was there |
| 23..16, ..., 63..56 | the codes of up to six keys that are down, 0: none (USB HID codes; `01` in all six: too many keys) |

**A report is a state:** all keys that are down now. A key went down when its code is new
against the report before, and up when it is gone. VALID is needed because "no key down"
is a report too. The auto-repeat and the keyboard's layout are up to the program.

**The queue holds 8 reports.** When it is full, a new report takes the place of the last
one waiting, and LOST is set. So a quick key press may be missed, but the last state is
always right: no key stays down for ever. (flo32 dropped the new report.)

### MOUSE

| bits | |
|---|---|
| 15..0 | the sum of dx, signed: right is positive |
| 31..16 | the sum of dy, signed: down is positive |
| 47..32 | the sum of the wheel, signed |
| 55..48 | the buttons now: bit 48 left, 49 right, 50 middle |
| 63..56 | the buttons that were pressed since the last read, in the same order |

A read takes the three sums and bits 63..56: they begin again at 0. As it is one access,
the movement and the buttons belong together, and a short click is not missed even if the
program looks late.

### STATUS

| bit | name | |
|---|---|---|
| 0 | KEY | a keyboard report waits |
| 1 | MOUSE | a mouse report came since MOUSE was read |
| 2 | TXBUSY | a frame to the module is going out |
| 3 | LOST | the queue was full when a report came (stays 1) |
| 4 | GONE | a device was plugged in or out (stays 1) |
| 5 | FERR | a byte came without its stop bit (stays 1) |
| 6 | SYNC | bytes that are no frame, or a frame cut short (stays 1) |
| 15..8 | ECHO | the module's last status byte: `$FF` at its start, then `$3N`, N the lock keys held down |
| 19..16 | COUNT | how many keyboard reports wait, 0 .. 8 |

Writing 1 to bits 3 to 6 clears them.

## The interrupt's handler

    ; r3 = $7000_6000
    next:   LDR3    T, r3, 0            ; KEYS
            MOVR    r2, T
            LSRI    9                   ; C = VALID (bit 8)
            CJMPL   CC, done
            ...                         ; put r2 into the program's own queue
            GOTO    next
    done:   ...

FORTH's handler puts the reports into a queue of its own, in memory; a task makes
characters from them. So the handler is short.

## What is built

- **Accesses:** KEYS and MOUSE only as 64 bits, the others only as 32. Any other width or address reads as 0, takes nothing and stores nothing.
- **Frames** are cut by their length, not by looking for `57 AB`: a mouse may move by just these numbers. A frame that stops for 5 ms, one with
  a bad byte and one of an unknown kind are dropped; the next one counts again.
- **Equal reports:** the module sends each keyboard report 3 or 4 times. Only a report that differs from the last one goes into the queue; after GONE
  the next one does in any case.
- **LEDS:** a frame goes out after each write (with TXEN = 1), when TXEN becomes 1, and every second. A write while one goes out sends one more afterwards.
- **Nothing is lost in a read:** a mouse report in the very tick in which MOUSE is read begins the next sums, and a keyboard report that comes
  while KEYS is read from a full queue takes the free place. An event wins over a clear of its bit in the same tick.

## Tested

`make -j5 test` in `keyboard` (25 seconds): five runs side by side with 4,900 random frames (good, repeated, cut short, unknown, rubbish, without a
stop bit), the module's clock right, 2 % slow and 2 % fast, one run at 115,200 baud, and a program that reads and writes at random. Every answer and the
interrupt line are compared with a model that takes its contents from what was sent; the frames to the module are read from the wire. 18 mistakes put in
on purpose: at first eight were not found; the bench now aims at the ticks where two things meet and at a full queue, and all 18 are.

In the computer (`../computer`, `make test`) the test program shows two reports of a keyboard and one of a mouse through the interrupt, and lights an LED.

## On the board

With the test program (`make load PROG=test` in `../computer`) the line "the keyboard:" shows STATUS: `0000FF00` if the module has said nothing. After
"all good" each report is shown: `keys` with KEYS, `mouse` with MOUSE, 16 digits each. Left Ctrl, Shift and Alt light Num, Caps and Scroll Lock.

| it shows | |
|---|---|
| nothing at all | the wires (RX and TX crossed?), the module's 5 V, its switches |
| STATUS with bit 5 or 6, as in `0000FF60` | the baud rate, the divider |
| keys, but no LED | the wire KBD_TX |
