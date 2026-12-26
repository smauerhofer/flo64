# flo64: the timers

Four equal ones for regular interrupts, and a 64-bit count of the clock (`timer.v`, built and
simulated 2026-12-24, not yet on the board). Each timer is flo32's (`../../flo32/timer/timer.v`), with its flags in a
register of their own.

| timer | registers | interrupt | meant for |
|---|---|---|---|
| 0 | `7000_2000` | 2 | precise: FORTH's milliseconds (`MS`) |
| 1 | `7000_2010` | 3 | precise: free |
| 2 | `7000_2020` | 23 | slow: switching tasks, time-outs |
| 3 | `7000_2030` | 24 | slow: the cursor's blink, the clock |

The timers differ only in their interrupt: "slow" ones come after all other devices.

## Registers

Base address `7000_2000`. 32 bits each (LDRW, STRW), but TICKS has 64 (LDR).

| offset | register | |
|---|---|---|
| `0x10 n + 0x0` | CTRL | of timer n: bit 0 EN: it counts; bit 1 IE: it interrupts; bit 2 ONESHOT: it stops after one event |
| `0x10 n + 0x4` | PERIOD | the clock ticks from one event to the next; 0 = 2^32. A write also sets COUNT = PERIOD - 1 |
| `0x10 n + 0x8` | COUNT | read: the ticks left until the event, minus 1. Write: sets it |
| `0x10 n + 0xC` | FLAGS | bit 0 F: an event came; bit 1 OVR: another came while F was still 1, so one was missed. Writing 1 clears the bit |
| `0x40` | TICKS | read only, 64 bits: the clock ticks since reset |

After reset all are 0: nothing counts, no interrupt.

**How a timer counts:** with EN = 1, COUNT goes down by 1 every clock tick. At 0 comes the
event: F = 1, and COUNT starts again at PERIOD - 1 (ONESHOT: COUNT stays 0 and EN = 0). So
an event comes exactly every PERIOD ticks, however late the handler is.

    irq = F and IE

An event wins over a clear of F in the same tick, so none gets lost. A write of CTRL or COUNT
wins over what the event does to them.

**Starting a ONESHOT timer again:** write PERIOD (or COUNT) first, then EN. With COUNT still 0 the event comes at once.

**Other accesses** (another size, or an offset without a register) read 0 and change nothing.

**FLAGS is new:** in flo32 F and OVR are in CTRL, so clearing them also wrote EN, and the
handler of a one-shot timer had to take care not to start it again.

## The clock

The processor's clock in Hz is CLK_HZ, a register of the board (`7000_0004`):

    PERIOD = CLK_HZ / 1000          1 ms

| | at 50 MHz | at 100 MHz |
|---|---|---|
| the shortest step | 20 ns | 10 ns |
| the longest period (PERIOD = 0) | 85.9 s | 42.9 s |
| TICKS overflows after | 11,700 years | 5,800 years |

**TICKS** is for measuring: read it before and after, and subtract. One LDR reads all 64
bits at once, so there is no carry between two halves to look out for. It cannot be
stopped or set, so all tasks can use it at the same time. (flo32's 32-bit TICKS, on the
board's page, overflowed after 102 s.)

## Example

    ; timer 0: an interrupt every ms; r3 = $7000_2000, r4 = $7000_0000
            LDRW3   T, r4, 4            ; CLK_HZ
            ...                         ; T = T / 1000
            STRW3   T, r3, 4            ; PERIOD (and COUNT)
            LIT8    3                   ; EN, IE
            STRW3   T, r3, 0            ; CTRL

    ; its handler (T and r3 saved)
            LIT8    3                   ; F, OVR
            STRW3   T, r3, 0xC          ; FLAGS: clear them
            ...                         ; count the milliseconds
            RTI

## Tested

- `timer_tb.v` (`make -j4 test`): 190,000 stores and 84,000 loads at random in 4 runs, against a model that knows only when each event
  is due. 12 mistakes put in on purpose, all found. Not covered: a period of 2^32 ticks to its end.
- In the computer (`../computer/computer.md`, the line "four timers"): each timer once, its line at the interrupt controller, and 11
  interrupts of timer 0 while the program sleeps, 10,000 ticks from the first to the last.
