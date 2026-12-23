# flo64: the interrupt controller

It collects the 64 interrupts of the devices and offers the processor the most urgent one
(2026-12-23; not built yet). How the processor takes it: `isa.md`, "A device's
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
- **Before changing IRQ_EDGE,** disable the interrupt; clear its flag afterwards.

## What it gives the processor

From registers, as in flo32, so that no device is on the processor's slow paths:

    irq       some enabled interrupt k asks with 64 - k > LEVEL
    irq_num   the lowest such k
    irq_live  whether interrupt k still asks in this tick

The processor takes the interrupt only if E = 1 and `irq_live` still holds. There is no
register for interrupts in service and no EOI: LEVEL in ST does that.
