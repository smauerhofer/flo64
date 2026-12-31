# The serial devices, the timers, the interrupt inputs, the clock

`devices.fs`, part of the kernel: COLD compiles it. Tried in simulation only. The hardware and its pins are described in `../uart/uart.md`, `../spi/spi.md`,
`../i2c/i2c.md`, `../timer/timer.md` and `../extint/extint.md`.

A word that waits lets the other tasks run. A number that is out of its range (a port 9, say) is error -24.

## The serial ports UART1 to UART8

    115200 1 UART-OPEN   S" hello" 1 UART-TYPE   1 UART-CR
    1 UART-KEY EMIT      the next byte that comes
    1 UART-TERM          a terminal on port 1; Ctrl-X ends it

n is the port, 1 to 8. UART0 is the console: `KEY` and `EMIT`.

| word | what |
|---|---|
| `UART-OPEN` ( u n -- ) | u baud, 8N1; the queue is empty, and it receives from now on |
| `UART-CLOSE` ( n -- ) | receives no longer; what is in the queue stays |
| `UART-BAUD` ( u n -- ) | another speed, when all is sent; 3,125,000 at most at 50 MHz |
| `UART-KEY?` ( n -- f ) | is a byte there? |
| `UART-KEY` ( n -- c ) | the next byte; the task sleeps until it comes. From a port that is not open none ever comes |
| `UART-EMIT` ( c n -- ), `UART-TYPE` ( a u n -- ), `UART-CR` ( n -- ) | send; also without `UART-OPEN`, then at 115,200 baud |
| `UART-FLUSH` ( n -- ) | waits until all is sent |
| `UART-TERM` ( n -- ) | a terminal: what comes is shown, the keys are sent; Ctrl-X ends it |
| `UART-LOST` ( n -- a ) | variable: how many bytes were lost because the queue was full; 0 after `UART-OPEN` |
| `UART-STATUS` ( n -- x ), `UART-IO` ( n -- a ) | the register STATUS (bit 3 a byte was lost in the hardware, bit 4 one had no stop bit); the registers' address |

Each port has a queue of 4,096 bytes: 0.36 seconds at 115,200 baud.

## SPI, bus 0 and 1

    1000000 0 5 0 SPI-DEVICE FLASH2                          1 MHz, mode 0, device 5 on bus 0
    FLASH2 SPI-SELECT  $9F FLASH2 SPI-SWAP DROP  0 FLASH2 SPI-SWAP .  FLASH2 SPI-RELEASE

| word | what |
|---|---|
| `SPI-DEVICE` ( hz mode dev bus "name" -- ) | makes a word for a device: at most hz, mode 0 to 3, dev 0 to 7. `name` ( -- d ) |
| `SPI-SELECT` ( d -- ) | its speed and mode, its chip select on. The bus belongs to the task until `SPI-RELEASE`; another task waits here |
| `SPI-RELEASE` ( d -- ) | the chip select off, the bus free |
| `SPI-SWAP` ( c d -- c' ) | a byte out, and the one that came in with it |
| `SPI-SEND` ( a n d -- ) | n bytes out; what comes in is thrown away |
| `SPI-RECEIVE` ( a n d -- ) | n bytes in; `$FF` goes out |

## I2C, bus 0 and 1

    CREATE BUF 8 ALLOT   BUF 2 $11 $68 I2C-READ .            two registers of device $68, from $11 on; -1: it answered
    $50 I2C1 I2C? .                                          is there a device $50 on bus 1?

dev is the device's address of 7 bits, on bus 0; `I2C1` ( dev -- dev' ) makes it one on bus 1. f is true when the device acknowledged everything; if not,
what is at a means nothing.

| word | what |
|---|---|
| `I2C-READ` `I2C-WRITE` ( a n reg dev -- f ) | n bytes from or into the device's registers, from reg on (one byte) |
| `I2C-RECEIVE` `I2C-SEND` ( a n dev -- f ) | n bytes without a register: for devices that have none, or whose addresses have two bytes (send them first) |
| `I2C?` ( dev -- f ) | does it answer? |
| `I2C-SPEED` ( hz bus -- ) | 100000 after COLD; 400000 for fast devices |
| `I2C-RESET` ( bus -- ) | frees a bus that a device holds, as after a reset in the middle of a transfer |

A bus belongs to one task for the time of a transfer, so tasks may share it.

## The timers 1 to 3

    : BLINK ( -- )  500000 1 TIMER-START  BEGIN 1 TIMER-WAIT  (something)  KEY? UNTIL  1 TIMER-STOP ;

Timer 0 is the kernel's (`MS`, `MILLIS`). For a pause `MS` is enough; a timer keeps a steady beat, however long the program needs in between.

| word | what |
|---|---|
| `TIMER-START` ( us n -- ) | a period of us microseconds, again and again; 10 at least and 85 seconds at most, at 50 MHz |
| `TIMER-STOP` ( n -- ) | |
| `TIMER-WAIT` ( n -- ) | the task sleeps until a period ends; not at all if one has ended since the last time |
| `TIMER?` ( n -- f ) | has one ended since this was asked the last time? |
| `TIMER@` ( n -- u ) | how many have ended since `TIMER-START` |

## The interrupt inputs 0 to 17

    0 3 XINT-MODE  -1 3 XINT-FILTER  3 XINT-ON               a button from input 3 to ground
    3 XINT-WAIT                                              until somebody presses it

| word | what |
|---|---|
| `XINT@` ( -- x ) | all inputs now: bit n is input n, 1 high |
| `XINT-MODE` ( mode n -- ) | when it asks: 0 at a falling edge, 1 at a rising one, 2 while it is low, 3 while it is high |
| `XINT-FILTER` ( f n -- ) | f true: debounced, a change counts after 10 ms |
| `XINT-ON` `XINT-OFF` ( n -- ) | from now on; no longer. `XINT-MODE` and `XINT-FILTER` switch it off: `XINT-ON` comes last |
| `XINT?` ( n -- f ) | did it ask since this was asked the last time? |
| `XINT-WAIT` ( n -- ) | the task sleeps until it asks |

**Modes 2 and 3** are for devices that hold the wire until they are served. After it has asked, the input is off until the next `XINT?` or `XINT-WAIT`:
serve the device in between.

`IRQ-ON` and `IRQ-OFF` ( k -- ) let any interrupt k come or not (the numbers: `../docs/plan.md`, step 5). `IRQ-ON` of one that has no handler ends in an error.

## The clock: a DS3231 on I2C bus 0

COLD sets `NOW` from it, unless its battery was empty or there is none. From then on the kernel's milliseconds count; `RTC-LOAD` sets `NOW` anew.

| word | what |
|---|---|
| `TIME!` ( sec min hour -- ), `DATE!` ( day month year -- ) | set `NOW` and the clock |
| `TIME&DATE` ( -- sec min hour day month year ) | what `NOW` says |
| `RTC-LOAD` ( -- f ) | `NOW` from the clock; false: there is none, or its time is wrong |
| `RTC@` ( -- secs -1 \| 0 ), `RTC!` ( secs -- f ) | the clock itself, in seconds as `NOW`. `RTC!` also starts its square wave of 1 Hz |
| `RTC-OK?` ( -- f ) | it answers and has not stood still since it was set |
| `RTC-TEMP` ( -- n ) | its temperature in quarters of a degree Celsius |

A tick of its square wave, wired to input 1: `0 1 XINT-MODE 1 XINT-ON`, then `1 XINT-WAIT` once a second.

## Against flo32

- One set of words with the port's number for eight ports, instead of `UART1-…`.
- `T1-…` are `TIMER-…`, `EXT-…` are `XINT-…`, with the number, and a waiting task sleeps.
- `I2C-READ` and `I2C-WRITE` are as they were. The words for single bytes (`I2C-START`, `I2C-PUT`, ..) are gone: the hardware runs a whole transfer.
- SPI is new. The words for the clock module's EEPROM (`EEC@`, ..) are not there; `I2C-SEND` and `I2C-RECEIVE` reach it.
- The seconds come from the kernel's milliseconds, not from the DS3231's square wave.

## How it is made

- **One handler**, `irq_event` in `forth.s`, for the interrupts 3, 15 to 24 and 32 to 49, and for Ethernet (6) and the picture decoder (27). Each has a record of 32 bytes in `EVENTS`: how often it came (a port: how many
  bytes), which task waits, what the program has seen, the bytes that were lost. The words compare the first with the third, so nothing has to be cleared
  between the handler and a task. The handler wakes the task; `HALT` and `KILL` take a task out of the records.
- **One task at a time** may wait for the same port, timer or input.
- SPI and I2C use no interrupts: a task looks and does `PAUSE`. The records 10 to 13 only say which task has the bus.
- The received bytes of the ports lie at `3BF0_8000`, 4 KB each.

Tested: 46 tests (`devtest.fs`). In the test bench port 1 is connected to itself and 2 to 3, two ports drive interrupt inputs, a flash is on SPI bus 0, SPI bus 1
gets its own bytes back, and three I2C devices answer. Eight mistakes put in on purpose were all found.
Not tested: real devices and wires; `UART4` to `UART8` receiving; SPI modes 1 to 3 with a device that needs them (their settings are checked, not the edges).
