# flo64: the address map

Where everything is. Built so far (2026-12-26): the boot RAM, the DDR3, the memory's registers, the
board's page, the interrupt controller, the timers, the microSD card, the SPI buses, the SPI flash, the I2C buses, the interrupt inputs, the keyboard and the nine serial ports (`computer.md`). An address has 32 bits; in a
64-bit register its upper half is 0. Everything is below `$8000_0000`, so LIT8 + LITX24
loads any address in 6 bytes (`../cpu/isa.md`).

## The whole

| address | size | what | code | cached |
|---|---|---|---|---|
| `0000_0000 - 0000_3FFF` | 16 KB | **boot RAM** (block RAM, loaded with the FPGA), read-only after the boot | yes | no |
| `0000_4000 - 0000_FFFF` | 48 KB | the boot RAM again, three times: not to be used | | |
| `0001_0000 - 3FFF_FFFF` | 1 GB - 64 KB | **DDR3** | yes | yes |
| `4000_0000 - 6FFF_FFFF` | | nothing | no | |
| `7000_0000 - 701F_FFFF` | 2 MB | **I/O**: the devices | no | no |
| `7020_0000 - FFFF_FFFF` | | nothing | no | |

- **Nothing** means: a load or store there raises exception 3, a jump there exception 5.
  A jump into the I/O raises exception 5 too.
- **An address is the DDR3's own address:** nothing is added or taken off. The DDR3's first
  64 KB lie under the boot RAM and its copies and are not used, by the video unit and the blitter
  neither.
- **Free addresses in the I/O** read as 0, and writes there do nothing. So the processor
  needs only a few comparisons of the upper bits to find exceptions 3 and 5.

## The boot RAM

| address | what |
|---|---|
| `0000_0000 - 0000_07FF` | the boot loader's vector table: VEC after reset |
| `0000_0800 - 0000_3FFF` | the boot loader's code, a block of the card at `2000`, its stacks at the end (`boot.md`) |

The processor starts at address 0 (entry 0). The boot RAM had 64 KB until 2026-12-31. 16 KB are 8 of the 340 block RAMs
(`../cpu/stage4/bootram.v`). Bits 14 and 15 of the address do not count there, so its 16 KB come four times below `0001_0000`:
that needs no logic, and the lock holds for all four.

**After the boot all of it is read-only** (`0000_0000 - 0000_FFFF`, with the copies): the boot loader sets
BOOT_LOCK (below) as its last step, and only a reset clears it. From then on every store
there raises exception 3, so also a write through a pointer that is 0. Loads and jumps
still work. Until then it can be written, as the loader needs data and stacks before the
DDR3 is ready.

**A reset does not load the boot RAM again,** only loading the FPGA does. So after a press of
S1 the loader finds its data as it left them: it must set every variable itself, and never
write over its code or its constants.

Before it sets BOOT_LOCK the loader moves PSP and RSP to the DDR3, and the stack caches'
lines of the old stacks must be written back: writing the two pointers does that, and the
store to BOOT_LOCK waits for it (`../cpu/cpu.md`).

The DDR3 begins at `0001_0000`, so JMPL and JSRL (8 MB) reach from the boot RAM into the kernel
and back, and LIT24 (4 bytes) loads any address in the first 8 MB.

## The DDR3

| address | what |
|---|---|
| `0001_0000 - 0001_07FF` | the kernel's vector table (VEC after the boot) |
| `0001_0800 ...` | the kernel, then its dictionary; the rest of the map is proposed in `../forth/forth.md` |
| `3BFF_0000 - 3BFF_FFFF` | the two stacks a program is started with (`boot.md`); it may put its own elsewhere |
| `3C00_0000 - 3FFF_FFFF` | the **write-through region** after reset, 64 MB: screens, tiles, sprite patterns, fonts for the blitter |

The region's place and size are registers of the memory controller (below). It is a power
of two in size, at a multiple of its size, so one comparison of the upper bits finds it.
64 MB hold eight screens of 1920 x 1080 in 32 bits (8.3 MB each).

**Before the DDR3 is ready** (MEM_STATUS, below) a load or store there waits, and so does a jump. It takes a few
milliseconds after the FPGA is loaded; if it never gets ready, the program waits for ever. So the boot loader
looks at MEM_STATUS first. A reset by S1 does not touch the DDR3, but what was only in the caches is lost.

The stacks must be in the DDR3, outside the write-through region; only the boot loader's
are in the boot RAM. A push or pop in the I/O raises exception 3.

## The I/O

A device has a page of 4 KB (or more), so its base is 6 bytes to load and LDRW3 / STRW3
reach its first 128 registers from it. The registers are 32 bits wide: **LDRW and STRW**.
Some have 64 bits, for LDR and STR; the device's page says which. With another width a load
gives 0 and a store does nothing (`../cpu/isa.md`). I/O is never cached; the
accesses happen one by one, in the program's order. None waits for something outside the
FPGA; a store to a device without room raises exception 7, the blitter 14
(`../cpu/isa.md`).

| address | device | registers |
|---|---|---|
| `7000_0000` | the board: version, clock, buttons, LED | `board.md` |
| `7000_1000` | the interrupt controller | `../cpu/irqc.md` |
| `7000_2000` | timers 0 .. 3, the clock ticks | `../timer/timer.md` |
| `7000_3000` | the memory: the write-through region, the DDR3's state | below |
| `7000_4000` | performance counters | `../cpu/perf.md` |
| `7000_5000` | sound | `../audio/audio.md` |
| `7000_6000` | keyboard and mouse (CH9350) | `../keyboard/keyboard.md` |
| `7000_7000` | the microSD card | `../spi/spi.md` |
| `7000_8000` | SPI bus 0 (PMOD) | `../spi/spi.md` |
| `7000_9000` | SPI bus 1 (expansion header) | `../spi/spi.md` |
| `7000_A000` | I2C bus 0 (PMOD) | `../i2c/i2c.md` |
| `7000_B000` | I2C bus 1 (expansion header) | `../i2c/i2c.md` |
| `7000_C000` | the interrupt inputs XINT0 .. XINT17 | `../extint/extint.md` |
| `7000_D000` | the SPI flash | `../spi/spi.md` |
| `7000_E000` | Ethernet | `../net/net.md` |
| `7000_F000` | the blitter | `../display/blitter.md` |
| `7001_0000 + n * 1000` | UART n, n = 0 .. 8 (`7001_0000 - 7001_8FFF`) | `../uart/uart.md` |
| `7002_0000 - 7002_07FF` | Ethernet's receive window | `../net/net.md` |
| `7002_1000 - 7002_17FF` | Ethernet's send window | `../net/net.md` |
| `7003_0000 - 7003_7FFF` | the sound's two banks | `../audio/audio.md` |
| `7004_0000 - 7004_3FFF` | the MP3 decoder: registers, stream, values | `../audio/mp3.md` |
| `7005_0000 - 7005_1FFF` | the picture decoder: registers, bytes (built, not yet in the computer) | `../picture/jpeg.md` |
| `7010_0000 - 7011_FFFF` | the video unit | `../display/video.md` |

### The memory (`7000_3000`)

| offset | register | what |
|---|---|---|
| `0x00` | MEM_STATUS | read: bit 0 the DDR3 is ready (calibrated); bit 1 an error (interrupt 0; stays 1), writing 1 clears it |
| `0x04` | WT_BASE | the write-through region's address, a multiple of its size; after reset `3C00_0000` |
| `0x08` | WT_SIZE | its size, a power of two (0: no region); after reset `0400_0000` |
| `0x0C` | BOOT_LOCK | bit 0: the boot RAM is read-only. Writing 1 sets it, writing 0 does nothing, reset clears it |

An error is a line that did not come from the DDR3 in 41 us (`../ddr3/ddr3.md`); the load then gets anything. The
region's smallest size is 4 KB.

The region is set once, before anything is in it or cached from it. Code that a program
writes needs no register or instruction: the hardware keeps the instruction cache in step
(`../cpu/isa.md`, "Code that a program writes").
