# flo64: the plan

flo64 is flo32 made 64 bits wide and moved to the Tang Console 138K. The steps go from the
board up: each new piece is tested on its own before it joins the computer, as flo32 did
with `sdramtest` and `leds`.

## The board

| | Tang Nano 20K (flo32) | Tang Console 138K (flo64) |
|---|---|---|
| FPGA | GW2AR-18 | GW5AST-LV138PG484A |
| LUT4 | 20,736 | 138,240 |
| block RAM | 46 | 340 |
| DSP | | 298 |
| PLL | 2 | 12 |
| memory | 8 MB SDRAM, 32 bits | 1 GB DDR3, 32 bits, 800 Mbit/s a pin |
| video | HDMI | HDMI (up to 720p60 / 1080p30), RGB LCD connector |

## Registers 64 bits, memory 32 bits

- **The primary memory is the DDR3 on the Tang Mega 138K module** (1 GB, 32 bits,
  800 Mbit/s a pin): the processor's code and data, the FORTH kernel loaded from the
  SD card, the stacks. It is the only memory besides the block RAM: no SDRAM.
- The processor's registers, ALU and its port to the cache are 64 bits wide.
- The cache's lines are **32 bytes** (flo32: 16): one DDR3 burst of 8 on the 32-bit bus
  fills or writes one line, one command of Gowin's controller (256 bits) a line. A
  second 16 bytes cost only about 5 ns after the 60 to 100 ns to the first word. What
  in flo32 assumes 16-byte lines (the cache instructions, alignment, the blitter, the
  FORTH kernel) changes to 32 bytes. The jumps within a line need a
  5-bit target:
  - **CJMPL0 and CJMPL1**, two opcodes, for flo32's CJMPL (whose byte 1 is full: 4 bits
    of condition, 4 of target): the opcode gives target bit 4, CJMPL0 offsets 0 .. 15,
    CJMPL1 offsets 16 .. 31. An even / odd pair of opcodes, so that bit 0 of the opcode
    is target bit 4 (assigned in `cpu/isa.md`). In the assembler still
    `CJMPL <cond>, <label>`: it picks the opcode from the label's offset in the line.
  - UNEXT keeps one opcode: its byte 1 has room, the target is bits 4..0.
- **The shifts by a constant** (flo32's SHI): 64 bits need a 6-bit count, so byte 1
  keeps only 2 bits of the operation, and **two opcodes make two groups**, the shifts
  and the rotates: byte 1 bits 7..6 the operation in the group, bits 5..0 the count,
  0 .. 63. An even / odd pair of opcodes (assigned in `cpu/isa.md`):

  | byte 1 bits 7..6 | group 0 (even opcode): shifts | group 1 (odd opcode): rotates |
  |---|---|---|
  | 00 | LSLI | ROLI |
  | 01 | LSRI | RORI |
  | 10 | ASLI | ROCLI |
  | 11 | ASRI | ROCRI |

  - Bit 6 is the direction (0 left, 1 right); bit 7 makes a shift arithmetic, a rotate
    one with carry.
  - **ASLI n** (new): arithmetic shift left: the top bit (the sign) stays, bits 62..0
    are shifted left by n, 0s in: T = {T[63], (T << n)[62:0]}. C = the last bit shifted
    out of bit 62 (unchanged when n = 0), Z and N of the new T, V = 1 if T * 2^n does
    not fit in 64 bits, as LSLI (with V = 0 both give the same T).
  - **ROCLI n, ROCRI n** (new): rotate with carry, left / right: the 65 bits {C, T}
    rotated by n, as n times flo32's ROLC / RORC. The flags as the others': C = the
    last bit shifted out of T (unchanged when n = 0), Z and N of the new T, V = 0.
  - The shifts by a register (LSL2 .. ROR2) take the count from its bits 5..0 (flo32:
    4..0).
- Addresses: 1 GB needs 30 bits; physical addresses stay 32 bits, the PC 32 bits,
  sign-extended to 64.
- **No second memory.** The optional 32-bit SDRAM from two TANG_SDRAM modules was
  dropped (2026-12-22): the DDR3 is big enough, and the stack caches' sliding windows
  take care of the stacks' speed. So both 40-pin headers are free of memory: the first
  is the expansion header (step 5), the second is not assigned yet.

## Stack caches

- One stack cache per stack (data stack PSP, return stack RSP, Lisp stack LSP),
  **4 lines of 32 bytes** each (16 cells of 64 bits), below T, S and R in registers.
  The stacks grow down.
- **Coherence (A):** every load and store checks whether its address is inside a stack
  cache's window (128 contiguous bytes: one range check per stack cache, in parallel
  with the D-cache lookup); if so, it reads or writes the stack cache. FP-relative
  locals, PSP/RSP-based LDR/STR and pointers to locals in any register are correct
  without software rules.
- The window slides by one line ("lower" and "higher" are addresses; the top of the
  stack is at the low end): a push below the lowest line writes back the highest line
  (if dirty) and reuses it as the new lowest; a pop above the highest line drops the
  lowest line and reuses it as the new highest, read from memory on its first access.
  A dirty bit per line; lines entirely below SP hold only popped values and are dropped
  without writing.
- Spills and fills go through the D-cache.
- **SCF** (stack cache flush), for software (debugging, safety): **a 2-byte opcode**,
  the second byte says which stack caches are flushed, one bit each:

  | bit of the 2nd byte | stack cache |
  |---|---|
  | 0 | PSP |
  | 1 | RSP |
  | 2 | LSP |
  | 3 | iPSP |
  | 4 | iRSP |
  | 7..5 | 0 (reserved) |

  `SCF 0x01` flushes the data stack's, `SCF 0x1F` all five. A flush writes the dirty
  live lines through the D-cache; the lines stay in the stack cache, now clean, so the
  next pushes and pops go on without a fill. The first byte is assigned with the
  instruction set (`cpu/isa.md`).
- DMA and the blitter never access the stacks.
- **Five stack caches:** PSP, RSP, LSP and the interrupts' iPSP, iRSP (flo32's
  interrupt stacks). With I = 1 the interrupt pair is in use; the program's pair stays
  as it is. **No SCF on interrupts or RTI.** All five windows are range-checked, so a
  handler reading the program's stack through memory (the i-names) is correct.
- **Line states:** free (nothing in it to keep: entirely below SP, or fresh space after
  a push or ENTER; never read from memory, dropped without writing), clean, dirty,
  unloaded (in the window, read from memory on its first access). A write makes a free
  line dirty.
- **A write to a stack pointer slides the window**, one line a clock:
  - SP goes down: the highest lines leave the window; dirty ones are written back. New
    lines below the old SP are *free* after a push or ENTER (fresh space, no fill),
    *unloaded* after any other write.
  - SP goes up (pop, LEAVE, RET, an add): lines below the new SP become free, dropped
    without writing; new lines above are *unloaded*.
  - A far jump (a task switch with MOVR / MOV2) is the same over all 4 lines: dirty
    live lines written back, the new window unloaded.
  - So no SCF is needed for stack pointer writes; SCF is for debugging and safety.

## Exceptions, interrupts and the vector table

As in flo32, INTR n and EXC n (n one byte) and every exception and device interrupt
are calls through **a vector table of 256 entries** at VEC. flo64 has **64
exceptions** and **64 interrupts** (flo32: 16 and 16), so the ranges change:

| n | what | flo32 |
|---|---|---|
| 0 | reset: the processor starts here; INTR 0 jumps here too | 0 |
| 1 .. 63 | **exceptions** (EXC n); flo32's numbers kept: 1 an undefined opcode, 4 CONS with the heap full, 8 .. 13 the stack limits of PSP, RSP, LSP (also for iPSP, iRSP, which share the numbers of PSP, RSP); the rest free for new ones (to be assigned with `cpu/isa.md`, e.g. division by zero, a misaligned access, an access outside the memory) | 1 .. 15 |
| 64 .. 127 | **device interrupts**: 64 + the interrupt controller's number (0 .. 63, step 5) | 16 .. 31 (32 .. 47 free for more) |
| 128 .. 255 | **system calls** (INTR n from a program) | 48 .. 255 |

- **8 bytes an entry** (flo32: 4), room for a long jump to anywhere in the 32-bit
  address space; the table is 2 KB.
- **VEC is 2 KB aligned** (bits 10..0 always 0), so an entry's address is VEC with 8n
  put into bits 10..0, no adder, as in flo32.
- The interrupt controller hands the processor 64 + its number; its registers are 64
  bits (IRQ_FLAGS, IRQ_ENABLE, ...; step 5).

## Video and blitter

### Video unit

The details (modes, layers, formats, sprites, copper, registers): `../display/video.md`.

- **Output modes:** 640 x 480, 800 x 600, 1024 x 768, 1280 x 720 at 60 Hz,
  1920 x 1080 at 30 Hz (the board's HDMI: up to 720p60 / 1080p30). Each mode shows its
  picture **x1 or x2**, 1920 x 1080 also **x3**: 1280 x 720 x2 and
  1920 x 1080 x3 both give 640 x 360; 640 x 480 x2 gives 320 x 240.
- **Colour depths:** 1, 2, 4, 8 bits through the palette; 16 bits (RGB565); 32 bits
  (ARGB8888). The palette's 256 entries are ARGB, so paletted pictures have alpha too.
- **Layers:**
  - the **text layer**: cells of 8 x 8 or 8 x 16, a font of 256 characters chosen by
    the cell's code byte, the font by the cell's font byte; flo32's text window
    (OFFSET scrolling) stays;
  - the **graphics layer**, with alpha;
  - **each cell chooses** with two flags in byte 1, after flo32's LAYER: bit 5 GFX
    (the graphics in this cell, over the text), bit 4 FRONT (with GFX: the ink in
    front of the graphics). Graphics alone: GFX with a blank character. Rows of plain
    text fetch no graphics. BLINK and FLASH (bits 7, 6)
    work as in flo32;
  - the **sprites**, with alpha, in front of both.
  Text and graphics each have their own viewport and pixel-smooth scrolling in X and Y,
  wrapping round a virtual area larger than the screen.
- **The screens in DDR3:** whole lines in 32-byte bursts into line buffers in block
  RAM; the video unit has the highest priority at the DDR3 controller (1280 x 720 at
  32 bits and 60 Hz: about 220 MB/s).
- **No tearing:** the base registers take a new value at the start of the vertical
  blank (double buffering); an interrupt or a status bit says when.
- **A copper:** a list in block RAM of "at line n, write v into register r", run in
  the horizontal blank (palette changes, split screens, bases per band).
- **Sprites:** 128, up to 32 a line; 16 x 16, 32 x 32 or 64 x 64; 8-bit through the
  palette or 32-bit ARGB; x2 and x4, flips; collisions as in flo32. The patterns in
  DDR3 (moved into block RAM later if enough is left).
- **Coherence:** a write-through region for screens and patterns, its size in a
  register (several MB), with flo32's write-combining: writes are gathered and go out
  after a short delay or when a line is complete.
- **One timing generator for HDMI and the RGB LCD connector.**

### Blitter

The details (operations, the queue, registers): `../display/blitter.md`.

- Works on whole DDR3 lines (32 bytes a command): fills of several hundred MB/s.
- In pixels (8, 16, 32 bits), not bytes; sizes up to 4095 x 4095; the colour key in
  the pixel format.
- **Operations:** FILL, COPY (both directions, any overlap), COPY-KEY, BLEND (alpha,
  in DSP slices), FILL-BLEND (a see-through panel), raster ops (AND, OR, XOR, NOT),
  COLOUR-EXPAND (1 bit to ink and paper, or ink only: text in any font into the
  graphics layer), LINE, FRAME, STRETCH.
- A clipping rectangle in hardware.
- A command queue (a FIFO of commands); an interrupt when the queue is empty.
  *Open:* also a chained list of commands in memory.
- Start in the vertical blank or at a given line.
- Works in the write-through region, as in flo32.

## Steps

0. **The toolchain.** Gowin EDA, or Yosys + nextpnr-himbaechel + Apicula. Try a blinky
   with the open tools first; if the GW5AST-138 does not place, route and pack, or DDR3's
   I/O cells are missing, use Gowin EDA (which also has a DDR3 controller). *Gowin EDA
   works: `hello` builds with `gw_sh` (2026-12-21).*
1. **The board on its own**, each in its own folder with its own test:
   1. blinky and the buttons, `top.cst` with the console's pins;
   2. HDMI at 640 x 480 with a test pattern (flo32's `raster.v`, `tmds.v`,
      `serializer.v`, the serializer on the GW5A's primitives);
   3. the serial port, an echo;
   4. **DDR3** (`ddr3test`): calibration, then patterns over the whole 1 GB. The biggest
      new piece; simulated against a DDR3 model.
2. **The memory system on DDR3**: the controller in its own clock domain, the cache with
   one burst a line; separate instruction and data caches; a bigger boot block RAM.
3. **The processor on the board**: flo32's five stages at 64 bits, the multiplier in DSP
   slices, a smoke test in the boot block RAM; then raise the clock.
4. **The display, several resolutions**: a mode register and a table of timings
   (640 x 480, 800 x 600, 1024 x 768, 1280 x 720, 1920 x 1080 at 30 Hz), one PLL a pixel
   clock and a glitch-free switch, the block grid from the mode, line buffers for the
   widest mode, 1 to 8 bits through the palette plus 16- and 32-bit colour, HDMI
   sound's N/CTS for each pixel clock.
5. **The devices**: keyboard (CH9350), Ethernet (LAN8720); the SD card slot; the serial
   port through the BL616 (UART0). Extra devices go on the two PMODs and on the 40-pin
   headers (the first is the expansion header). All 3.3 V; the FPGA pins behind them come
   from the Console's schematic.

   **The PMODs** (16 signal pins):
   - **I2C bus 0** (SCL, SDA) for the DS3231 RTC, its EEPROM, the PCA9685 and others
     (about 8 to 10 modules; external pull-ups of about 4.7 kOhm if no module has them);
   - **SPI bus 0** (SCK, MOSI, MISO) with **8 chip selects** from a 74HC138 (or
     74LVC138) decoder: 3 address pins and an enable pin. The enable keeps every
     chip select high while the address changes, so no device sees a glitch;
   - **7 interrupt inputs** XINT0 .. XINT6.

   | PMOD | pin 1 | pin 2 | pin 3 | pin 4 | pin 7 | pin 8 | pin 9 | pin 10 |
   |------|-------|-------|-------|-------|-------|-------|-------|--------|
   | 1 (SPI, as Digilent type 2A) | /CS_EN | MOSI | MISO | SCK | A0 | A1 | A2 | XINT0 |
   | 2 (I2C, as Digilent type 6)  | XINT1 | XINT2 | SCL | SDA | XINT3 | XINT4 | XINT5 | XINT6 |

   Pins 5, 11 are ground, 6, 12 are 3.3 V.

   **The expansion header** (the first 40-pin header; 36 signal pins, the other 4
   power and ground, as the DE10-Nano's GPIO header; to be checked on the schematic):

   | what | pins | signals |
   |---|---|---|
   | **8 serial ports**, UART1 .. UART8, TX and RX | 16 | TX1 .. TX8, RX1 .. RX8 |
   | **SPI bus 1**, 8 chip selects through a second 74HC138 | 7 | SCK1, MOSI1, MISO1, /CS_EN1, A0_1, A1_1, A2_1 |
   | **I2C bus 1** | 2 | SCL1, SDA1 |
   | **11 interrupt inputs** | 11 | XINT7 .. XINT17 |
   | | **36** | |

   - The serial ports: flo32's UART with its FIFOs, eight times; each port its own
     speed (up to a few Mbaud), TX and RX only. RS-232 needs a level shifter (a
     MAX3232 for two ports), RS-485 a transceiver a port.
   - The interrupt inputs (XINT0 .. XINT17): low-active, the FPGA's pull-ups, so
     open-drain outputs can share one; each set to level or falling edge.
   - The second 40-pin header: not assigned yet. *Open:* the Ethernet module (LAN8720,
     RMII) has no pins on the PMODs or the first header, so it would go here; the
     CH9350 needs only a serial port (one of UART1 .. UART8, or pins here).

   **The interrupt controller: 64 interrupts**, its registers 64 bits wide (a flag and
   an enable bit an interrupt). Lower numbers come first. Interrupt k calls vector
   64 + k (see "Exceptions, interrupts and the vector table").

   | number | interrupt |
   |---|---|
   | 0 .. 3 | timers 0 .. 3 |
   | 4 | video (line, frame, collision, copper) |
   | 5 | blitter |
   | 6 | audio |
   | 7 | keyboard and mouse (CH9350) |
   | 8 | Ethernet |
   | 9 | SD card |
   | 10, 11 | SPI bus 0, SPI bus 1 |
   | 12, 13 | I2C bus 0, I2C bus 1 |
   | 14 | memory error (DDR3); the stack limits are exceptions 8 .. 13 |
   | 15 | reserved |
   | 16 .. 24 | UART0 .. UART8, one each |
   | 25 .. 31 | reserved |
   | 32 .. 49 | XINT0 .. XINT17 (32 .. 38 the PMODs, 39 .. 49 the expansion header) |
   | 50 .. 61 | reserved |
   | 62, 63 | software interrupts |

   | register | 64 bits |
   |---|---|
   | IRQ_FLAGS | an interrupt waits (read); writing 1 clears an edge-triggered one |
   | IRQ_ENABLE | an interrupt may interrupt |
   | IRQ_EDGE | XINTs: 1 falling edge, 0 level (low) |
   | IRQ_SET | writing 1 raises a software interrupt (62, 63) |
   | IRQ_NUMBER | read: the number of the first waiting, enabled interrupt (64: none) |
6. **The software**: the toolchain for flo64, the boot loader (loads the kernel from the
   SD card), the FORTH kernel at 64-bit cells, app blocks guarded against loading twice.
7. **Then the extras**: a bigger blitter, more sprites, a branch predictor.

## Decisions

| date | what |
|------|------|
| 2026-12-21 | Fresh start in `flo64`; the Tang Nano 20K attempt is kept in `../flo64_old`. |
| 2026-12-21 | Toolchain: trying Gowin EDA 1.9.11.03 Education, from MINGW64 with `gw_sh`; the first test is `hello` (step 1.3 before 1.1, since the serial port's pins are known). Chip version assumed C. |
| 2026-12-21 | The board is ordered; until it comes, builds only (no loading). |
| 2026-12-22 | The DDR3 on the module is the processor's primary memory. |
| 2026-12-22 | Cache lines of 32 bytes (one DDR3 burst), not flo32's 16. |
| 2026-12-22 | Stack caches: 4 lines per stack, an SCF opcode per stack (later the same day: one SCF with a mask); DMA and blitter never touch the stacks. |
| 2026-12-22 | Stack cache coherence: every load and store checks the windows (option A). LSP gets a stack cache too. |
| 2026-12-22 | Stack pointer writes slide the window (line states free / clean / dirty / unloaded); five stack caches (PSP, RSP, LSP, iPSP, iRSP), no SCF on interrupts. |
| 2026-12-22 | flo32's new cell layering taken over: LAYER (byte 1, bits 5..4) chooses text / graphics order per cell; BLINK and FLASH (bits 7, 6) as in flo32. Later the same day: read as the flags GFX and FRONT. |
| 2026-12-22 | 64 exceptions: the vector table of 256 entries is 0 reset, 1 .. 63 exceptions, 64 .. 127 device interrupts, 128 .. 255 system calls; 8 bytes an entry, VEC 2 KB aligned. |
| 2026-12-22 | No SDRAM: the DDR3 is the only memory; no memory on the 40-pin headers. |
| 2026-12-22 | The first 40-pin header is the expansion header: 8 serial ports (TX/RX), SPI bus 1 with 8 chip selects (74HC138), I2C bus 1, 11 interrupt inputs. |
| 2026-12-22 | The interrupt controller has 64 interrupts; its flag and enable registers are 64 bits. |
| 2026-12-22 | The SDRAM from the two 40-pin modules is optional (build option, off by default). Later the same day: dropped. |
| 2026-12-22 | SCF: a 2-byte opcode, the second byte a mask of the five stack caches (bit 0 PSP, 1 RSP, 2 LSP, 3 iPSP, 4 iRSP). |
| 2026-12-22 | LAYER read as two independent flags: bit 5 GFX, bit 4 FRONT (0, 2, 3 as flo32's; LAYER 1 becomes GFX with a blank character). The cell stays 32 bits. |
| 2026-12-22 | Video: 5 output modes with x1 / x2 (1920 x 1080 also x3); 1 to 32-bit colour; layers text and graphics with alpha, sprites with alpha in front; copper; 128 sprites, patterns in DDR3; write-through with write-combining. Blitter: line-wide, in pixels, FILL / COPY / COPY-KEY / BLEND / ROPs / COLOUR-EXPAND / LINE / FRAME / STRETCH, clipping, command FIFO, synced start. |
| 2026-12-21 | Two TANG_SDRAM modules for a 32-bit SDRAM (one comes with the Console, a second to buy). Dropped 2026-12-22. |
| 2026-12-21 | PMODs: one I2C bus, one SPI bus with 8 chip selects through a 74HC138 (with enable), 7 interrupt inputs. |
| 2026-12-21 | git keeps each folder's `Makefile`, never `Makefile.txt` (ignored). |
| 2026-12-21 | `hello` builds with `gw_sh` for GW5AST-138C (`set_device -name GW5AST-138C GW5AST-LV138PG484AC1/I0`): the toolchain works. |
| 2026-12-23 | Descriptions checked: stack limits are exceptions only, not interrupt 14; stack cache lines uncovered by a pop are read on their first access; alpha uses a' = a + (a >> 7) on both sides, as flo32. |
| 2026-12-23 | CJMPL becomes two opcodes, CJMPL0 and CJMPL1, whose bit 0 is bit 4 of the target: every byte of the 32-byte line can be reached. |
| 2026-12-23 | The shifts by a constant: two opcodes for two groups, shifts (LSLI, LSRI, ASLI, ASRI) and rotates (ROLI, RORI, ROCLI, ROCRI); new are ASLI (the top bit stays) and ROCLI, ROCRI (rotate with carry); byte 1 = 2 bits of operation and 6 bits of count (0 .. 63). |
