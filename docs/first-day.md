# The board's first day

What to do when the Tang Console 138K is here: one step after the other, each with what must be seen before the next one begins. (2026-12-29. Nothing here has been tried yet.)
Each step needs only what the ones before it have shown to work, so a fault is always in the new part. All commands are for the MINGW64 shell.
**The bitstreams are built only when the board is there.**

## Before: the bitstreams

About an hour of computing for the PC. All five must be new: the button S1 moved to another pin, and the HDMI's start has changed.

| | in | command | time |
|---|---|---|---|
| 1 | `hello` | `make board` | minutes |
| 2 | `ddr3` | `make board` | minutes |
| 3 | `display` | `make board` | minutes |
| 4 | `computer` | `make board PROG=test` | 15 minutes, 13 GB |
| 5 | `computer` | `make board` | 15 minutes, 13 GB |

- If 4 or 5 says it is slower than 50 MHz: `make tries` (30 minutes) looks for a better area of the chip, then once more.
- `make load` builds a bitstream that is missing or older than its sources. So build first, and change nothing on the first day.
- The kernel, too: `make` in `forth`.

## What is needed

- A USB-C cable to the board's own USB connector: power, programming and the serial port. Its COM number: Windows' Device Manager, "Ports". Below it is COM4; if not,
  add `PORT=COM5`.
- openFPGALoader (1.2.0 is installed, and knows the Console and the GW5AST-138). If it finds no cable: the USB driver of the board's programming side, as with the Tang Nano 20K.
- A monitor with HDMI, a microSD card that may be overwritten (SDHC or SDXC, 4 to 32 GB).
- For later: the CH9350 module with keyboard and mouse, the LAN8720 module, the clock module.
- **On the first day nothing is plugged into the headers and the PMODs** until step 7. Pin 11 of both 40-pin headers has 5 V, which the FPGA's pins do not stand.

A terminal for the serial port, in `computer`; Ctrl-] ends it. Only one program at a time can have the port:

    python send.py --port COM4

## The steps

`make load` puts a bitstream into the FPGA until the power goes off. **Nothing goes into the flash before step 8**, so switching off and on always gives the board back as it came.

### 1. The board alone

Plug it in, nothing else. The state LED lights, and Windows shows a serial port.

    openFPGALoader -c ft2232 --detect

It must find a GW5AST-138, `0x0001081b`.

### 2. hello: the clock, a pin, the serial port

    cd /c/devl/hardware/flo64/hello
    make load

In the terminal once a second: `flo64`. Hold S1: it stops. Release: it goes on.

| | |
|---|---|
| nothing | the other serial port, if Windows shows two; then the pins U15 and V22 |
| rubbish | the clock is not 50 MHz, or the terminal's speed |
| the *other* button stops it | S1 and S2 are the other way round: AA13 and AB13 in all four `.cst` files, and in `../computer/board.md` |

**Write down** which key on the case is S1.

### 3. The DDR3

    cd /c/devl/hardware/flo64/ddr3
    make load

`calibrated`, then a line every half minute: `wrong lines 00000000  pins 00000000  good`. Let it run for 10 minutes. Otherwise: `../ddr3/ddr3.md`, "The test on the board".
This is the greatest unknown: Gowin's controller was only simulated by a model of ours.

### 4. HDMI alone

Connect the monitor.

    cd /c/devl/hardware/flo64/display
    make load

A picture in 640 x 480 with a white frame at the very edge. S2: the next of the five modes, S1: back to the first. Once a second a line with the kHz and Hz.
What to look at, and what faults mean: `../display/video.md`, "Step 1".

- No picture, but `monitor` and the right kHz: PSV first (`hdmi_psv` 0 in `hdmitest.v`).
- **Change the mode at least 20 times.** The picture must come up the same each time. If it sometimes has wrong colours, or none: "The start of the serializers" in `../display/video.md`.

### 5. The computer with its test program

A card may be in the slot; it is only read.

    cd /c/devl/hardware/flo64/computer
    make load PROG=test

34 lines that end with `ok`, `all good`, the state LED white, a screen in 1280 x 720, a tone of 436 Hz for 3 seconds. What each line tests and what
FAILED means: `../computer/computer.md`. Then type: it comes back. S1 starts it again; let it pass 10 times.

- No tone on the speaker, but in the monitor: `../audio/audio.md`, "The speaker's wires" (which amplifier it is, is not known).

### 6. FORTH over the serial port, then from the card

    cd /c/devl/hardware/flo64/computer
    make load
    cd ../forth
    make send

`make send` waits until the board asks: press S1 with S2 held. The kernel comes in about 15 seconds, then `flo64 FORTH, 133836384 bytes free` and the prompt, on the monitor too. Try:

    : SQ DUP * ;   7 SQ .          49
    SD-BLOCKS .                    the card's size in blocks of 512 bytes; 0: no card

**The card. This overwrites all that is on it.** End the terminal, then:

    make card

It asks once, then does everything by itself: the kernel, the directories, all apps, Scheme, LCARS and LEDIT, about 7 minutes (`../forth/apps.md`, "All of it at once").
At the end the board must start FORTH from the card, `sd card: loading ..`. If it stops, it says where; then once more. By hand, one file after the other, it goes too: `make install`,
`make system`, `make blocks` (`../forth/forth.md`).

    1100 LOAD                      Invaders (the USB keyboard comes in step 7; S1 ends it)
    10000 LOAD                     LCARS

### 7. The modules, one at a time

**Switch off before each wire.** Then `make load PROG=test` in `computer` again, and look at its line.

| module | wiring | the line |
|---|---|---|
| CH9350, keyboard and mouse | `../keyboard/keyboard.md`: 5 V, and **its TX through the divider** | `the keyboard:`, then each key shows its report |
| DS3231, clock | `../i2c/i2c.md`: 3.3 V from PMOD 2 | `I2C bus 0: 57 68 ok` |
| LAN8720, Ethernet | `../net/net.md`: 3.3 V **from a PMOD, not from the header** | `Ethernet: 0007C0F1 ok` |

With the network, in FORTH (`../forth/net.md`): `NET-ON DHCP . .NET`, then a ping to the router, a name, and the time:

    MY-GATEWAY @ PING
    S" pool.ntp.org" HOST . .IP
    60 TIME-ZONE !  S" pool.ntp.org" NET-TIME .

### 8. To stay

Only when all is good:

    cd /c/devl/hardware/flo64/computer
    make burn

Before that keep a copy of `build/flo64.fs` and `../forth/build/forth.img` outside the repository. From now on switching on gives FORTH. If a later bitstream does not work, `make load` still loads a good one.

## To be written down

What only the board can say, and where it goes:

| | where |
|---|---|
| which key is S1 | `../computer/board.md` |
| PSV: 1 for a picture? | `../display/video.md`, "The pins" |
| all five modes on this monitor, 20 changes of the mode | `../display/video.md`, "Step 1" |
| how long the DDR3 takes to calibrate; good after 10 minutes, and warm | `../ddr3/ddr3.md` |
| the DDR3's real speed: turning between reading and writing | `../display/blitter.md`; `PERF` (`../cpu/perf.md`) |
| the speaker's amplifier: which of the two formats | `../audio/audio.md` |
| does the serial port lose bytes when both sides send? | `../computer/boot.md` |
| the state LED: violet, and white with LED = 1 | `../computer/board.md` |
