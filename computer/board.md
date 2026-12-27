# flo64: the board's registers

The version, the clock, the two buttons and the LED of the Tang Console (2026-12-23).
So far `board.v` has VERSION, CLK_HZ, BUTTONS and LED; the other registers read as 0, and S1 is
always the reset. The buttons are as in flo32 (`../../flo32/computer/README.md`, "The
buttons"), with their flags in a register of their own.

## The pins

| | pin | from |
|---|---|---|
| the 50 MHz clock | V22 | Sipeed's examples; `hello` |
| button S1, low while pressed | AA13 | the schematic (EX_KEY.0) |
| button S2, low while pressed | AB13 | the schematic (EX_KEY.1) |
| the green part of the state LED, on while low | V13 | the schematic (SYS_ACT) |

**The schematic** is Sipeed's for the Console 138K, V32001C, revision 1.3 of 2025-04-24
(`https://dl.sipeed.com/shareURL/TANG/Console/02_Schematic`). It corrects two things (2026-12-25):

- **S1 and S2 were the other way round:** the examples use AB13 as their reset, and that is S2. `top.cst`, `../hello` and
  `../ddr3` now have S1 at AA13. Which key is which on the case is still to be seen on the board.
- **The Console has no WS2812.** J16, from Sipeed's example for the module on another dock, belongs to the USB and HDMI side here. What there is:
  one RGB LED that shows the FPGA's state (red READY, blue DONE), whose green part the FPGA can switch through V13. That is the LED below.

A third button (reconfigure) loads the FPGA again and cannot be read.

## The headers and the PMODs

From the same schematic. The two 40-pin headers are drawn as SDRAM modules' sockets, and all their pins are 3.3 V.
**Both have 38 signals, 5 V at pin 11 and ground at pin 12, and nothing else: no 3.3 V.** The names are the schematic's.

| pin | name | J9 | J10 | | pin | name | J9 | J10 |
|---|---|---|---|---|---|---|---|---|
| 1 | D0 | E14 | R19 | | 2 | D1 | E13 | P19 |
| 3 | D2 | C15 | U21 | | 4 | D3 | C14 | T21 |
| 5 | D4 | B13 | R17 | | 6 | D5 | C13 | P16 |
| 7 | D6 | A14 | T18 | | 8 | D7 | A13 | R18 |
| 9 | D15 | B16 | W17 | | 10 | D14 | B15 | V17 |
| 11 | 5V | **5 V** | **5 V** | | 12 | GND | **GND** | **GND** |
| 13 | D13 | A16 | W22 | | 14 | D12 | A15 | W21 |
| 15 | D11 | B20 | P17 | | 16 | D10 | A20 | N17 |
| 17 | D9 | A21 | N14 | | 18 | D8 | B21 | N13 |
| 19 | A12 | B18 | V20 | | 20 | CLK | B17 | U20 |
| 21 | A9 | C17 | Y22 | | 22 | A11 | D17 | Y21 |
| 23 | A7 | A18 | AB22 | | 24 | A8 | A19 | AB21 |
| 25 | A5 | D15 | AA21 | | 26 | A6 | D14 | AA20 |
| 27 | WE | D16 | AB20 | | 28 | A4 | E16 | AA19 |
| 29 | DM0 | F14 | AA18 | | 30 | DM1 | F13 | AB18 |
| 31 | CAS | E17 | Y19 | | 32 | RAS | F16 | Y18 |
| 33 | CS | F21 | T20 | | 34 | BA0 | F15 | N15 |
| 35 | BA1 | C20 | U18 | | 36 | A10 | D20 | U17 |
| 37 | A0 | D19 | R16 | | 38 | A1 | E19 | P15 |
| 39 | A2 | C19 | R14 | | 40 | A3 | C18 | P14 |

- **HDMI:** its pins are in `../display/video.md`, "The pins".
- **The speaker's amplifier:** Y17, AB17, AA16, Y14 (`../audio/audio.md`, "The outputs").
- **Given out:** on J9 pins 1 to 8 and 37 to 39 for the interrupt inputs (`../extint/extint.md`), 21 to 36 for UART1 to 8 (`../uart/uart.md`), pins 9 and 10 for I2C bus 1 (`../i2c/i2c.md`) and 13 to 19 for SPI bus 1 (`../spi/spi.md`, "The pins"), on J10 pins 23 to 30 and 32 for Ethernet (`../net/net.md`), 9 and 10 for the keyboard (`../keyboard/keyboard.md`).
- **J9** ("SDRAM0", near the PCIe connector) is the plan's first header, the expansion header. **J10** ("SDRAM1", near the PMODs) is the
  second one, for the Ethernet and the keyboard module.
- Clock inputs of the FPGA on J10: U20, V20, Y18, Y19 (for the Ethernet module's REF_CLK).
- P19, R19, T20, U21 and Y21 on J10 are also pins of the FPGA's SSPI port: to be used last.

| PMOD | pin 1 | 2 | 3 | 4 | 7 | 8 | 9 | 10 |
|---|---|---|---|---|---|---|---|---|
| the schematic's name | IO0 | IO2 | IO4 | IO6 | IO1 | IO3 | IO5 | IO7 |
| the plan's PMOD 1: J6, "PMOD0" | V18 | G21 | F18 | C22 | V19 | G22 | E18 | B22 |
| the plan's PMOD 2: J7, "PMOD1" | W19 | F19 | E22 | E21 | W20 | F20 | D22 | D21 |

Pins 5 and 11 are ground, 6 and 12 are 3.3 V, as Digilent counts; the schematic counts from the other end, its pins 1 and 2 are 3.3 V.

## Registers

Base address `7000_0000`, 32 bits each: LDRW and STRW.

| offset | register | |
|---|---|---|
| `0x00` | VERSION | read: the day of the hardware (`version.txt`), as hex digits: `$2026_1226` |
| `0x04` | CLK_HZ | read: the processor's clock in Hz, as the FPGA was built |
| `0x08` | BUTTONS | read: bit 0 S1, bit 1 S2: 1 while pressed, not debounced |
| `0x0C` | CTRL | bit 0 S1INT, bit 1 S1IE, bit 2 S2IE (below) |
| `0x10` | FLAGS | bit 0 S1F, bit 1 S2F: the button was pressed. Writing 1 clears the bit |
| `0x14` | LED | bit 0: 1 lights the green part of the state LED; the other bits read as 0 |

After reset CTRL, FLAGS and LED are 0.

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

## The LED

The Console has one RGB LED for the FPGA's state: red READY and blue DONE, both on while the FPGA works, and green, which is ours.
So with LED = 0 it is violet and with 1 white. The pin V13 is low while the green part is on. A resistor to ground on the board lights it a little
even before the FPGA is loaded.

The test program lights it when all is good. (Until 2026-12-25 two WS2812 LEDs were planned here, which the Console does not have.)
