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

- The processor's registers, ALU and its port to the cache are 64 bits wide.
- The cache's lines are 32 bytes: one DDR3 burst of 8 on the 32-bit bus fills or writes
  one line.
- Addresses: 1 GB needs 30 bits; physical addresses stay 32 bits, the PC 32 bits,
  sign-extended to 64.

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
   widest mode, 8-bit palette plus 16- and 32-bit colour, HDMI sound's N/CTS for each
   pixel clock.
5. **The devices**: keyboard (CH9350), Ethernet (LAN8720), the RTC on the PMODs or the
   40-pin headers; the SD card slot; the serial port through the BL616.
6. **The software**: the toolchain for flo64, the boot loader (loads the kernel from the
   SD card), the FORTH kernel at 64-bit cells, app blocks guarded against loading twice.
7. **Then the extras**: a bigger blitter, more sprites, a branch predictor.

## Decisions

| date | what |
|------|------|
| 2026-12-21 | Fresh start in `flo64`; the Tang Nano 20K attempt is kept in `../flo64_old`. |
| 2026-12-21 | Toolchain: trying Gowin EDA 1.9.11.03 Education, from MINGW64 with `gw_sh`; the first test is `hello` (step 1.3 before 1.1, since the serial port's pins are known). Chip version assumed C. |
| 2026-12-21 | The board is ordered; until it comes, builds only (no loading). |
| 2026-12-21 | git keeps each folder's `Makefile`, never `Makefile.txt` (ignored). |
| 2026-12-21 | `hello` builds with `gw_sh` for GW5AST-138C (`set_device -name GW5AST-138C GW5AST-LV138PG484AC1/I0`): the toolchain works. |
| | Display modes and colour depths: open. |
