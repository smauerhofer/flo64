# flo64: the address map

Where everything is (2026-12-23). Nothing is built yet. An address has 32 bits; in a
64-bit register its upper half is 0. Everything is below `$8000_0000`, so LIT8 + LITX24
loads any address in 6 bytes (`../cpu/isa.md`).

## The whole

| address | size | what | code | cached |
|---|---|---|---|---|
| `0000_0000 - 0000_FFFF` | 64 KB | **boot RAM** (block RAM, loaded with the FPGA), read-only after the boot | yes | no |
| `0001_0000 - 3FFF_FFFF` | 1 GB - 64 KB | **DDR3** | yes | yes |
| `4000_0000 - 6FFF_FFFF` | | nothing | no | |
| `7000_0000 - 701F_FFFF` | 2 MB | **I/O**: the devices | no | no |
| `7020_0000 - FFFF_FFFF` | | nothing | no | |

- **Nothing** means: a load or store there raises exception 3, a jump there exception 5.
  A jump into the I/O raises exception 5 too.
- **An address is the DDR3's own address:** nothing is added or taken off. The DDR3's first
  64 KB lie under the boot RAM and are not used, by the video unit and the blitter
  neither.
- **Free addresses in the I/O** read as 0, and writes there do nothing. So the processor
  needs only a few comparisons of the upper bits to find exceptions 3 and 5.

## The boot RAM

| address | what |
|---|---|
| `0000_0000 - 0000_07FF` | the boot loader's vector table: VEC after reset |
| `0000_0800 - 0000_FFFF` | the boot loader's code, data and stacks |

The processor starts at address 0 (entry 0). 64 KB are 32 of the 340 block RAMs.

**After the boot all of it is read-only** (`0000_0000 - 0000_FFFF`): the boot loader sets
BOOT_LOCK (below) as its last step, and only a reset clears it. From then on every store
there raises exception 3, so also a write through a pointer that is 0. Loads and jumps
still work. Until then it can be written, as the loader needs data and stacks before the
DDR3 is ready.

Before it sets BOOT_LOCK the loader moves PSP and RSP to the DDR3, and the stack caches'
lines of the old stacks must be written back or dropped.

The DDR3 follows at once, so JMPL and JSRL (8 MB) reach from the boot RAM into the kernel
and back, and LIT24 (4 bytes) loads any address in the first 8 MB.

## The DDR3

| address | what |
|---|---|
| `0001_0000 - 0001_07FF` | the kernel's vector table (VEC after the boot) |
| `0001_0800 ...` | the kernel, then its dictionary (`forth`, to come) |
| `3C00_0000 - 3FFF_FFFF` | the **write-through region** after reset, 64 MB: screens, tiles, sprite patterns, fonts for the blitter |

The region's place and size are registers of the memory controller (below). It is a power
of two in size, at a multiple of its size, so one comparison of the upper bits finds it.
64 MB hold eight screens of 1920 x 1080 in 32 bits (8.3 MB each).

The stacks must be in the DDR3, outside the write-through region; only the boot loader's
are in the boot RAM.

## The I/O

A device has a page of 4 KB (or more), so its base is 6 bytes to load and LDRW3 / STRW3
reach its first 128 registers from it. The registers are 32 bits wide: **LDRW and STRW**.
Only the interrupt controller's are 64 bits: LDR and STR. I/O is never cached; the
accesses happen one by one, in the program's order. None waits for something outside the
FPGA; a store to a device without room raises exception 7, the blitter 14
(`../cpu/isa.md`).

| address | device | registers |
|---|---|---|
| `7000_0000` | the board: version, buttons, LEDs, clock ticks | to come |
| `7000_1000` | the interrupt controller | below |
| `7000_2000` | timers 0 .. 3 | to come (flo32's timer) |
| `7000_3000` | the memory: the write-through region, the DDR3's state | below |
| `7000_4000` | performance counters | to come (flo32's perf) |
| `7000_5000` | sound | to come (flo32's audio) |
| `7000_6000` | keyboard and mouse (CH9350) | to come (flo32's keyboard) |
| `7000_7000` | the microSD card | to come (flo32's sdcard) |
| `7000_8000` | SPI bus 0 (PMOD) | to come |
| `7000_9000` | SPI bus 1 (expansion header) | to come |
| `7000_A000` | I2C bus 0 (PMOD) | to come |
| `7000_B000` | I2C bus 1 (expansion header) | to come |
| `7000_C000` | the interrupt inputs XINT0 .. XINT17: their pins | to come |
| `7000_D000` | the SPI flash | to come (flo32's sdcard) |
| `7000_E000` | Ethernet | to come (flo32's eth) |
| `7000_F000` | the blitter | `../display/blitter.md` |
| `7001_0000 + n * 1000` | UART n, n = 0 .. 8 (`7001_0000 - 7001_8FFF`) | `../uart/uart.md` |
| `7002_0000 - 7002_0FFF` | Ethernet's receive window | |
| `7002_1000 - 7002_1FFF` | Ethernet's send window | |
| `7003_0000 - 7003_FFFF` | the sound's sample memory | |
| `7010_0000 - 7011_FFFF` | the video unit | `../display/video.md` |

### The board (`7000_0000`)

| offset | register | what |
|---|---|---|
| `0x04` | CLK_HZ | read: the processor's clock in Hz, as the FPGA was built |

The others are to come.

### The interrupt controller (`7000_1000`, 64 bits each)

| offset | register | (`../docs/plan.md`, step 5) |
|---|---|---|
| `0x00` | IRQ_FLAGS | an interrupt waits; writing 1 clears |
| `0x08` | IRQ_ENABLE | may interrupt |
| `0x10` | IRQ_EDGE | XINTs: edge or level |
| `0x18` | IRQ_SET | raises a software interrupt |
| `0x20` | IRQ_NUMBER | the first waiting, enabled interrupt |

### The memory (`7000_3000`)

| offset | register | what |
|---|---|---|
| `0x00` | MEM_STATUS | read: bit 0 the DDR3 is ready (calibrated); bit 1 an error (interrupt 0) |
| `0x04` | WT_BASE | the write-through region's address, a multiple of its size; after reset `3C00_0000` |
| `0x08` | WT_SIZE | its size, a power of two (0: no region); after reset `0400_0000` |
| `0x0C` | BOOT_LOCK | bit 0: the boot RAM is read-only. Writing 1 sets it, writing 0 does nothing, reset clears it |

The region is set once, before anything is in it or cached from it. Code that a program
writes needs no register or instruction: the hardware keeps the instruction cache in step
(`../cpu/isa.md`, "Code that a program writes").
