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

The instruction set is in `../cpu/isa.md`; here are the decisions behind it.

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
    is target bit 4 (0x4E, 0x4F). In the assembler still
    `CJMPL <cond>, <label>`: it picks the opcode from the label's offset in the line.
  - UNEXT keeps one opcode: its byte 1 has room, the target is bits 4..0.
- **The shifts by a constant** (flo32's SHI): 64 bits need a 6-bit count, so byte 1
  keeps only 2 bits of the operation, and **two opcodes make two groups**, the shifts
  and the rotates: byte 1 bits 7..6 the operation in the group, bits 5..0 the count,
  0 .. 63. An even / odd pair of opcodes (0x58, 0x59):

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
  - The shifts by a register (LSL2 .. ROR2, LSL3 .. ROR3) take the count from its bits
    5..0 (flo32: 4..0). New: ASL2, ROCL2, ROCR2 and ASL3, ROCL3, ROCR3, so every shift
    is there by a constant and by a register.
- **Constants of 64 bits:** LIT8, LIT16, LIT24 as in flo32, sign-extended to 64 bits; a
  new 4-byte opcode **LITX24 n** shifts 24 more bits in: T = {T[39:0], n}, no flags,
  nothing pushed. LIT8 + LITX24 is any signed 32-bit constant (6 bytes; so
  any address below $8000_0000), LIT16 + LITX24 40 bits (7; so any address), LIT24 + LITX24 48 bits (8), LIT16 + LITX24 + LITX24 all
  64 bits (11). The assembler's `LIT n` picks the shortest. flo32's LITH is dropped.
- **Loads and stores** (flo32's LDR / STR, LDR3 / STR3, the same opcodes): the size
  field's free code 11 is 64 bits, and the signed bit now counts for 32 bits too:

  | size | bits | load, zero-extended | load, sign-extended | store |
  |---|---|---|---|---|
  | 00 | 8 | LDRB | LDRSB | STRB |
  | 01 | 16 | LDRH | LDRSH | STRH |
  | 10 | 32 | LDRW | LDRSW | STRW |
  | 11 | 64 | LDR | | STR |

  (and LDRB3 .. STR3 the same). LDR and STR are the whole register, as in flo32; what
  flo32 reads with LDR in 32 bits (device registers) becomes LDRW. A 32-bit address in
  memory is read with LDRW.
  - LDR3's and STR3's **constant offset** (signed, 8 bits) **counts in units of the
    access size**: 64 bits reach -1024 .. +1016 bytes, 128 local variables below FP. In
    the assembler it is still written in bytes; one that is not a multiple of the size
    is an error. An offset in a register is in bytes.
- **A cell is 8 bytes** (flo32: 4): the pushes and pops, INCWR / DECWR (+8, -8), ENTER's
  n (cells) and the two halves of a Lisp cell (16 bytes).
- **JMPM** (new, 4 bytes: the opcode and a signed 24-bit offset): a jump that counts in
  cache lines of 32 bytes, from the line the JMPM is in, to the start of a line:
  PC = {PC[31:5] + offset, 00000}. It reaches 256 MB back or forth; JMPL stays (any
  byte, 8 MB).
- **JSRM** (new, 4 bytes): the call with JMPM's offset and target; as JSRL it pushes R
  onto the return stack and puts the address of the next instruction into R. The opcode
  is JMPM's - 1, as with JSRL and JMPL. The routine must start a cache line. The
  assembler's `CALL` picks JSRM where JSRL does not reach.
- **New opcode numbers** (all free in flo32):

  | opcode | bytes | instruction |
  |---|---|---|
  | 0x4D | 2 | SCF mask (see Stack caches) |
  | 0x4E, 0x4F | 2 | CJMPL0, CJMPL1 |
  | 0x58 | 2 | LSLI, LSRI, ASLI, ASRI |
  | 0x59 | 2 | ROLI, RORI, ROCLI, ROCRI |
  | 0x5A | 2 | floating point on the stack |
  | 0x5B, 0xB7, 0xF6 | 2, 3, 4 | integer division: DIV, MOD, DIVMOD, ... |
  | 0x9D, 0x9E, 0x9F | 3 | ASL2, ROCL2, ROCR2 |
  | 0xB0 .. 0xB6 | 3 | floating point: FADD2 .. FNARROW2 |
  | 0xC7 | 4 | LITX24 |
  | 0xCA | 4 | JSRM |
  | 0xCB | 4 | JMPM |
  | 0xDD, 0xDE, 0xDF | 4 | ASL3, ROCL3, ROCR3 |
  | 0xF0 .. 0xF5 | 4 | floating point: FADD3 .. FMAX3 |

  flo32's 0x41 (CJMPL), 0x45 (LITH) and 0x47 (SHI) stay undefined, so that old code
  raises exception 1.
- **The address map:** `../computer/address-map.md`.
- Addresses: 1 GB needs 30 bits; physical addresses stay 32 bits, the PC 32 bits,
  **zero-extended** to 64: the upper 32 bits of an address in a register are 0.
- **No second memory.** The optional 32-bit SDRAM from two TANG_SDRAM modules was
  dropped (2026-12-22): the DDR3 is big enough, and the stack caches
  take care of the stacks' speed. So both 40-pin headers are free of memory: the first
  is the expansion header, the second has the Ethernet module and the CH9350 (step 5).

## Stack caches

- One stack cache per stack (data stack PSP, return stack RSP, Lisp stack LSP),
  **4 lines of 32 bytes** each (16 cells of 64 bits), below T, S and R in registers.
  The stacks grow down.
- **Coherence (A):** every load and store asks all five stack caches for its line, side by
  side; if one has it, it reads or writes there. FP-relative locals, PSP/RSP-based LDR/STR
  and pointers to locals in any register are correct without software rules.
- Each is a small write-back cache: a line has its slot by address bits 6..5. Only pushes and
  pops bring lines in, into their pointer's cache. (A window that slides with the pointer was
  planned first; a program sees no difference.) How it works: `../cpu/cpu.md`.
- **Two rules:** a line is in at most one stack cache; a stack's area begins at a multiple
  of 32.
- Lines come from and go to the D-cache; the boot loader's from and to the boot RAM.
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
  next pushes and pops go on without a fill. The first byte is 0x4D.
- DMA and the blitter never access the stacks.
- **Five stack caches:** PSP, RSP, LSP and the interrupts' iPSP, iRSP (flo32's
  interrupt stacks). With I = 1 the interrupt pair is in use; the program's pair stays
  as it is. **No SCF on interrupts or RTI.** All five are always asked, so a
  handler reading the program's stack through memory (the i-names) is correct.
- **A push into a new line does not read it**, and dirty lines with only popped cells are dropped
  without writing.
- **A task switch** (a write to a stack pointer with MOVR, MOV2 ..) needs no SCF: the old stack's
  dirty lines go to the memory by themselves, in free ticks. SCF is for debugging and safety.

## Exceptions, interrupts and the vector table

As in flo32, INTR n and EXC n (n one byte) and every exception and device interrupt
are calls through **a vector table of 256 entries** at VEC. flo64 has **64
exceptions** and **64 interrupts** (flo32: 16 and 16), so the ranges change:

| n | what | flo32 |
|---|---|---|
| 0 | reset: the processor starts here; INTR 0 jumps here too | 0 |
| 1 .. 63 | **exceptions** (EXC n); flo32's numbers kept, new ones added (see below) | 1 .. 15 |
| 64 .. 127 | **device interrupts**: 64 + the interrupt controller's number (0 .. 63, step 5) | 16 .. 31 (32 .. 47 free for more) |
| 128 .. 255 | **system calls** (INTR n from a program) | 48 .. 255 |

- **8 bytes an entry** (flo32: 4); the table is 2 KB. An entry is normally a JMPL (the
  handler at any byte, up to 8 MB away) or a JMPM (at the start of a cache line, up to
  256 MB away), with 4 bytes to spare.
- **VEC is 2 KB aligned** (bits 10..0 always 0), so an entry's address is VEC with 8n
  put into bits 10..0, no adder, as in flo32.
- **The exceptions:**

  | n | exception | |
  |---|---|---|
  | 1 | an undefined opcode | as flo32 |
  | 2 | a misaligned load or store: LDR / STR not at a multiple of 8, LDRW / STRW of 4, LDRH / STRH of 2; CONS with L - 1 not at a multiple of 16 | new (flo32 ignores the low address bits) |
  | 3 | a load or store outside the memory: no DDR3, boot RAM or I/O at the address, or its upper 32 bits are not 0; a store into the boot RAM after the boot; a push or pop in the I/O | new |
  | 4 | CONS with the heap full | as flo32 |
  | 5 | a jump, call or RET to an address outside the memory | new |
  | 6 | an integer division by zero (DIV, MOD, ...) | new |
  | 8 .. 13 | the stack limits of PSP, RSP, LSP (iPSP, iRSP share the numbers of PSP, RSP) | as flo32 |
  | 7 | a store to a device that has no room for it (a UART's full send FIFO): nothing is lost, RTI tries it again | new |
  | 14 | a command to the blitter with its queue full: as 7, nothing is lost | new |
  | 15 | free | |
  | 16 .. 20 | floating point (`../cpu/fpu.md`): NX rounded, UF too small, OF too big, DZ division by 0, NV invalid; each only if enabled in FST | new |
  | 21 .. 63 | free | |

  - All are found before the instruction changes anything. R = the address of the failing
    instruction; for 5 the bad address itself.
  - **Every interrupt and exception** (INTR, EXC, the processor's exceptions, a device's
    interrupt) saves ST in bits 44..32 of the return address; **RTI** ends every handler:
    the flags, E, I and LEVEL as they were. RET keeps the handler's flags (a system call that
    answers in them).
  - **EADDR**, a new special register (read with MOVR): the address that failed, set by 2,
    3, 7 and 14. Its selector is 0x24.
  - 2 is always on. A tagged pointer used with LDR / STR must lose its tag first; CAR,
    CDR, RPLACA and RPLACD make aligned addresses themselves.
  - **A fault while entering an exception** (EXC's push of R with RSP outside the memory
    or misaligned): the processor jumps to entry 0, without a push, with E = 0; all else stays,
    EADDR too.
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
      new piece; simulated against a DDR3 model. *Built and simulated (2026-12-24): `../ddr3/ddr3.md`; with Gowin's
      controller, of which the model shows only the user's side.*
2. **The memory system on DDR3**: the controller in its own clock domain, the cache with
   one burst a line; separate instruction and data caches, kept
   in step by hardware: a store drops its line from the instruction cache, and a fetch
   that misses there looks in the data cache first; a bigger boot block RAM. *Built and simulated
   (2026-12-24): `../cache/cache.md`.*
3. **The processor on the board** (its design: `../cpu/cpu.md`): flo32's five stages at 64 bits, the multiplier in DSP
   slices, a smoke test in the boot block RAM; then raise the clock.
4. **The display, several resolutions**: a mode register and a table of timings
   (640 x 480, 800 x 600, 1024 x 768, 1280 x 720, 1920 x 1080 at 30 Hz), one PLL whose
   dividers the mode sets, the block grid from the mode, line buffers for the
   widest mode, 1 to 8 bits through the palette plus 16- and 32-bit colour, HDMI
   sound's N/CTS for each pixel clock.
5. **The devices**: keyboard (CH9350), Ethernet (LAN8720); the SD card slot; the serial
   port through the BL616 (UART0). Extra devices go on the two PMODs and on the 40-pin
   headers (the first is the expansion header). All 3.3 V; the FPGA pins behind them:
   `../computer/board.md`, "The headers and the PMODs".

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

   **The expansion header** (the first 40-pin header, J9; 38 signal pins, 5 V and ground.
   There is **no 3.3 V** on it: modules that need it take it from a PMOD or a regulator):

   | what | pins | signals |
   |---|---|---|
   | **8 serial ports**, UART1 .. UART8, TX and RX | 16 | TX1 .. TX8, RX1 .. RX8 |
   | **SPI bus 1**, 8 chip selects through a second 74HC138 | 7 | SCK1, MOSI1, MISO1, /CS_EN1, A0_1, A1_1, A2_1 |
   | **I2C bus 1** | 2 | SCL1, SDA1 |
   | **11 interrupt inputs** | 11 | XINT7 .. XINT17 |
   | free | 2 | |
   | | **38** | |

   - The serial ports (`../uart/uart.md`): flo32's UART with its FIFOs, eight times; each port its own
     speed (up to a few Mbaud), TX and RX only. RS-232 needs a level shifter (a
     MAX3232 for two ports), RS-485 a transceiver a port.
   - The interrupt inputs (XINT0 .. XINT17): low-active, the FPGA's pull-ups, so
     open-drain outputs can share one; each set to level or edge, low or high.
   - The pins: `../computer/board.md`, "The headers and the PMODs"; 21 to 36 are the serial ports, 20 and 40 are free.

   **The second 40-pin header** (J10, near the PMODs; the same 38 signal pins, 5 V and ground):

   | what | pins | signals |
   |---|---|---|
   | **Ethernet**, the LAN8720 module (RMII) | 9 | REF_CLK (50 MHz from the module: a clock pin), CRS_DV, RXD0, RXD1, TX_EN, TXD0, TXD1, MDC, MDIO: J10 pins 23 to 30 and 32 (`../net/net.md`) |
   | **keyboard and mouse**, the CH9350 module, its own serial port | 2 | KBD_TX, KBD_RX (the module's TX may swing to 5 V: a divider, as in flo32) |
   | free | 27 | |

   **The interrupt controller: 64 interrupts**, its registers 64 bits wide (a flag and
   an enable bit an interrupt). Lower numbers come first. Interrupt k calls vector
   64 + k (see "Exceptions, interrupts and the vector table"). It is taken when E = 1 and
   64 - k > LEVEL, the urgency of the running handler, which the processor keeps in ST;
   so there is no in-service register and no EOI (flo32 has both).

   | number | interrupt |
   |---|---|
   | 0 | memory error (DDR3); the stack limits are exceptions 8 .. 13 |
   | 1 | video: line and copper |
   | 2, 3 | timers 0, 1: precise ones |
   | 4 | video: frame and sprite collisions |
   | 5 | sound |
   | 6 | Ethernet |
   | 7 | blitter |
   | 8 | keyboard and mouse (CH9350) |
   | 9 | SD card |
   | 10, 11 | SPI bus 0, SPI bus 1 |
   | 12, 13 | I2C bus 0, I2C bus 1 |
   | 14 .. 22 | UART0 .. UART8, one each |
   | 23, 24 | timers 2, 3: slow ones, for example for switching tasks |
   | 25 | the board's buttons |
   | 26 | the MP3 decoder (`../audio/mp3.md`) |
   | 27 | the picture decoder (`../picture/jpeg.md`) |
   | 28 .. 31 | reserved |
   | 32 .. 49 | XINT0 .. XINT17 (32 .. 38 the PMODs, 39 .. 49 the expansion header) |
   | 50 .. 61 | reserved |
   | 62, 63 | software interrupts |

   The order decides who may interrupt whose handler. The video unit has two numbers, as
   a device cannot interrupt its own handler: a long frame handler would hold up the line
   interrupt, which has only the horizontal blank (4 to 6 us).

   **Every serial device has a receive FIFO**, so its handler may come late, and its
   interrupt need not be high in the order:

   | device | receive FIFO | when it is full |
   |---|---|---|
   | UART0 .. UART8 | 64 bytes each, as flo32 (5.5 ms at 115,200 baud, 0.2 ms at 3 Mbaud) | the byte is lost, OVR is set |
   | SPI bus 0, 1, SD card, SPI flash | 16 bytes each | the clock stops until there is room: nothing is lost |
   | I2C bus 0, 1 | 16 bytes each | the same |
   | keyboard and mouse | 8 keyboard reports, as flo32; the mouse's movements are added up | the new report replaces the last one waiting, LOST is set |

   **A UART's receive interrupt** (flo32: at every byte) comes when the FIFO holds **32
   bytes**, or when it holds any and the line has been quiet for **4 characters** (40 bit
   times). The second reason stays until the FIFO is empty, so the handler reads until
   then.

   Its registers: `../cpu/irqc.md`; the interrupt inputs: `../extint/extint.md`.
6. **The software**: the assembler (`computer/asm.py`; a toolchain with a linker later, if it is needed), the boot loader (loads the kernel from the
   SD card or the flash; built and simulated, `../computer/boot.md`), the FORTH kernel at 64-bit cells, app blocks guarded against loading twice.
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
| 2026-12-23 | Video: all layer registers are shadowed and taken every vertical blank, so copper writes to them last one frame. Blitter: clipping does not change STRETCH's scaling. |
| 2026-12-23 | Software interrupts are cleared by writing 1 to IRQ_FLAGS. |
| 2026-12-23 | The second 40-pin header: the LAN8720 (9 pins) and the CH9350 (2 pins, its own serial port); 25 pins free. |
| 2026-12-23 | A cell is 8 bytes everywhere: stacks, INCWR / DECWR, ENTER, Lisp cells of 16 bytes. |
| 2026-12-23 | 64-bit constants: LITX24 (T = {T[39:0], 24 bits}) after a LIT; it replaces LITH. |
| 2026-12-23 | Loads and stores: LDR / STR are 64 bits, LDRW / LDRSW / STRW 32 bits; LDR3's and STR3's constant offsets count in units of the access size. |
| 2026-12-23 | Opcode numbers: SCF 0x4D, CJMPL0/1 0x4E/0x4F, shifts 0x58, rotates 0x59, LITX24 0xC7; new ASL2, ROCL2, ROCR2 (0x9D .. 0x9F) and ASL3, ROCL3, ROCR3 (0xDD .. 0xDF); 0x41, 0x45, 0x47 undefined. |
| 2026-12-23 | Exceptions: 2 misaligned access, 3 load or store outside the memory, 5 jump outside the memory, 6 reserved for division by zero; EADDR holds the failing address; a fault while entering an exception goes to entry 0. |
| 2026-12-23 | JMPM (0xCB): a jump with a 24-bit offset in cache lines, from the current line; JMPL stays. JSRM (0xCA): the call that goes with it. |
| 2026-12-23 | 32-bit addresses are zero-extended to 64 bits, not sign-extended. |
| 2026-12-23 | `cpu/isa.md` written: the whole instruction set at 64 bits. Its open choices were settled the same day (the rows below). |
| 2026-12-23 | The logic operations set V = 0 (flo32: bit 30 of the result), so the signed conditions compare their result with 0. |
| 2026-12-23 | The address registers (PSP, RSP, FP, LSP, iPSP, iRSP, all limits, HLIM, VEC) have 32 bits: a write drops the upper half, a read is zero-extended. |
| 2026-12-23 | A jump to an address in a register (RET, EXEC, RTI, a write to PC) ignores its upper 32 bits. |
| 2026-12-23 | Every interrupt and exception saves ST (flags, E, I) in the return address, from bit 32 up; RTI restores it, for every kind of handler. |
| 2026-12-23 | Lisp tags: low 2 bits 00 a fixnum (62 bits), else 3 bits: 001 cons, 010 object, 011 immediate, 101, 110, 111 free. |
| 2026-12-23 | Nested interrupts: LEVEL in ST (bits 12..6: 64 - k of the running handler, 0 none), saved in the return address (bits 44..32 with the rest of ST) and restored by RTI; no EOI. |
| 2026-12-23 | The address map: boot RAM of 64 KB at 0 (reset), DDR3 from $0001_0000 to $3FFF_FFFF (its first 64 KB lie under the boot RAM), I/O at $7000_0000, the write-through region of 64 MB at $3C00_0000 after reset. |
| 2026-12-23 | All of the boot RAM ($0000 to $FFFF) is read-only after the boot: BOOT_LOCK, set by the boot loader, cleared only by reset; a store there raises exception 3. |
| 2026-12-23 | Code a program writes: the hardware keeps the instruction cache in step with every store; seen from the next jump, call or return on. Not for the blitter's writes or code in a stack cache. |
| 2026-12-23 | The processor checks addresses and stack limits in stage 4 (memory), not in execute; an undo record (old stack pointer, FP, ST) takes back what a failing instruction changed in execute. |
| 2026-12-23 | Stack caches: the window starts at the line of SP + 8; a line is in at most one stack cache; a stack's area begins at a multiple of 32. |
| 2026-12-23 | A fault while entering an exception or interrupt: entry 0, no push, E = 0; the other registers and EADDR stay. |
| 2026-12-23 | CONS raises exception 2 when L - 1 is not a multiple of 16. |
| 2026-12-23 | The processor's starting values (`cpu/cpu.md`): I-cache and D-cache 32 KB each, 2 ways; MUL and SMUL in 3 ticks; 50 MHz, raised later. |
| 2026-12-23 | The order of the interrupts: memory error, video line, timers 0 and 1, video frame, sound, Ethernet, blitter, keyboard, SD card, SPI, I2C, UARTs, timers 2 and 3, buttons; XINTs from 32, software 62, 63. |
| 2026-12-23 | Every serial device has a receive FIFO: UARTs 64 bytes, SPI, SD card, flash and I2C 16 bytes (their clock stops when it is full), the keyboard 8 reports. |
| 2026-12-23 | A UART's receive interrupt: 32 bytes in the FIFO, or any bytes and a pause of 4 characters. |
| 2026-12-23 | `uart/uart.md`: the serial ports' registers; DIV in 1/16 ticks; the board's register CLK_HZ gives the processor's clock. |
| 2026-12-23 | No access to a device waits. A store to a device without room raises exception 7 (EADDR: the register); the store has changed nothing, RTI tries it again. |
| 2026-12-23 | The blitter's full queue has its own exception, 14 (instead of dropping the command and setting OVERRUN). |
| 2026-12-23 | `timer/timer.md`: four timers as flo32's, their flags in a register of their own; TICKS, a 64-bit count of the clock since reset. |
| 2026-12-23 | `computer/board.md`: VERSION, CLK_HZ, the buttons S1 (reset) and S2 as in flo32, two RGB LEDs (WS2812). |
| 2026-12-23 | `spi/spi.md`, `i2c/i2c.md`: one SPI master for both buses, the SD card and the flash, with 16-byte FIFOs both ways and DATA64; I2C with a FIFO of 16 commands, clock stretching and a time-out. |
| 2026-12-23 | `cpu/irqc.md`, `extint/extint.md`: the interrupt controller, with IRQ_ON and IRQ_OFF; the XINTs by level or edge, low or high, with a debounce filter. |
| 2026-12-23 | `keyboard/keyboard.md`: KEYS and MOUSE are 64-bit registers, a report in one read; with the queue full the newest report replaces the last one waiting. |
| 2026-12-23 | `audio/audio.md`: flo32's sound (queue, two banks, tone, volume), banks of 16 KB, any sample rate up to 48,000 with interpolation, a PLL of its own for 48,000 samples a second. |
| 2026-12-23 | `net/net.md`: flo32's MAC with 16 receive and 4 send buffers, frames at offset 2 of the windows (so IP's fields are aligned), the PHY's registers through hardware. |
| 2026-12-23 | `cpu/perf.md`: 21 performance counters of 48 bits, for the ticks, the caches and the stack caches; MAIN leaves out the interrupts' handlers. |
| 2026-12-23 | All descriptions checked against each other. Fixed: the memory error's flag can be cleared; a reset does not load the boot RAM again, so the loader sets its variables itself; the write-through region is not kept in the D-cache; BOOT_LOCK waits for the stack caches' last line. |
| 2026-12-23 | A push or pop with its cell in the I/O raises exception 3. A device's register accessed with a wrong width: a load gives 0, a store does nothing, no side effects. |
| 2026-12-23 | The processor gets an FPU for 64-bit floats, with stages of its own (`cpu/fpu.md`). The floats live in the normal registers and stacks. |
| 2026-12-23 | Float compare: less N, equal Z and C, greater C, unordered (NaN) C and V; the assembler's names FEQ, FNE, FLT (MI), FLE (LS), FGT, FGE, FUN (VS). |
| 2026-12-23 | Floats: always rounded to nearest (even in a tie), only conversions to integers choose; denormals in hardware; the status register FST (0x25) with five flags that stay. |
| 2026-12-23 | Floating-point exceptions 16 .. 20 (NX, UF, OF, DZ, NV), each with an enable in FST, off after reset; precise: the instruction has changed nothing. |
| 2026-12-23 | While the FPU works, other instructions run on; one that needs a pending result waits. With OF, UF or NX enabled the processor holds, so the exceptions stay precise; DZ and NV are seen at the start. |
| 2026-12-23 | Floating-point opcodes: 0x5A (17 operations on the stack), 0xB0 .. 0xB6, 0xF0 .. 0xF5 with multiply-add. The FPU's design is complete. |
| 2026-12-23 | Integer division of 64 by 64 bits (0x5B, 0xB7, 0xF6) in the FPU's divider: unsigned, signed towards 0 (FORTH's `/`, as flo32) and signed down; quotient, remainder or both; b = 0 raises exception 6. DIVS stays for 128 by 64. |
| 2026-12-23 | `cpu/stage3`: ALU, shifter, counters, conditions, flags and multiplier written, simulated against a Python model, and built with Gowin: ALU 77 MHz, multiplier 98 MHz with 12 DSP blocks. The ALU's control wires are made in decode. |
| 2026-12-23 | `cpu/stage3`: forwarding, the stack pointers with their limits and undo, ST and the other registers of execute written and simulated. All of execute's long paths together reach 52.8 MHz. Its registers are read a tick early; reading ST or TMPL takes 1 tick more. |
| 2026-12-23 | `cpu/stage2` (register file, decoder, sequencer), `cpu/stage3/execute.v` and the checks of stage 4 written, connected and simulated with random machine code against a Python model. 11,631 LUTs, 52.2 MHz. |
| 2026-12-23 | A write to PC that calculates (`ADDR PC` ..) takes 1 tick more, for the clock; `MOVR PC, T` does not. CMP3 with a destination outside the register file takes 2 steps. |
| 2026-12-23 | Until the FPU and the divider are built, their opcodes raise exception 1. (Built 2026-12-24.) |
| 2026-12-23 | `cpu/stage1` (fetch with a line store of 16 lines of 32 bytes) and `cpu/cpu.v`, which connects the stages, written and simulated with random machine code: 12,870 LUTs, 52.6 MHz. |
| 2026-12-23 | Code that a program has written is seen from the next jump, call or RET on, also right behind the store: such a RET costs 1 tick more. UNEXT is excepted, as it stays in its line. |
| 2026-12-23 | The stack caches are small write-back caches (slot = address bits 6..5; only pushes and pops bring lines in) and not windows that slide with the pointer: the same for a program, and simpler. After a task switch the old stack's dirty lines go to the memory in free ticks. |
| 2026-12-23 | A load or store to the I/O waits until all older stores and old stack lines are in the memory. The boot RAM takes 2 ticks for stage 4: it has no byte enables, and only the boot loader works there. |
| 2026-12-23 | `cpu/stage4` (stack caches, store buffer, I/O port, boot RAM) and `cpu/bus.v` written and simulated with the whole processor: 18,354 LUTs, 40 block RAMs, 52.6 MHz. |
| 2026-12-24 | UART0, the boot RAM and the processor are a computer (`computer/`), with a test program and a small assembler; simulated, and built with Gowin; not yet on the board. The program is in the bitstream. |
| 2026-12-24 | The computer reaches 50 MHz only in lucky placements (2 of 41). `make board` gives no bitstream below 50 MHz. The pipeline needs a shorter way before the D-cache comes. |
| 2026-12-24 | VERSION is the day of the hardware, in `computer/version.txt`, not the day of the build. |
| 2026-12-24 | The longest ways of the pipeline are shorter, without a tick more for any program: r0 .. r31 in LUT RAM, `predecode.v` and `constants.v`, own flip-flops for the stack caches' tags, `advance` worked out for hit and miss. 4 of 6 placements reach 50 MHz (before: 2 of 41); 52.6 MHz the best. |
| 2026-12-24 | The DDR3 (`ddr3/ddr3.md`): Gowin's own controller, read out of Gowin's folder by the build; pins and settings from Sipeed's example for the Console 138K. One order at a time. The computer's reset does not reach it. A test of the whole 1 GB on its own, `ddr3test`. |
| 2026-12-24 | The I-cache and the D-cache (`cache/cache.md`). A load that hits in the D-cache takes 2 ticks, not the 1 that was planned: the comparison of the tags does not fit into the tick that moves the pipeline. |
| 2026-12-24 | The computer with DDR3 and caches: simulated, and built with 50.4 MHz (1 of 6 placements reaches 50); not yet on the board. |
| 2026-12-24 | The interrupt controller is built (`cpu/irqc.md`), with UART0, the memory's error and the software interrupts. The processor takes no interrupt in the 2 ticks after an access to a device, so none comes that was just served. |
| 2026-12-24 | The computer's test program sleeps in WAIT, and UART0's interrupt sends back what comes in. |
| 2026-12-24 | 50.7 MHz with the interrupt controller: the D-cache's index and decode's next line are worked out on shorter ways, and Gowin is asked for 18.5 ns. |
| 2026-12-24 | The FPU and the divider are built (`cpu/fpu`): six stages of their own, a result after 8 ticks, a new operation every tick; FDIV 43 ticks, whole divisions 10 to 42. |
| 2026-12-24 | FMA3, FMS3, FNMA3 go through execute in two steps, instead of a third read port for r0 .. r31: that keeps the longest ways of the processor as they are. |
| 2026-12-24 | r0 .. r31 have a second copy for the FPU's results, so that a result never waits for a free tick of writeback. |
| 2026-12-24 | With exceptions enabled in FST the FPU tries an operation before it does it: 3 ticks more with only NV or DZ enabled, the whole time with OF, UF or NX. FCMP, FMIN, FMAX, FNEG, FABS take 2 ticks. |
| 2026-12-24 | UF means: the exact result lies below the smallest normal number, and was rounded. |
| 2026-12-24 | With the FPU the computer has a larger area of the chip, 107 rows by 96 columns, and reaches 51.6 MHz; 4 of 6 placements reach 50. |
| 2026-12-24 | The four timers and TICKS are built (`timer/timer.v`), interrupts 2, 3, 23, 24. A write of CTRL or COUNT wins over the event of the same tick. |
| 2026-12-24 | With the timers the bitstream reaches 50.2 MHz, 1 of 6 placements; the timers are not on the slowest ways. |
| 2026-12-24 | The SPI master is built (`spi/spi.v`) for the microSD card and SPI bus 0. BUSY is also 1 while the chip select settles; bytes stored while READ runs go out first; DATA64 takes 10 ticks. |
| 2026-12-24 | The card's pins V15, Y16, AA15, W15 and those of PMOD 1 come from the projects C64Nano and snestang, the card's also from Sipeed's example; the schematic confirms them (2026-12-25). |
| 2026-12-24 | The test program starts the card and reads its block 0 with its CRC. It never writes to the card. |
| 2026-12-24 | With the SD card and SPI bus 0 the bitstream reaches 50.2 MHz, 1 of 6 placements. |
| 2026-12-25 | Nine slow ways shortened (`cpu/cpu.md`, "The ways that were shortened"), without a tick more: 51.3 MHz, 4 of 6 placements reach 50. The stack limits are compared in execute, and a failing one shows in stage 4 as before. |
| 2026-12-25 | The boot loader (`computer/boot.md`): the SD card from block 8, as in flo32, then the serial port, which asks again until a good image came. S2 held passes over the card. Not yet: the flash, the screen, beeps. |
| 2026-12-25 | The image: a header of 8 cells that adds up to 0 (`flo64img`, load, size, entry, sum, 0, 0, check), then the program. The sum is multiplied for each cell, so it notices cells that changed places, and is worked out from the DDR3 after loading. |
| 2026-12-25 | The handover: VEC = load, r1 = where from, r2 = size, BOOT_LOCK set, the stacks at $3BFF_0000 to $3BFF_FFFF, just below the write-through region. An image ends below them. |
| 2026-12-25 | Two bitstreams of the same hardware: `build/flo64.fs` with the boot loader, `build/flo64_test.fs` with the test program (`make PROG=test ..`). |
| 2026-12-25 | The SPI flash is connected (`7000_D000`), on the pins the FPGA loads itself through, freed with `use_mspi_as_gpio`. The boot loader looks there after the card and before the serial port; flo32 looked there first, and a kernel in it hid a newer one on the card. S2 held passes over both. |
| 2026-12-25 | The image's place in the flash is `$60_0000`: the bitstream ends near `$4B_5400`, and the module's flash has 8 MB if it is older than October 2025, else 16 MB. |
| 2026-12-25 | With the SPI flash the bitstream reaches 50.6 MHz in the area it had. |
| 2026-12-25 | The keyboard and the mouse are built (`keyboard/keyboard.v`), interrupt 8, on J10's pins 9 to 12. With them the bitstream reaches 50.8 MHz, 1 of 6 placements; the other five failed by the DDR3 controller's clock. |
| 2026-12-25 | Sipeed's schematic of the Console (V32001C) is read: the pins of the headers and the PMODs are in `computer/board.md`. The headers have 38 signals and 5 V, no 3.3 V. S1 is AA13 and S2 AB13, the other way round than before. |
| 2026-12-25 | The Console has no WS2812. Instead of LED0 and LED1 there is one register LED with one bit, for the green part of the state LED (V13). |
| 2026-12-26 | SPI bus 1 is connected (`7000_9000`, interrupt 11), on J9's pins 13 to 19 beside the ground. The 74HC138 and the devices get 3.3 V from a PMOD, as J9 has none. 51.1 MHz in the area it had. |
| 2026-12-26 | The I2C master is built (`i2c/i2c.v`), twice: bus 0 on PMOD 2's pins 3 and 4, bus 1 on J9's pins 9 and 10; interrupts 12 and 13. A START with SDA held low ends as a NAK; a STOP with SCL held gives up after 25 ms, so every transfer ends with DONE. |
| 2026-12-26 | With the I2C buses the bitstream reaches 51.0 MHz, 2 of 6 placements, in another area. |
| 2026-12-26 | The interrupt inputs are built (`extint/extint.v`): XINT0 on PMOD 1, 1 to 6 on PMOD 2, 7 to 14 on J9's pins 1 to 8, 15 to 17 on its pins 37 to 39. J9's pins 21 to 36 are kept for the serial ports. FILTER counts one common tick of 1 ms, so a change comes after 10 to 11 ms. |
| 2026-12-26 | With the interrupt inputs the bitstream reaches 51.1 MHz, 3 of 6 placements. |
| 2026-12-26 | UART1 to 8 are connected (`uart/uarts.v`), on J9's pins 21 to 36, TXn and RXn across from each other. An access to them takes 4 ticks, as a register on each way keeps them off the processor's slow ways. |
| 2026-12-26 | With UART1 to 8 the bitstream reaches 51.2 MHz, 2 of 6 placements. |
| 2026-12-26 | Proposed, how the video unit is built (`display/video.md`, "How it is built"): one PLL set anew for each mode instead of a clock switch, a second port at the DDR3 controller for the fetch, all registers on the pixel clock; six steps, HDMI alone first. |
| 2026-12-26 | The HDMI output is built with a test picture in all five modes (`display/video.md`, "Step 1"): simulated down to the pins, its bitstream made, not yet on the board. The pixel clocks of 640 x 480, 1280 x 720 and 1920 x 1080 are up to 0.11 % off, so that the PLL's last divider is a whole number. |
| 2026-12-26 | The DDR3 has a second port for the video unit, on the controller's clock (`ddr3/ddr3.md`): many reads on their way at once; the processor gets one order in after 16 of its lines. |
| 2026-12-26 | The text layer is built (`display/video.md`, "Step 2") and in the computer: registers, fonts, palette, interrupts 1 and 4. The registers are on the processor's clock, not the pixel clock, which stands for 20 ms after a new MODE. The text is off after reset, as the DDR3 holds anything until it is written. |
| 2026-12-26 | With the text layer the bitstream reaches 50.4 MHz, 1 of 6 placements. The slowest ways are the processor's. |
| 2026-12-26 | The graphics layer is built (`display/video.md`, "Step 3") and in the computer: six formats, alpha, scrolling, its viewport, the cells' flags GFX and FRONT. GFX_VW from 64 pixels, GFX_VH from 32 lines on. A line behind plain text is not fetched. |
| 2026-12-26 | A load from the store buffer takes 2 ticks, not 1 (`cpu/cpu.md`): the comparison of the addresses was in nearly all of the processor's slowest ways. |
| 2026-12-26 | With the graphics layer the bitstream reaches 50.4 MHz, 1 of 6 placements, after four ways were shortened (`computer/computer.md`, "The speed"). |
| 2026-12-26 | The sprites are built (`display/video.md`, "Step 4") and in the computer: 128, 32 on a line. They are drawn from the front to the back into a line buffer, 4 pixels a tick; the rounding differs a little from "back to front". OVERFLOW also says that a line had too many pixels for its time. SB_COLL gets only the front sprite of a pixel. |
| 2026-12-26 | The video unit's tests run with Verilator, compiled in WSL (`display/verilate.sh`), about 200 times as fast as with Icarus Verilog. |
| 2026-12-26 | With the sprites the bitstream reaches 50.0 MHz, 1 of 6 placements, after two ways at the pixel clock were shortened. The slowest ways are the processor's. 264 of 340 block RAMs are used. |
| 2026-12-26 | The copper is built (`display/video.md`, "Step 5"): on the processor's clock, 2 ticks a command, up to 80 MOVEs in the shortest blank. It writes BACK, the layers' registers and the palette, nothing else. A line keeps the format and the size it was fetched with, so FMT, bases and scrolling may change from line to line. |
| 2026-12-26 | With the copper the bitstream reaches 50.8 MHz, after two of the processor's ways were shortened: the predecoder no longer waits for the choice of an interrupt, and the ALU's late signal has copies. 268 of 340 block RAMs are used. |
| 2026-12-27 | The blitter is built (`display/blitter.md`, "How it is built") and in the computer: ten operations, a queue of 16, interrupt 7, exception 14. It runs on the processor's clock and has a third port at the DDR3 controller. |
| 2026-12-27 | What the blitter's description left open: a command ends at the first line outside its region (ERROR); BUSY includes the commands that wait; bases are multiples of a pixel's size; rows of the destination that lie over each other are undefined in COPY, BLEND and ROP. |
| 2026-12-27 | No simulation is to take longer than 30 minutes. The whole computer and the boot loader now run with Verilator (`computer/computer.md`, "The simulation"): 10 seconds and 1 minute, not 20 to 30 and 10 minutes. |
| 2026-12-27 | With the blitter the bitstream reaches 50.4 MHz, after the shifter, the predecoder and the adder's carry in were kept apart in synthesis (`cpu/cpu.md`). The shifter has half the LUTs now. 51 % of the chip's logic is used. |
| 2026-12-27 | The sound is built (`audio/audio.md`, "How it is built") and in the computer: queue, two banks, tone, volume, any rate, interrupt 5, exception 7 for a full queue. The amplifier's type is not known; the wires carry the sample in both usual formats at once. |
| 2026-12-27 | HDMI carries the sound in all five modes (`display/video.md`, "Step 6"). While the sound's HDMI bit is 0 the signal stays DVI, so that every monitor has a picture. |
| 2026-12-27 | With the sound the bitstream reaches 50.5 MHz; 284 of 340 block RAMs are used. A PLL outside its range (Gowin only warns) no longer gives a bitstream. |
| 2026-12-27 | Ethernet is built (`net/net.md`, "How it is built") and in the computer: 16 receive and 4 send buffers, interrupt 6, exception 7 for full send buffers, MDIO in hardware. The module is on J10, pins 23 to 30 and 32. |
| 2026-12-27 | Ethernet's pins are taken at the falling edge of REF_CLK (flo32: the rising one): so both kinds of LAN8720 modules fit, with their own 50 MHz oscillator or with the clock from the chip. |
| 2026-12-27 | With Ethernet the bitstream reaches 51.0 MHz, after the video fetch's place counter got a second copy; 304 of 340 block RAMs are used. |
| 2026-12-27 | The performance counters are built (`cpu/perf.md`, "How it is built") and in the computer: one adder goes round the 21 counters, instead of 21 adders; about 500 LUTs. |
| 2026-12-27 | No bitstream is built until the board is there. What is added until then is simulated only; its speed is not known. |
| 2026-12-27 | FORTH's dictionary has 32 threads, as in flo32, with its hash: (length + first + last character) mod 32. |
| 2026-12-27 | Proposed: the FORTH kernel (`forth/forth.md`): flo32's, at 64-bit cells; words at lines of 32 bytes, a header cell of 64 bits, calls with JSRM. `DO ... LOOP` stays as in flo32: one that ends on the overflow flag was measured, and loses as soon as the loop uses `I` twice. |
| 2026-12-27 | The kernel's open points are decided: `W@` 32 bits, `H@` 16; the assembler is `asm.py`; 160 x 45 characters, a source block and its shadow block can be shown together; the card's layout is flo32's; a flag (FST's enable bits, `FTRAPS`) decides whether a float error THROWs or gives infinity or NaN; 128 MB dictionary, 576 MB FORTH heap, 255 MB Lisp heap. |
| 2026-12-27 | `asm.py` can assemble the kernel: all instructions, jumps that grow, macros, files, word headers linked into 32 threads. The threads agree with flo32's own table. |
| 2026-12-27 | FORTH's core is built (`forth/forth.md`, "The core, as it is built") and tested on the simulated computer: 262 words, 395 tests, 36 lines typed at the prompt. `NUMBER?` gives the number of cells, 0, 1 or 2; EVALUATE puts the old source back also after a THROW; a return stack underflow goes to QUIT, past any CATCH, as its frame is lost. |
| 2026-12-27 | FORTH's peephole and short colon words are built (`forth/forth.md`, "The peephole, as it is built"): small programs need 4 to 36 % fewer ticks, the compiler 28 % more. The free byte of the header cell, xt - 1, is the word's place in the peephole's table. `INLINE-MAX` stays 15. |
| 2026-12-27 | FORTH's tasks are built (`forth/forth.md`, "The tasks, as they are built"), with timer 0, `MS`, the FORTH heap and exceptions 7 and 14. A change of the task takes 113 ticks. With E = 0 an exception 7 or 14 does no PAUSE, the store is made again. A second task that waits for a key or for room looks again at each turn. |
| 2026-12-27 | FORTH's card and blocks are built (`forth/forth.md`, "The card and the blocks, as they are built"): the card's driver, 16 buffers, `LOAD`, source blocks, `[IF]`, the volume, `RECEIVE` and `INSTALL`, the startup block. `BLOCK` may do a PAUSE; the facility CARD lets one task at a time use it. An error in a block says the block and the line. `blocks.py` refuses an app without the guard against loading it twice. The directories (FILE) come with the word lists. |
| 2026-12-28 | FORTH's screen and keyboard are built (`forth/forth.md`, "The screen and the keyboard, as they are built"): 160 or 80 columns, the text window, `EMIT` to the screen and UART0; the task KEYBOARD makes characters of the USB reports. `KEY?` lets it run when it has something to do. |
| 2026-12-28 | FORTH's word lists and directories are built (`forth/forth.md`, "The word lists and the directories, as they are built"): `VOCABULARY`, the search order, and the vocabulary FILE as source blocks for the range SYSTEM. The layout on the card stays flo32's. `CRC32` is in machine code, as each block needs it. |
| 2026-12-28 | FORTH's assembler is built (`forth/assembler.md`): `CODE`, `[ASM`, all instructions of `cpu/isa.md`, each compared with what `computer/asm.py` makes of it. The words are flo32's; a register is its number + $10000, as the offsets reach further than flo32's $100. |
| 2026-12-28 | FORTH's block editor is built (`forth/editor.md`): `EDIT` always holds a source block and its shadow block, F8 shows one in two halves or both side by side, F10 moves between them; `LIST+`, `EKEY`. Step 7 of `forth/forth.md` is done. |
| 2026-12-28 | FORTH's floats and `PERF` are built (`forth/float.md`): one cell on the parameter stack, reading and printing exact, printed with as few digits as tell the float from its neighbours, functions within 2 units in the last place. `F>S` goes towards 0; `1.5` without an `E` stays a double number. Step 8 of `forth/forth.md` is done. |
| 2026-12-28 | FORTH's graphics are built (`forth/graphics.md`), the first part of step 9. Screens, tiles and the sprites' patterns are all surfaces, drawn with the same words by the blitter; each task has its own canvas; the pixel 0 is transparent in every format. `SHOW` shows flo32's pictures. |
| 2026-12-28 | FORTH's sound is built (`forth/sound.md`): tones, samples, and a ring in memory that an interrupt plays without gaps, in banks of 10.7 ms. `PLAY` takes WAV files (8 or 16 bits, up to 48,000 samples a second) and flo32's own format, also in a task beside the program. After COLD the speaker and HDMI are both chosen. |
| 2026-12-28 | FORTH's mouse is built (`forth/mouse.md`): the keyboard's interrupt follows it, and sprite 0 is the pointer, so it moves also while a program never pauses. In the block editor a click places the cursor or is a function key, and the wheel moves by 3 lines. |
| 2026-12-28 | FORTH's words for the devices are built (`forth/devices.md`): UART1 to 8 with the port's number, SPI, I2C, the timers 1 to 3, the interrupt inputs, the DS3231. One handler serves them all: it counts and wakes the task that waits. |
| 2026-12-28 | FORTH's network is built (`forth/net.md`): ARP, IPv4, ping, UDP and DHCP, new against flo32. The task NETWORK takes the frames and answers; 8 ports at a time. No TCP, no DNS. |
| 2026-12-28 | The flo32's thirteen apps run on the flo64 (`forth/apps.md`): the demo, seven games, chess, two slideshows, the PWM module, Scheme. They share the vocabulary FLO32 (block 1080), flo32's screen in the flo64's graphics; for it the kernel has a third screen, `60-ROWS`, 640 x 480 with 80 x 60 characters. LCARS stays on the flo32 for now. |
| 2026-12-28 | Scheme has 64-bit values (`forth/scheme.md`): fixnums of 62 bits, cells of 16 bytes, two spaces of 127 MB. When the Lisp heap is full, the kernel's exception 4 calls the word in `'HEAP-FULL`, then the CONS runs again; no program writes into the vector table. `out of memory` comes when a collection leaves less than 1/64 of the space free: the last bytes would only cost many more collections. |
| 2026-12-29 | LCARS, flo32's GUI, and its editor LEDIT run on the flo64 (`forth/lcars.md`), at 640 x 480 as before. They use the kernel's graphics, not FLO32. A program that takes the whole screen may be started from its console: LCARS draws itself anew afterwards. LEDIT edits a source block and its shadow block together, as `EDIT`. |
| 2026-12-29 | Ready for the board, without a bitstream: the HDMI serializers leave their reset while the fast clock stands (`display/video.md`, "The start of the serializers"); a test shows that the blitter's wait after an ABORT works (`display/blitter.md`, "Tested"); the first day, step by step (`first-day.md`). |
| 2026-12-29 | `make card` fills a new card in one go, as on the flo32 (`forth/apps.md`). It never builds a bitstream, asks before it overwrites the card, and leaves the flash alone unless `BURN=1`; `KEEP=1` only brings a card up to date. |
| 2026-12-29 | Scheme gets the named `let`, `let*`, `letrec` and `letrec*` as special forms, in a block of their own (5020); the blocks behind it moved by two, to 5044 (`forth/scheme.md`). |
| 2026-12-29 | FORTH's network gets names (DNS), the time (NTP), blocks and the kernel from the PC (TFTP, only while the board waits for them) and a simple TCP: 8 connections, sending waits until all has arrived (`forth/net.md`, `inet.fs`). |
| 2026-12-30 | Scheme gets `do`, `case`, `when` and `unless` as special forms, in a block of their own (5022); the blocks behind it moved by two, to 5046. `do` makes new variables for each round. A special form that lacks a part gives `bad form` and the form, instead of a FORTH error number; superfluous parts are still ignored (`forth/scheme.md`). |
| 2026-12-30 | An MP3 decoder as a device with interrupts (`audio/mp3.md`, being built): MPEG-1 and MPEG-2 Layer III completely in hardware, page `7004_0000`, interrupt 26 with four reasons. Its filters can be used alone, each step by itself. The program brings the bytes; the samples go to the sound or are read. |
| 2026-12-30 | The MP3 decoder's model in whole numbers (`audio/mp3model.c`) is what the hardware must match bit for bit. The filters are built (`audio/mp3filter.v`): the plain formulas with one multiplier, 42,879 ticks for 576 samples. |
| 2026-12-31 | The MP3 decoder's stream part is built (`audio/mp3stream.v`): from the file's bytes to the filters' values, the same as the model's bit for bit. Free format only with frames up to 1,536 bytes, so that the reservoir fits into 2 KB. |
| 2026-12-31 | The MP3 device is built (`audio/mp3.v`), not yet in the computer: registers, 1,024 samples, interrupt 26. ON = 0, CLEAR and a change of FILTER empty everything. A store into the stream takes all its bytes or none (exception 7); so does a GO or a value while the filters work. |
| 2026-12-31 | The MP3 decoder is in the computer: page `7004_0000`, interrupt 26, and the third source of `audio/sound.v`. All sources share RATE. The sum of queue, bank and decoder is held at 17 bits before the line between two samples, so the multiplier stays 18 x 18. The test program plays 4 frames and compares the samples' sum with the model's. Synthesis only so far: some 326 of 340 block RAMs, a new area is to be looked for when the board is there |
| 2026-12-31 | The boot RAM has 16 KB (was 64) and the font RAM 8 fonts (was 16), to leave block RAMs free for a picture decoder (JPEG, perhaps MPEG-1/2; not decided): 40 fewer, about 286 of 340. The boot RAM gives half a line a tick, as 16 KB with whole lines would take 16 block RAMs, not 8; its copies up to `0000_FFFF` are not to be used, the DDR3 still begins at `0001_0000`. Fonts 8 .. 15 are fonts 0 .. 7 with each row twice, made by the hardware, so nothing is lost on the screen |
| 2026-12-31 | A picture decoder as a device (`picture/jpeg.md`): baseline JPEG first, MPEG-1/2 video later with the same parts. Page `7005_0000`, interrupt 27 with four reasons. The program brings the bytes and says where the picture goes once its header is read; the device writes RGB565 or ARGB8888 into the DDR3, on request 2, 4 or 8 times smaller. Progressive JPEG is refused. The model in whole numbers (`picture/jpegmodel.c`) is what the hardware must match bit for bit |
| 2026-12-31 | The picture decoder's transform and pixels are built (`picture/transform.v`, `picture/pixels.v`), the same as the model's bit for bit: 128 ticks a block with 8 multipliers, a pixel a tick, 1 block RAM. The transform takes the values in any order and knows nothing of JPEG, so MPEG-1/2 can use it |
| 2026-12-31 | The picture decoder's stream part is built (`picture/jpegstream.v`), the same as the model's bit for bit, for damaged files too: a value in 3 ticks, 2 block RAMs. The next header is read only when the picture is drawn. A file that ends in a segment is a bad header (the model follows this, too) |
| 2026-12-31 | The picture decoder's device is built (`picture/jpeg.v`), not yet in the computer: registers, 4 KB input, interrupt 27, and the blitter's `blitport.v` as its way to the DDR3. ERROR keeps the last drawn picture's error and the last refused header's apart. 5 block RAMs, 4 % of the logic |
| 2026-12-31 | The picture decoder is in the computer: page `7005_0000`, interrupt 27. It shares the blitter's port of the DDR3 (`ddr3/share.v`), in turns, order by order; `ddr3.v` stays as it is. The test program decodes a small JPEG while the blitter draws; for its bytes the test of the boot RAM shrank from 2 KB to 1 |
| 2026-12-31 | FORTH shows JPEG pictures: `SHOW photo.jpg` (`forth/picture.md`), as large as fits with the decoder's four sizes, in the middle; the blitter helps when an eighth is still too large. The kernel has the words for programs (`JPEG-OPEN` .. `JPEG-CLOSE`), also for several pictures in a file. The decoder belongs to one task at a time; interrupt 27 wakes it. New errors: -281 a kind that is not decoded, -282 a damaged picture; -273 has a text now |
