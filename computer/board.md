# flo64: the board's registers

The version, the clock, the two buttons and the two LEDs of the Tang Console (2026-12-23;
not built yet). The buttons are as in flo32 (`../../flo32/computer/README.md`, "The
buttons"), with their flags in a register of their own.

## The pins

| | pin | from |
|---|---|---|
| the 50 MHz clock | V22 | Sipeed's examples; `hello` |
| button S1, low while pressed | AB13 | Sipeed's examples; `hello` |
| button S2, low while pressed | AA13 | the project snestang (its file for the Console) |
| the RGB LEDs, WS2812, both on one wire | J16 | Sipeed's example `ws2812` for the module |

Sipeed's page names 2 user buttons, 3 user LEDs and 2 RGB LEDs. **To be checked against
the schematic and on the board:** S2 and the LEDs' pin, which button is which, how the
RGB LEDs are chained, and where the other user LEDs are. A third button (reconfigure)
loads the FPGA again and cannot be read.

## Registers

Base address `7000_0000`, 32 bits each: LDRW and STRW.

| offset | register | |
|---|---|---|
| `0x00` | VERSION | read: the day the FPGA was built, as hex digits: `$2026_1223` |
| `0x04` | CLK_HZ | read: the processor's clock in Hz, as the FPGA was built |
| `0x08` | BUTTONS | read: bit 0 S1, bit 1 S2: 1 while pressed, not debounced |
| `0x0C` | CTRL | bit 0 S1INT, bit 1 S1IE, bit 2 S2IE (below) |
| `0x10` | FLAGS | bit 0 S1F, bit 1 S2F: the button was pressed. Writing 1 clears the bit |
| `0x14` | LED0 | the first RGB LED: bits 23..16 red, 15..8 green, 7..0 blue; 0 is off |
| `0x18` | LED1 | the second |

After reset CTRL, FLAGS and the LEDs are 0.

## The buttons

| CTRL bit | name | |
|---|---|---|
| 0 | S1INT | 0: S1 is the reset of the whole computer. 1: S1 is a button like S2 and resets nothing |
| 1 | S1IE | S1 interrupts when pressed; only with S1INT = 1 |
| 2 | S2IE | S2 interrupts when pressed |

    irq = (S1F and S1IE) or (S2F and S2IE)          interrupt 25

- A press counts once the button has been down for 10 ms in a row, so a bouncing contact
  sets its flag once. With S1INT = 0, S1 sets no flag.
- The flags are set whatever the enables say: clear them before enabling an interrupt.
- **The reset** by S1 also clears BOOT_LOCK (`address-map.md`) and starts the boot loader.
  With S1INT = 1 only loading the FPGA again brings it back, unless the program writes 0.

## The LEDs

The WS2812 takes its colour as a stream of 24 bits over one wire, 1.25 us a bit. The
hardware does that: a program only writes LED0 or LED1. Then both colours go out, about
60 us, and a pause of 300 us after them.

A write never waits and never raises exception 7: what counts is the last colour. If it
is written again while the colours are going out, they go out once more afterwards.

They are very bright: `$10` for a colour is enough to see it.
