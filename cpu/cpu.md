# flo64: the processor

How the processor does what `isa.md` says (2026-12-23). Built so far: all five stages, but
without the I-cache and the D-cache, connected in `cpu.v` ("What is built", at the end). Sizes and speeds are measured only there. It is flo32's processor
(`../../flo32/cpu/cpu.md`) at 64 bits; this file says what is kept and what changes.

## The pipeline

| stage | folder | does | state it holds |
|---|---|---|---|
| 1 fetch | `stage1` | hands decode one instruction a tick | PC, the line store |
| 2 decode | `stage2` | the operands and the control word; the steps of long instructions | r0 .. r31, T, S, R, L |
| 3 execute | `stage3` | forwarding, ALU, shifter, conditions, addresses, stack pointers | the registers outside the register file |
| 4 memory | `stage4` | **the checks**, stack caches, D-cache, I/O | stack caches, store buffer, EADDR |
| 5 writeback | `stage5` | writes the register file | |

As flo32: five stages, one instruction a tick at best, a jump decided in execute costs 2
ticks and one decided in decode 1. The names of the signals (`f_*`, `d_*`, `x_*`, `m_*`,
`w_*`) stay.

**The big change is in stage 4:** every fault of an address or a stack limit shows there, no longer in
execute. (The stack limits are compared in execute, from registers that are there early, and their answer goes into a register:
since 2026-12-24.)

### Why the checks are in stage 4

flo32 forwards, adds, compares with the limits and enables the registers in one tick: its
slowest path (17 to 19 ns, at 32 bits). flo64 would add to it: 64-bit adders, and
exceptions 2 and 3, which need the finished address.

So execute only makes the address and puts it into a register (`x_addr`). Stage 4 checks
it at the start of its tick. When a check fails (`fault`), in that same tick:

1. the instruction writes nothing: no store, no register, no stack cache change;
2. the instruction behind it, in execute, is thrown away, and those in decode and fetch;
3. execute takes back what the failing instruction has changed there (**the undo record**);
4. fetch goes back to the failing instruction and puts `EXC n` in its place.

So the instruction has changed nothing, as `isa.md` demands.

**The undo record** goes with an instruction into stage 4: the old values of PSP
and RSP (of the bank in use), LSP, FP and ST (13 bits). Nothing more is needed: an
instruction that uses the memory changes no other register of execute, and the register
file is written only in stage 5.

A redirect from stage 4 wins over execute's, execute's over decode's (the older
instruction first). I/O is accessed only after the check.

## Stage 1: fetch

- **The line store**, flo32's: 16 lines, now of 32 bytes (512 bytes in LUT RAM), direct
  mapped, slot = PC[8:5]. It gives the instruction in the tick of the PC, so a loop, a
  call and its return cost only the jump.
- **It reads the next line ahead**, one line at a time. A read that has begun is always
  finished: a jump to a line that is not there may have to wait for it first.
- **Behind it the I-cache** (see The caches), where flo32 had the shared cache. A jump to a
  line that is only there loses 2 ticks, as the I-cache answers in the tick in which it is
  asked; `next_line` tells it a tick earlier which line that will be.
- **The end of the line** (the line rule): bytes past it read as 0, the PC goes on at the
  next line.
- **UNEXT** is taken in fetch as a jump, so it costs only its own tick; its end costs 2 more.
- **RET** takes the PC to R[31:0] in fetch when no older instruction still writes R (then it
  costs 1 tick); else execute does it (3). **SKIP** takes the PC to the next line.
- **Exception 5:** code may be only below `$4000_0000` (boot RAM, DDR3), so the test is
  PC[31:30] != 00. Then fetch reads nothing and hands decode `EXC 5` with that PC. It does not
  read ahead past the end of the memory either.
- **Injection:** an `INTR 64 + k` for a device or an `EXC n` goes to decode in place of the
  next instruction, as in flo32. An exception goes before an interrupt.
- **Code that a program writes:** a store in stage 4 drops its line from the line store and
  from the I-cache; a fill of that line under way is thrown away and read again. In the first
  tick of the store in stage 4 fetch takes nothing from that line. So a call or jump right
  behind a store runs the new code. A RET that fetch takes would be a tick too early: right
  behind a store it costs 1 tick more. UNEXT does not wait (`isa.md`).

## Stage 2: decode

- **Register file:** r0 .. r31 in LUT RAM, two copies for the two read ports; T, S, R, L in flip-flops. Two write ports: W for any register, W2 for
  T, S, R, L. The selectors are worked out a tick early; so is which register of
  execute an instruction reads, and which kind of constant it has. `predecode.v` does it in fetch's
  tick. It does not look whether an instruction is a right one: a wrong one does nothing, whatever
  its operands are. The next step of a long instruction has a few lines of its own in `decode.v`.
- **The control word** (`control.vh`) says what execute does. The decoder and execute use
  the same list of its fields.
- **At most one operand outside the register file:** it is always the ALU's b. When it is
  the first one, the decoder swaps the two, and SUB becomes RSB.
- **An undefined opcode** goes on as a NOP, and fetch puts `EXC 1` at its place.
- **Constants** are made here (`constants.v`): LIT8 .. LIT24, LITX24 ({T[39:0], n}: T is an operand, so
  execute joins them), LDR3's and STR3's k * size, ENTER's 8n, the targets of jumps.
- **JSRM, JMPM:** target line = PC[31:5] + offset, in decode like the other calls and jumps
  (1 tick).
- **The jump adder** has 32 bits. The PC as an operand is zero-extended.
- **Steps**, by the sequencer; nothing comes between them:

| instruction | steps | |
|---|---|---|
| ROT, DROT | 2 | the load and store use the same cell |
| LPUSH, LPOP | 2 | one stack each |
| ABS, MIN2 .. MAXU3 | 2 | compare, then select |
| CMP3 into a register outside the register file | 2 | compare, then write the flags there |
| CONS | 4 | check; store S; store T, T = L; pop S, L = L + 16 |
| all others | 1 | MUL and SMUL hold execute (below) |

  **Step 0 brings all addresses to stage 4 for the check**, so no later step can fail.
  No instruction needs more than two: `x_addr`, and `x_addr2` for LPUSH, LPOP and CONS (the
  other stack's cell). ROT and DROT store into the cell they load, so step 0 checks it as a
  store too. For CONS stage 4 checks L - 1 and PSP + 8.

## Stage 3: execute

- **Forwarding** as flo32: an operand comes from stage 4's register, from writeback or from
  the register file; which one is decided a tick early. A value loaded from memory can be
  used one instruction later without waiting; the next instruction waits 1 tick.
  An instruction that goes on must do the writes it has announced, so NEXT2 at its end
  writes its counter's 0 again.
- **ALU:** adder, logic, compare: 64 bits. V = 0 for the logic operations. TADD, TSUB,
  TTAG, CSUB, DIVS, MULS use the same adder.
- **Shifter:** a funnel of 6 stages (flo32 used the multiplier: LUTs were scarce there). It
  does all 8 kinds, by 1, by a constant and by a register. The rotates with carry:

      ROCL n:   v << n  |  C << (n - 1)   |  v >> (65 - n)      (n = 0: v)
      ROCR n:   v >> n  |  C << (64 - n)  |  v << (65 - n)

- **MUL, SMUL** hold execute for **3 ticks**: six products of 27 x 36 bits, the sums of
  three, the whole sum, with registers between them. They take 12 of the 298 DSP blocks.
- **The ALU's control wires** are made in decode (`aluctl`) and come from a register, so no
  decoding is on execute's long paths.
- **CLZ, PCNT:** one tick; two if they are the slowest path.
- **The registers outside the register file:** PSP, RSP, FP, LSP, iPSP, iRSP, the limits,
  HLIM, VEC (32 bits each), TMPL, TMPH (64), ST, and the internal TMP (64). A write
  drops the upper half; the flags come from the 64-bit result before.
- **Reading one of them** as an operand: the value is chosen a tick early, as the instruction
  comes from decode, with a write of the instruction before passed on (`sread.v`). So no
  large multiplexer is in front of the ALU. **Reading ST or TMPL takes 1 tick more** (MOVR T,
  ST; MOVR T, TMPL; PUSHF), as these two are written from the very end of the ALU.
- **The stack pointers** have their own small adder: +8, -8, or ENTER's size. A push or a
  pop does not use the ALU's.
- **ST** holds C Z N V, E, I, LEVEL. INTR and EXC write R = {19 zeros, ST, address}; RTI
  takes all of ST from R and jumps from execute.
- **A write to PC** by an instruction that calculates (`ADDR PC`, `ADD3 PC, ..`) takes 1
  tick more than a jump: the way through the adder and on into fetch is too long for one.
  A move into PC (`MOVR PC, T`) does not, unless it comes from outside the register file.
- **A device's interrupt:** the controller gives k, already compared with LEVEL
  (64 - k > LEVEL), from registers. Execute takes the INTR only if E = 1 and the device
  still asks; else it jumps back and nothing has happened.

## The floating-point stages

Beside stages 4 and 5; what they calculate is in `fpu.md`.

    execute --+-- 4 memory -- 5 writeback
              +-- F1 unpack, multiply -- F2 products added, c placed -- F3 a * b + c
              |      -- F4 leading zeros -- F5 shifted -- F6 rounded -- write
              +-- the divider: FDIV, FSQRT, DIV, MOD, one at a time (a float's quotient goes on into F2)

They take a new operation every tick, and none ever stops in them. The multiplier is the FPU's own, not MUL's, so both can
work at once. Every operation is one a * b + c, exact until F6 rounds it: FADD is a * 1 + b, FMUL a * b + 0, the
conversions only a c.

**Nothing of the FPU is on execute's long ways:** its operands go into registers first, and its results come out of one.

**Other instructions run on:**

- Each register of the register file has a **pending** bit. It is set when an operation goes
  into the FPU, for its destination, and cleared when the result is there.
- **An instruction that reads or writes a pending register waits** in execute; no other does.
  So results may come in any order, and none overwrites a newer one. The result goes to execute and to the register file in the
  same tick.
- **Writing the result:** T, S, R and L have a write port for it. r0 .. r31 (LUT RAM, one write port) have a second copy for the
  FPU's results, and a bit for each register that says which copy is the newer one. So a result never waits.
- **FMA3 and its relatives** go through execute in two steps: the first takes dst along as c. A third read port with its own forwarding
  would have made the longest ways of the processor longer.
- **The divider** makes 2 bits of the result a tick: 28 ticks for FDIV and FSQRT, with everything 43 and 41. For
  whole numbers it skips the leading zeros of the dividend: 10 to 42 ticks. Exception 6 is seen in
  execute, before it starts. DIVMOD writes S, then T. A second division waits for it.
- **An interrupt** does not wait for the FPU, but for R if R is pending, as it pushes R; and
  if an instruction already waits in execute for a result, that one goes first (43 ticks for a division, twice that if a second one waits for the first). The
  results come in while the handler runs; an instruction there that needs such a register
  waits as any other.
- **Reading or writing FST** waits until the FPU is empty.
- **An operation goes into the FPU only when execute passes it on.** So when an older
  instruction in stage 4 fails, it has not begun yet. If its own pop fails (FADD), that shows in its first tick in the FPU,
  which then drops it.
- Compare, minimum, maximum, negate and absolute value are done in execute, in 2 ticks.

**The exceptions stay precise:** if any is enabled in FST, execute first sends the operation as a **trial**, which writes nothing, and
holds. If its flags hit an enable, the instruction does nothing and fetch puts `EXC n` in its place; else the operation begins again,
now for good. NV and DZ are seen in F1, so with only these enabled a trial takes 3 ticks; with OF, UF or NX the whole time.

## Stage 4: memory

### The checks

In this order; the first that fails counts:

| check | exception |
|---|---|
| a push, pop, ENTER or LEAVE past an enabled limit | 8 .. 13 |
| CONS: L > HLIM | 4 |
| the address is not a multiple of the size (CONS: L - 1 not a multiple of 16) | 2 |
| the address has nothing behind it, a store into the locked boot RAM, a push or pop in the I/O | 3 |

The last one is short, thanks to the address map (`../computer/address-map.md`); a is the
64-bit address:

    good = a[63:32] = 0  and  ( a[31:30] = 00                  boot RAM, DDR3
                                or a[31:21] = 0111_0000_000     I/O, 7000_0000 .. 701F_FFFF,
                                   and not a push or pop )      but no stack
    and not ( store and a[31:16] = 0 and BOOT_LOCK )

Exceptions 2 and 3 write the address into EADDR, as do 7 and 14 (The store buffer, below).

**A fault of an INTR or EXC itself** (its push of R fails): the jump goes to entry 0
instead, the undo as always, and E = 0, so no device comes in there. EADDR keeps the
first fault's address.

### Where an access goes

1. a **stack cache** that has the line: its data in the same tick (never for an address in
   the I/O);
2. else the **store buffer**, if it has all the bytes: 2 ticks;
3. else a load asks the **D-cache** on its **short way** (`q_*`), which has begun to look while the load was in execute: 2
   ticks if the line is there;
4. else **boot RAM**, the **D-cache** or the **I/O**, by the address.

### The stack caches

Five, 4 lines of 32 bytes each: 80 cells, in LUT RAM. A push or a pop whose line is there takes
1 tick and holds nothing; so does a push that begins a new line.

They are small ordinary write-back caches. (Until 2026-12-23 a window that slides with the stack
pointer was planned. The caches do the same for a program, and a change of a pointer has no
work to do but for a task switch.)

- **The slot is chosen by the address:** bits 6..5. Four lines in a row always have four
  different slots. A slot has its line's address (bits 31..7) and three bits: valid, dirty, old.
- **Every load and store asks all five** for the line, with five comparisons side by side. While
  they compare, each cache already reads its cell; the one that has the line gives it.
- **Only a push or pop brings a line in** (ENTER and LEAVE have one each), into the cache of
  its pointer, and only if none of the five has it. So a line is in at most one stack cache.
  A load or store elsewhere in a stack, such as a local whose line is not there, goes to the
  store buffer and the memory like any other.
- **A push into the highest cell of a line** that nobody has does not read the line: the rest of
  it is below the stack. Every other push or pop that lacks its line reads it.
- **The spill buffer**, one line: a dirty line whose slot is needed goes into it in one tick, and
  from there to the memory when that is free. Stage 4 waits only when a second line must go
  before the first is gone.
- **A dirty line below the one of the push or pop** holds only popped cells: it is dropped, not
  written.
- **A stack's area begins at a multiple of 32**, as a push into a new line does not read it, so
  nothing else may be in it, nor may two stacks overlap. The assembler and `TASK` must see to it. (The upper end may be
  anywhere at a multiple of 8.)

**What a write to a stack pointer does:**

| the write | the lines of its cache |
|---|---|
| push, pop, ENTER, LEAVE, ADDI2, INCR, DECR, INCWR, DECWR | nothing: they are the same stack's |
| any other (MOVR, MOV2, ADDR, ...): a task switch | clean ones are dropped; dirty ones are **old**: they go to the memory in ticks in which stage 4 has no access of its own, and are never dropped |

An old line can still be read and written until it is gone. SCF writes the dirty lines of its
caches the same way, but they stay, clean, and SCF waits for it.

### The store buffer

One cell, as flo32, with a bit for each byte. A store does not wait for the memory: the buffer
takes it, if it is empty; if not, the store waits. The buffer and the spill buffer are written in
the order in which they were filled. A load whose bytes are all in the store buffer takes them
from there; any other load, and a line for a stack cache, waits until both are written.

**A load or store to the I/O** waits until everything older is in the memory: the store buffer, the
spill buffer and the old lines. BOOT_LOCK needs that. It is then done before the next instruction.

**Code:** fetch asks for no line while a store is on its way to the memory (`hold_code`), so it
never reads one that is about to change.

**The width:** an access to the I/O carries its size. A device ignores a store of a size that
is not the register's and answers such a load with 0 (`isa.md`).

**Exceptions 7 and 14:** a device answers a store with `io_ready`, and with `io_full` if it
has no room and has not taken it. Stage 4 has held the store and everything behind it
until then, so this is a fault like those of the checks: the undo, then EXC 7 at the
store, or EXC 14 if it was the blitter's page. The answer comes in a few ticks, always: no
device may hold `io_ready` back for something outside the FPGA.

## The caches

| | I-cache | D-cache |
|---|---|---|
| size | 32 KB | 32 KB |
| ways | 2 | 2 |
| line | 32 bytes | 32 bytes |
| writes | none | write-back; the write-through region is not kept (below) |
| data | 16 block RAMs | 16 block RAMs |

They are built (`../cache/cache.md`), and so is the DDR3 behind them (`../ddr3/ddr3.md`).

- **A D-cache hit takes 2 ticks,** as in flo32; 1 was planned. The block RAMs take their address at the end of
  execute: only bits 13..5 of the sum are needed, so the short end of the adder. The tags
  are compared in the first tick of stage 4, with the full address from its register, and the answer goes
  into a register. Without that the comparison would come into the tick that decides whether the pipeline
  moves, which is full. The stacks do not lose by it: their cells are in the stack caches, 1 tick.
- **Stores** wait in the store buffer, and the D-cache takes one in 4 ticks. A program feels it only when stores
  follow each other more closely.
- **No byte enables:** flo32 found them unreliable on the board with the open tools. A
  store of less than a cell reads the cell with the tag and writes the whole cell back.
- **A miss** reads one line, one DDR3 burst of 8, about 23 ticks on the model. A dirty line goes out after that.
- **The write-through region** (`../computer/address-map.md`) is not kept in the D-cache, but
  for the line read last, as the blitter writes there too (`../display/blitter.md`); a load or store of a device
  forgets that one. Stores go to the write-combining buffer; a load of a line that still waits there sees the newest
  bytes.
- **The I-cache asks the D-cache first** when it lacks a line, as the newest code may be
  only there; stage 4 goes before it.
- **Store snoop:** the I-cache's tags have a second read port; a store drops its line.
- The boot RAM is not cached: 16 KB, 8 block RAMs, 2 ports (fetch's lines; stage 4). Each port gives half a line a tick
  (since 2026-12-31; before, 64 KB in 32 block RAMs gave a whole line). So a line of code and a load take 3 ticks there. A store takes 2: of a line
  both halves are written one after the other; of a cell, it is read and written back whole.

Together 38 block RAMs with the tags (place and route counts the 32 with the data twice, as they are 32 bits wide: 70 of the 340).

## Ticks

What an instruction costs when its code and data are in the caches:

| | flo32 | flo64 |
|---|---|---|
| most instructions | 1 | 1 |
| a push or pop | 2, a store 1 | 1 |
| a load (LDR ..); of a cell in a stack cache | 2 | 2; 1 |
| using a loaded value at once | + 1 | + 1 |
| ROT, DROT, LPUSH, LPOP, ABS, MIN .. | 2 and the memory | 2 |
| CONS | 4 and the memory | 4 |
| MUL, SMUL | 1 | 3 |
| CBR, CJMPL, NEXT2, NEXT3 not taken; taken | 1; 3 | 1; 3 |
| calls and jumps (JSR, JMP ..) | 2 | 2 |
| RET; less than 2 instructions after the last write of R | 1 .. 3 | 1 (right behind a store 2); 3 |
| MOVR PC, MOV2 PC; ADDR PC and others that calculate PC | 3 | 3; 4 |
| UNEXT, going on; at its end | 1; 3 | 1; 3 |

**What is left to gain:** `ADD ADD` waits 1 tick, as the second needs the S that the first
one loads. A register with the cell at PSP + 8 (the third of the stack) would save it.
Later, once the processor runs and the counters (`perf.md`) show what it brings.

## Clocks

The processor starts at the board's **50 MHz**, without a PLL. Then it is
raised as far as it routes. The DDR3 controller has its own clock of 100 MHz; what lies between them
is in `../ddr3/ddr3.md`.

## The order of building

Each part gets a test bench, run once when it is new.

1. `stage3`: ALU, shifter, flags, conditions, multiplier, forwarding, the stack
   pointers and the other registers of execute (done, below).
2. `stage2`: register file, decoder, sequencer; with it `stage3/execute.v`, which connects
   execute's parts, and `stage4/check.v` (done, below).
3. `stage1`: fetch with the line store, and `cpu.v`, which connects the stages (done, below).
4. `stage4`: the stack caches, the store buffer; the boot RAM (done, below).
5. The whole processor on random machine code against a reference that runs one
   instruction at a time, with faults and interrupts at random places (done, with 3 and 4).
6. On the board: the boot RAM, the serial port and a smoke test (built and simulated,
   `../computer/computer.md`; not yet run on the board).
7. The I-cache and D-cache, with the DDR3 (built and simulated, `../cache/cache.md`; not yet run on the board).
8. The interrupt controller (`irqc.md`; the same).
9. The FPU and the divider (`fpu.md`; the same).

## What is built

**The FPU and the divider** (2026-12-24): `fpu/fpu.v`, `fpu/divide.v`. About 9,000 LUTs, 1,800 registers and 8 DSP blocks more in the
computer, the second copy of r0 .. r31 included. No other instruction takes a tick more. Tested alone (`fpu.md`, "Tested"), and in the processor:

- `code.py` has their 17 opcodes, FST with random enables, and blocks with floats and whole numbers close behind each other;
  `check_trace.py` does them with `fp_model.py` and compares every result, FST, and exceptions 6 and 16 .. 20: 359,000 instructions in 10
  runs, 13,500 results of the FPU, without a difference.
- It found one mistake: a wrong instruction that names a register outside the file waited for ever for a result.
- `ticks_tb.v` measures the ticks.
- 30 mistakes put in on purpose: 28 are found at once. One changes nothing (a shift by 163 instead of 164: both only
  leave a 1 far below). One was missed: c just above half of the last bit of a product with a denormal;
  the test now has such numbers, and finds it.

**The caches and the DDR3** (2026-12-24): `../cache` and `../ddr3`, with their own descriptions and tests. In the processor only
the short way for loads is new (`q_index`, `q_addr`, `q_hit`, `q_cell`), and `snoop`; `next_line` now always says what
`line_addr` will be. `cpu_tb.v` answers half of the loads on the short way, and checks that `q_index` and `next_line` came
right a tick earlier: 228,000 instructions in 6 runs, without a difference. `ticks_tb.v` gives the same numbers as before.

**`stage4`, `bus.v`** (2026-12-23): `memaccess.v` with the store buffer, the data port and the
port to the I/O, `stackcache.v` with the five stack caches and the spill buffer, and `bootram.v`.
`bus.v` sends lines of code and data to the boot RAM or to where the I-cache and D-cache will be.
Nothing has run on the board yet. The tests are in `stage1`, as they need the whole processor:

- `cpu_tb.v` now has a memory behind the data port, which answers after 1 to 12 ticks, and
  devices that answer at random, sometimes with "no room". Half of the random code uses the stacks
  hard: deep pushes and pops, frames, changes from stack to stack, loads and stores into them.
  About 500,000 instructions in 14 runs, without a difference to `isa.md` in Python, which also
  checks that a dropped line held only popped cells. In some of the runs BOOT_LOCK is 0.
- The check itself had a gap: LPUSH and LPOP push on one stack and pop from another. If the two
  overlap in a line that the push takes without reading, what they pop is undefined. It expected the
  memory's cell.
- `ticks_tb.v` measures pushes, pops, loads and stores too, and runs from the real boot RAM: a
  stack 100 cells deep, and code written and then run. `../stage4/bootram_tb.v` tests the
  boot RAM alone, 40,000 accesses.
- The test found one mistake that would have stopped the processor for good: a load from a device
  waited for the old lines of the stack caches, and these waited for the load.
- 38 mistakes put in on purpose: 28 are found. Of the other 10, five only make it slower or write
  a line once more than needed (popped lines written, not dropped; ADDI2 taken for a task switch),
  and five take away a second safety: the first is still there (such as `hold_code` in the
  tick of the store itself, where fetch already throws the line away). `cpu_tb.v` checks one of
  these reasons, that the store buffer and the spill buffer never both wait to begin.

`make timing`, now with the boot RAM: 18,354 LUTs and 480 of LUT RAM (16 % of the chip, with the
test around them), 12 DSP blocks, 40 block RAMs, and **52.6 MHz** at the slow corner, with nothing to
spare. The first version reached 36.8 MHz. What helped: all five caches read and align their value
while the tags are compared, and the tags have a port of their own for the line that goes
away. Only one placement was tried, and it was a lucky one: the same logic in the computer, with the
board's pins, came to 37 to 47 MHz. So the stack caches were changed once more (2026-12-24):

- The spill buffer reads the lines from a copy of their LUT RAM (320 more), so that the way to a loaded
  value has no multiplexer in its address.
- `x_slots`: bits 6..5 of the address in six registers, one for each cache and one for the tags,
  not one register with 1,120 loads.
- `sp_line` takes a line whenever it is empty; whether that counts comes later.

**The ways that were shortened** (2026-12-24), as only 2 of 41 placements of the computer reached 50 MHz. No
program needs a tick more: `ticks_tb.v` gives the same numbers, and the computer's test program
takes the same 107,064 ticks.

- r0 .. r31 moved from block RAM to LUT RAM. Block RAM needs its address a tick early, so the PC's
  way through a decoder, and `advance`, had to reach it. Now they end at flip-flops.
- `predecode.v` instead of a second whole decoder in fetch's tick, without the checks for wrong instructions,
  and `constants.v`: one choice by a kind that is known, not the decoder's whole case.
- The stack caches' tags are read with flip-flops of their own, two for each cache. Before, one
  had 116 loads, and its wire alone took 3 ns.
- `advance` is worked out for a hit and for a miss, and the late hit only picks one: 2 LUTs instead of 5.
- `line_addr` in fetch does not wait for `redirect`.

The computer is smaller too: 16,919 LUTs instead of 18,505, and 32 block RAMs instead of 40.

Tried and taken back: 32 predecoders at the bytes of each line that comes in, with their answers in the line
store. They cost 16,500 LUTs, almost as many as the whole computer has.

Tested: the predecoder and the constants against `decoder.v`, 768,000 instructions over all 256 opcodes
(`predecode_tb.v`, in `make test` of `stage2`), and in every tick of the other simulations; random machine code in 14
runs of the whole processor and 4 of decode and execute, without a difference.

**Two more,** with the interrupt controller (2026-12-24), again without a tick more (the computer's test program takes 290,282 before and
after):

- The D-cache's index has a 14-bit adder of its own in execute; before, it came out of the whole ALU. A load's address is always a plain sum.
- Fetch hands decode the number of the next line (`f_after`), which it has worked out anyway. Before, decode counted it up again for
  the return address and the PC as an operand.

Tried and taken back, as the computer got slower (39 to 49.7 MHz): the ALU's sum, the shifts and the comparison of CSUB brought to the
end of the result's choice one by one; four copies of `fault`.

**Nine more** (2026-12-24, after the timers and SPI), again without a tick more (459,795 ticks for the computer's test program, before
and after):

- **The FPU's sum** (stage F3) had 164 bits. But a * b ends at bit 108, so 109 bits need an adder; above them is c, or 1 more or 1 less.
- **A carry goes in through an extra bit at the bottom**, there, in the FPU's rounding and in a jump's target. For `a + b + carry` Gowin
  makes a second row of LUTs behind the carry chain; that was half of the slowest way. (The ALU has always done it so.)
- **The divider** takes its operands in every tick when it is free, and only `start` waits for the look at special numbers; that look has
  a short form of its own (`special`).
- **The stack limits** are compared in execute, before the instruction changes anything, as `isa.md` says. No step both writes a limit and is
  checked; `predecode_tb.v` tries that for all opcodes.
- **A store into a stack cache** does not wait for `fault` any more. If it fails, the cell's old value is put back in the next tick, when stage 4 is empty.
- **A line from the D-cache** on its way into a stack cache is chosen by `filling`, a flip-flop, not by the hit.
- **Z of a shift** comes from the operand and a mask, not from the shifted value.
- **The predecoder** first works out from where in the instruction a register's number comes, and only then takes the number.
- **The predecoder does not wait for `inject`** (2026-12-26): it works on the bytes at the PC alone. What it says of INTR and EXC never changes, and is chosen at the end.
- **"a stays" in the ALU** (CSUB, DIVS; 2026-12-26) comes late and goes to 64 bits that lie far apart: a copy for each 16 of them.
- **The I/O port** has registers of its own for address, size and data, so that the devices do not hang on `x_addr`.
  They are written while the access waits for its second tick anyway.
- **A load from the store buffer** takes 2 ticks (2026-12-26; before: 1). The comparison of the two addresses was in front of
  the whole processor's `advance`, and so in nearly all of the slowest ways. Now it ends in the flip-flop `got`, as for the D-cache.
- **The FPU's list of registers that wait** takes a new one from stage 1's flip-flops, not from execute's `go`.
- **The result of execute** has four parts (`r_sum`, `r_cs`, `r_sh`, `r_rest`): each late source has one LUT with its enable and one OR behind
  it. `syn_keep` holds them apart; else Gowin makes one selection of all, 4 to 6 LUTs deep.

Tested: all simulations of the processor, the FPU, the timers and the computer; `stackcache_tb.v`, a new test of the stack caches alone, in which
one access in four fails; 31 mistakes put in on purpose. 28 were found; the other 3 change no result.

**Six more, with the blitter** (2026-12-27), as the chip is fuller and the placer spreads everything wider; again without a tick more:

- **The PC** does not wait for the choice "redirect or not". Everything is worked out for `advance` = 1 and for 0, and the late `advance` only
  picks one (`go_1`, `go_0` in `fetch.v`). So execute hands on `jump` and `fault`, not `redirect`.
- **Operand b** has a copy of its own for the comparison of CSUB and DIVS (`b_cp`).
- **The adder's carry in** has a LUT of its own (`c_add`). It was shared with Z, lay near that, and its wire to the adder took 6 to 7 ns.
- **The shifter's levels are kept** (`syn_keep` on `in`, `s`, `f1`, `f2`). Gowin had mixed the three levels of four-way choices into a way
  10 to 11 LUTs deep, and into 1,741 LUTs. Kept as written it has 883.
- **The predecoder is kept by itself** (`predecode_alone`). Gowin had shared parts of it with the big decoder, which lies elsewhere on the
  chip, so the way from the PC went there and back twice.
- **The blitter's port** takes a new question by a flip-flop (`roomy`), not by counting in that tick (`../display/blitter.md`).

Tried and taken back: the choice of a dead stack line without the way over `work`. It is shorter on paper, but all six placements then were at
46 to 48 MHz. **A change of a few LUTs moves the result by 3 MHz either way**, as the placer begins anew.

How the computer reaches 50 MHz now: `../computer/computer.md`, "The speed".

**`stage1`, `cpu.v`** (2026-12-23): fetch, and the stages connected. The numbers here are from
before stage 4's memory was added. `make -j8 test` in `stage1` runs the tests:

- `cpu_tb.v`: random machine code out of a memory of lines that come after 1 to 12 ticks,
  with interrupts, and with a reset now and then. Lines change while the program runs, as if
  stores had changed them. Every instruction fetched must be what the memory holds in that
  tick, and `../stage2/check_trace.py` does the same program from `isa.md`: about 218,000
  instructions in six runs, without a difference.
- `ticks_tb.v`: small programs. The costs of loops, jumps, calls and RET are those of the
  table above. 800 instructions of 4 bytes in a row take 800 ticks as long as a line comes
  within 7 ticks. A STRH into code and then JSRS, JMPS, MOVR PC or RET runs the new code, at
  all speeds of the memory tried. The end of the memory gives exception 5.
- 22 mistakes put in on purpose, one at a time: 19 are found, the other 3 change nothing a
  program could see. At first two more were missed: reading ahead when the line store is full,
  and the end of the memory. `ticks_tb.v` covers them now.

`make timing` puts the processor so far between registers: 12,870 LUTs and 90 of LUT RAM
(10 % of the chip, with the test around them), 12 DSP blocks, 8 block RAMs, and **52.6 MHz** at
the slow corner. Fetch is not slower than the rest: from the PC through the line store and the
early decoder to the register file's address took about 19 ns then, as the checks and the adder did.
Two placements reach the same; an earlier version swung between 50.2 and 52.6 MHz after a tiny
change.

**`stage2`, `stage3/execute.v`, `stage4/check.v`** (2026-12-23): decode and execute
connected, with the checks of stage 4. `make -j4 test` in `stage2` runs random machine code
through them; fetch and the memory are models that hold and answer at random. Fetch puts
interrupts in, also some that execute has to refuse, and jumps ahead for UNEXT and RET. The
bench writes down what each step of each instruction did. `check_trace.py` does the same
instructions one after the other, written from `isa.md`, and compares all registers, flags,
stores, addresses, exceptions, EADDR and the way of the program.

- about 125,000 instructions in four runs, without a difference: all 149 opcodes that are
  there then (the 17 of the FPU and the divider came later), the undefined ones, exceptions 1 .. 4 and 8 .. 13, INTR and EXC whose own push fails
- 18 mistakes put in on purpose, one at a time: every one is found. At first five were
  not, or not surely: the end of an UNEXT that fetch had taken, a RET taken twice, an
  interrupt that nobody asks for any more, EADDR, a stack in the I/O. The test covers them now.

`make timing` puts decode, execute and the checks between registers: 11,631 LUTs
(8 % of the chip, with the test around them), 12 DSP blocks, the register file's 4 block RAMs
(place and route counts them as 8 of the 340), and **52.2 MHz** (19.2 ns) at
the slow corner; with another placement 52.6 MHz.

50 MHz are met with 0.8 ns to spare. That is little, as the stack caches and
forwarding from the FPU still come into the same ticks. The first version reached 44 MHz.
What brought the rest:

- Gowin is asked for 52.6 MHz, not 100: then it works on the paths that matter.
- Which register `sread.v` reads is worked out a tick early.
- A write to PC that calculates takes a tick more.
- CSUB and DIVS choose their result with a comparator of their own.
- A jump's target is one 32-bit addition, not two in a row.
- `f_load`, which picks the next selectors, does not wait for a redirect; a passed stack limit
  goes to `fault` without its number.

No one path is the slowest now: forwarding with the adder, the loops' test for 0, the
check of the stacks and the constants of decode all take about 19 ns. **If it gets
too slow later**, a MIN, SET or a loop's jump can wait a tick, or the check of a stack limit.

Gowin's synthesis stops at a `<<` by a variable in `decoder.v` ("error bus name set"),
without a line number; so there is none.


**`stage3`** (2026-12-23): all parts of execute. `make -j3 test` there checks
them, without an error:

- the ALU and the multiplier against `model.py`, written from `isa.md`: 181,040 ALU tests,
  48,648 products, all conditions and the flags
- forwarding with a small random pipeline: 149,480 instructions with stalls, waits for
  loads, jumps and 6,199 faults
- the stack pointers, limits, ST and the others with random operations against a model:
  108,263 checks, all six stack exceptions, 30,591 times undone

`make timing` puts each part between registers
and through Gowin's place and route, for the slow corner of the chip:

| part | files | LUTs | DSP blocks | highest clock |
|---|---|---|---|---|
| the ALU with shifter, counters, flags and conditions | `alu.v`, `shifter.v`, `count.v`, `flags.v`, `cond.v` | 3,256 | 0 | 74.7 MHz (13.4 ns) |
| the shifter alone | `shifter.v` | 883 | 0 | 77.1 MHz |
| the counters alone | `count.v` | 208 | 0 | 118 MHz |
| the multiplier | `mul.v` | 406 | 12 | 97.6 MHz |
| **the whole path** of execute, without the multiplier | the ALU's and `forward.v`, `sread.v`, `stackregs.v`, `limits.v`, `status.v`, `specials.v` | 5,715 | 0 | 60.3 MHz (16.6 ns) |

The LUTs include a few for the test around the part. Two changes brought the
ALU from 56 to 77 MHz (74.7 with the comparator for CSUB): the control wires from decode, and a zero flag that does not wait
for the adder's carry.

**The whole path** (`timing/path.v`) is forwarding, the ALU, its result back into forwarding
and into the stack pointers, a jump, the stack check in stage 4 and its undo.

Not yet tried on the board.
