# flo64: the interrupt controller

It collects the 64 interrupts of the devices and offers the processor the most urgent one
(`irqc.v`, built and simulated 2026-12-24; not yet on the board). How the processor takes it: `isa.md`, "A device's
interrupt". Which number is which device: `../docs/plan.md`, step 5.

## Registers

Base address `7000_1000`, **64 bits each** (LDR, STR); bit k is interrupt k.

| offset | register | |
|---|---|---|
| `0x00` | IRQ_FLAGS | read: 1: interrupt k asks. Writing 1 clears a flag that is kept: an XINT by edge, a software interrupt |
| `0x08` | IRQ_ENABLE | 1: interrupt k may interrupt |
| `0x10` | IRQ_EDGE | bits 49..32 (XINT0 .. XINT17): 1 by edge, 0 by level. The others are 0 |
| `0x18` | IRQ_SET | writing 1 to bit 62 or 63 raises that software interrupt |
| `0x20` | IRQ_NUMBER | read: the lowest k that asks and is enabled, 64 if there is none |
| `0x28` | IRQ_ON | writing 1 sets that bit of IRQ_ENABLE; the others stay |
| `0x30` | IRQ_OFF | writing 1 clears that bit of IRQ_ENABLE; the others stay |

After reset all are 0.

- **Most flags follow their device:** the flag is 1 while the device asks, and goes to 0 when
  the handler has served the device. Only the XINTs by edge and the software interrupts
  are kept here until 1 is written. An event wins over a clear in the same tick.
- **The flags show an interrupt that is not enabled too,** so a program can look instead of
  being interrupted.
- **IRQ_ON and IRQ_OFF** (new): a program that reads IRQ_ENABLE, changes a bit and writes it
  back could lose a change that a handler makes in between. With these two that cannot
  happen, and no CLRE is needed.
- **Another width** than 64 bits loads 0, and stores nothing.
- **Before changing IRQ_EDGE,** disable the interrupt; clear its flag afterwards.

## What it gives the processor

From registers, as in flo32, so that no device is on the processor's slow paths:

    irq       some enabled interrupt k asks with 64 - k > LEVEL
    irq_num   the lowest such k
    irq_live  whether interrupt k still asks in this tick

The processor takes the interrupt only if E = 1 and `irq_live` still holds. There is no
register for interrupts in service and no EOI: LEVEL in ST does that.

**From the line to `irq` it takes 2 ticks:** in the first the enabled flags go into registers, in the second the lowest of them
is found and compared with LEVEL. So `irq` may still be 1 for 2 ticks after the device was served.
Only a program's access to a device serves one; therefore `irq_live` is 0 for the 2 ticks after every such access, to whatever device. If
the processor wants to take an interrupt just then, it drops it, and asks again a few ticks later, when `irq` is right. So
**an interrupt that was served, or switched off with IRQ_OFF, never comes late.** It costs nothing in the processor's slow
ways.

A software interrupt comes some ticks after the store to IRQ_SET, not right behind it.

## What is connected

| interrupt | |
|---|---|
| 0 | the memory's error bit, MEM_STATUS (`../computer/address-map.md`) |
| 2, 3 | timers 0, 1 (`../timer/timer.md`) |
| 9, 10 | the microSD card, SPI bus 0 (`../spi/spi.md`) |
| 14 | UART0 |
| 23, 24 | timers 2, 3 |
| 62, 63 | the software interrupts |

All other lines are 0 until their devices are built.

## Tested

`make -j4 test-irqc1 test-irqc2 test-irqc3 test-irqc4` in `stage1` (also in `make test` there): lines that come and go,
LEVEL, stores and loads at random, with resets, against a model that knows the flags without delay. 800,000 ticks, 0 wrong. In 6,700
ticks `irq` still showed an interrupt that was served, and `irq_live` held it back. Of 17 mistakes put in on purpose 15 are found; the
other two change nothing (every access to a device takes 2 ticks at least; `io_ready` a tick too long is not looked at).

The computer's test program (`../computer/computer.md`) takes software interrupts, one inside another, and lets UART0 send and receive
by interrupts.
