# flo64: the DDR3

1 GB on the Tang Mega 138K module: two chips of 4 Gbit, 16 bits each, side by side as one bus of 32 bits.
They run at 400 MHz, so 800 Mbit/s a pin and 3.2 GB/s at most. (2026-12-24: simulated and built. **Not yet on
the board.**)

| file | |
|---|---|
| `ddr3.v` | the DDR3 as a memory of lines of 32 bytes, for the caches: a port in step with the computer's clock, and two on the controller's |
| `pll.v` | the 400 MHz from the board's 50 |
| `ip/*.v` | the settings for Gowin's controller |
| `ddr3.cst` | the DDR3's pins, and the places of the PLL and the clock divider |
| `model.v` | for the simulation, in place of Gowin's controller and `pll.v` |
| `ddr3test.v`, `top.v`, `test.cst`, `top.sdc`, `build.tcl` | the test of the DDR3 alone, on the board |
| `share.v` | two devices at the blitter's port |
| `test_tb.v`, `port_tb.v`, `share_tb.v` | the test benches: the test, both ports together, and `share.v` |
| `Makefile` | `make test`, `make board`, `make load` |

## The controller

It is Gowin's "DDR3 Memory Interface", which comes with Gowin EDA (`IDE/ipcore/DDR3`, version 5.9). It calibrates
itself after loading, refreshes the chips and does the orders. Its core is encrypted: Gowin's synthesis can
use it, Icarus Verilog cannot. Nothing of it is copied here: the build reads it out of Gowin's folder
beside `gw_sh`, without the GUI. What belongs to the repository are three small files of settings (`ip`), which
the GUI would write otherwise.

**The settings, the pins, the PLL's numbers and the places come from Sipeed's example** for the Tang Console 138K
(github.com/sipeed/TangMega-138K-example, `ddr_memory`). Its notes say that it was run on a Console 138K with
chip version C, and that every address line up to 1 GB was tested. The example was made with a later Gowin
(1.9.12, controller 6.0) than ours.

| setting | value |
|---|---|
| clock, clocks a tick of the controller | 400 MHz, 4: the controller has 100 MHz (`d_clk`) |
| width, chips | 32 bits, x 16 |
| bank, row, column | 3, 15, 10 bits |
| CL, CWL, burst | 6, 5, 8 |
| tRCD, tRP, tRAS, tRC | 15, 15, 37.5, 55 ns |
| tRFC, tREFI | 260 ns, 7.8 us |
| Rtt, driver | 40 ohms, high |

A burst of 8 on 32 bits is a line of 32 bytes, and one tick of the controller's 256 bits.

## `ddr3.v`

| signal | |
|---|---|
| `sel`, `we`, `addr[29:5]`, `wdata`, `bytes` | an order; it holds until `take` |
| `take` | it is taken, into registers; a write is done with that |
| `rvalid`, `rdata` | the line of a read; `rdata` stays until the next read's |
| `ready` | the controller has calibrated itself; before, `take` waits |
| `error` | with `rvalid`: no line came in 41 us, `rdata` is anything |

- **One order at a time,** in the order they are given. So a read sees every write before it.
- **`bytes`** has a 1 for each byte to be written: the DDR3's own byte masks.
- **The two clocks** are not in step. An order stands still in registers; then one bit turns over, and goes
  through three flip-flops of the other clock. The answer comes back the same way. So no other signal is
  looked at while it changes, and the timing analysis leaves these ways out.
- **A reset of the computer** does not reach the DDR3: what is in it stays, and the controller does not calibrate again. A
  read on its way is forgotten.

A read takes about 23 ticks of 50 MHz with the model (`../cache/cache.md`). How long the real controller takes is not
known yet: the encrypted core does not say, and the model's 16 to 40 ticks of 100 MHz are a guess.

### The video unit's port

It only reads, and it is on the controller's own clock, which goes out as `v_clk`:

| signal | |
|---|---|
| `v_sel`, `v_addr[29:5]` | a line is wanted; they hold until `v_take`, then the next one may be there at once |
| `v_valid`, `v_data` | the lines, in the order they were asked for |

- **Many orders at once:** up to about 40 lines on their way, and an order each tick if the controller takes it.
- **The video unit comes first,** but after 16 of its lines the processor gets one order in, if it waits. In the simulation with the
  video unit reading all the time the processor waited 74 ticks of 50 MHz at most.
- **The lines come back in order** (so the model does it, and Gowin's controller has no other sign). `ddr3.v` counts how many of
  the video unit's lines are on their way before the processor's.
- A read of the processor that gets no line (`error`) is no longer waited for. If its line came later all the same, it would go to the video unit.

### The blitter's port

Also on `v_clk`. It reads and writes (`../display/blitter.md`):

| signal | |
|---|---|
| `b_sel`, `b_we`, `b_addr[29:5]`, `b_wdata`, `b_bytes` | an order; it holds until `b_take`, then the next one may be there at once |
| `b_valid`, with the line in `v_data` | the lines of the reads, in the order they were asked for |
| `busy` | on `clk`: an order of the processor is not with the controller yet, or its line not here |

- **It comes last:** only when neither the video unit nor the processor wants something. A small memory of 64 bits remembers for each
  line on its way whether it is the video unit's or the blitter's.
- **In order:** what the blitter gave before is done before every later order of the other two.
- **Two at the blitter's port:** the blitter and the picture decoder (`../picture/jpeg.md`) share it, through `share.v`. Who has the port keeps it until his order
  is taken; then it is the other's turn, if he waits. The orders pass without a register in between, so the order of things stays as above. Only the blitter reads.
- A port that nobody uses must have its `sel` at 0: left open it stops everything in the simulation.

## The test on the board

`make board`, `make load`, and the serial port at 115,200 baud:

    flo64 DDR3 test: calibrated
    wrong lines 00000000  pins 00000000  good
    wrong lines 00000000  pins 00000000  good

It writes all 33,554,432 lines with a value made from the address, reads them all, and says how many were wrong;
then again with every bit turned round, for ever. About half a minute a round. Between writing
and reading it tests the byte masks in the first 32 lines. S1 begins again.

| what it shows | what it says |
|---|---|
| nothing | the DDR3 does not calibrate; or the serial port (try `../hello`) |
| `FAILED`, a few bits in `pins` | a data pin: bit n is `ddr_dq[n]` |
| `FAILED`, all bits in `pins` | an address line, the clock, or lines that do not come |

## Tested

`make test`: the test on `ddr3.v` and the model, with 256 lines: good rounds, a reset in the middle of a read, a bit that
is wrong and two reads that are lost; both are found. The model takes an order only in some ticks,
answers after 16 to 40, now and then 80, and complains about an order at the wrong time. **What it cannot say:** whether
Gowin's controller behaves as the model does. In Sipeed's example `cmd_en` and
`wr_data_en` are 1 one tick after both ready were seen; in the usual reading of such a port an order counts in a tick in which enable and
ready are both 1. Gowin's user guide was not at hand. `ddr3.v` gives an order only in a tick with ready, which fits both.

`port_tb.v` (also in `make -j3 test`): both ports at once, 65,000 lines for the video unit and 3,000 reads and writes of the processor: each gets
its own lines, in order. The blitter's port is tested by `../display/blitter_tb.v`, with the other two at the same time.
