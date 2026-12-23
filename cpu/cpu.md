# flo64: the processor

How the processor does what `isa.md` says (2026-12-23). Built so far: the parts of stage 3
("What is built", at the end). Sizes and speeds are measured only there. It is flo32's processor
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

**The big change is in stage 4:** every check of an address or a stack limit moves there
from execute.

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
  call and its return cost only the jump. It reads the next line ahead.
- **Behind it the I-cache** (see The caches), where flo32 had the shared cache. A line
  from it takes 1 tick more, not a DDR3 access.
- **The end of the line** (the line rule): bytes past it read as 0, the PC goes on at the
  next line.
- **UNEXT** is taken in fetch as a jump, so it costs only its own tick; its end costs 2 more.
- **RET** takes the PC to R[31:0] in fetch when no older instruction still writes R; else
  execute does it. **SKIP** takes the PC to the next line.
- **Exception 5:** code may be only below `$4000_0000` (boot RAM, DDR3), so the test is
  PC[31:30] != 00. Then fetch reads nothing and hands decode `EXC 5` with that PC.
- **Injection:** an `INTR 64 + k` for a device or an `EXC n` goes to decode in place of the
  next instruction, as in flo32.
- **Code that a program writes:** a store in stage 4 drops its line from the line store and
  from the I-cache; a fill of that line under way is thrown away and read again.

## Stage 2: decode

- **Register file:** r0 .. r31 in block RAM, two copies for the two read ports (4 block
  RAMs of 32 bits); T, S, R, L in flip-flops. Two write ports: W for any register, W2 for
  T, S, R, L. As flo32, the selectors are worked out a tick early.
- **Constants** are made here: LIT8 .. LIT24, LITX24 ({T[39:0], n}: T is an operand, so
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
| CONS | 4 | check; store S; store T, T = L; pop S, L = L + 16 |
| all others | 1 | MUL and SMUL hold execute (below) |

  **Step 0 brings all addresses to stage 4 for the check**, so no later step can fail.
  No instruction needs more than two: `x_addr`, and `x_chk2` for LPUSH, LPOP and CONS (the
  other stack's cell). For CONS stage 4 checks L - 1 and PSP + 8.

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
- **A device's interrupt:** the controller gives k, already compared with LEVEL
  (64 - k > LEVEL), from registers. Execute takes the INTR only if E = 1 and the device
  still asks; else it jumps back and nothing has happened.

## The floating-point stages

Beside stages 4 and 5; what they calculate is in `fpu.md`.

    execute --+-- 4 memory -- 5 writeback
              +-- F1 align -- F2 multiply -- F3 add -- F4 normalize -- F5 round -- write
              +-- the divider: FDIV, FSQRT, DIV, MOD, one at a time

How many stages there are in the end, the clock decides. They take a new operation every
tick. The multiplier is the FPU's own, not MUL's, so both can work at once.

**Other instructions run on:**

- Each register of the register file has a **pending** bit. It is set when an operation goes
  into the FPU, for its destination, and cleared when the result is there.
- **An instruction that reads or writes a pending register waits** in execute; no other does.
  So results may come in any order, and none overwrites a newer one. F5 forwards to execute.
- **Writing the result:** T, S, R and L have a write port for it. r0 .. r31 (block RAM) are
  written when writeback has a free tick; after a few ticks without one, the pipeline holds
  for one tick.
- **The divider** makes 2 bits of the quotient a tick: about 30 ticks for FDIV and FSQRT. For
  integers it skips the leading zeros first, so about 4 to 35 ticks. Exception 6 is seen in
  execute, before it starts. DIVMOD writes S, then T. A second division waits for it.
- **An interrupt** does not wait for the FPU, but for R if R is pending, as it pushes R; and
  if an instruction already waits in execute for a result, that one goes first (at worst the
  35 ticks of a division). The
  results come in while the handler runs; an instruction there that needs such a register
  waits as any other.
- **Reading or writing FST** waits until the FPU is empty.
- **An operation goes into the FPU only when execute passes it on.** So when an older
  instruction in stage 4 fails, it has not begun yet, and is thrown away like any other.
- Compare, minimum, maximum, negate and absolute value are done in execute, in one tick.

**The exceptions stay precise:** DZ and NV are seen from the operands, in execute, before
anything has changed. OF, UF and NX show only at the end: if one of them is enabled in FST,
the operation holds execute until it is done, and then goes on or becomes `EXC n`.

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
2. else the **store buffer**, if it has all the bytes;
3. else **boot RAM**, the **D-cache** or the **I/O**, by the address.

### The stack caches

Five, 4 lines of 32 bytes each: 80 cells, in LUT RAM, four banks of 64 bits, so that a
cell or a whole line is read in one tick. A push or a pop in the window takes 1 tick and
holds nothing.

- **The slot is chosen by the address:** bits 6..5. Four lines in a row always have four
  different slots, so the window slides by giving one slot a new line; no data moves. A
  slot has its line's address (bits 31..7) and its state (free, clean, dirty, unloaded).
  "Is the address in this window" is then one comparison a cache.
- **The spill buffer**, one line: a dirty line that leaves the window goes into it in one
  tick, and from there to the D-cache when that is free (the boot loader's stacks: to the
  boot RAM, a cell a tick). A store to BOOT_LOCK waits until it is empty. Stage 4 waits only when a second
  line leaves before the first is gone.
- An **unloaded** line is read from the D-cache (or the boot RAM) at its first access.

A model (Python, random pushes, pops, frames, loads, stores and task switches on three
stacks side by side, 400 runs of 20,000 steps) found three rules; with them every run was
right, without the second or the third nearly every run failed:

1. **The window starts at the line of the top cell in memory** (SP + 8), not at the line
   of SP. A full stack's SP points below its area, into something else's line.
2. **A line is in at most one stack cache.** The window of a nearly empty stack reaches
   past the stack's upper end, perhaps into the next stack. So every access, a push or pop
   too, first asks all five caches for the line; an unloaded line does not count as had, and
   a free line is not taken when another cache has it.
3. **A stack's area begins at a multiple of 32.** The first push into a new line does not
   read the line, so nothing else may be in it. The assembler and `TASK` must see to it.
   (The upper end may be anywhere at a multiple of 8.)

**What a write to a stack pointer does with the old lines:**

| the write | old lines below the new window | new lines |
|---|---|---|
| push, ENTER | | free |
| ADDI2, DECR, DECWR down | | unloaded |
| pop, LEAVE; ADDI2, INCR, INCWR up | dropped: they held popped cells | unloaded |
| any other (MOVR, MOV2, ADDR, ...): a task switch | dirty ones written back | unloaded |

### The store buffer

One entry, as flo32. A store does not wait for the D-cache: the buffer takes it. The next
store waits while the buffer is full. A store to the I/O waits until it is done.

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

- **A D-cache hit takes 1 tick** (flo32: 2). The block RAMs take their address at the end of
  execute: only bits 13..3 of the sum are needed, so the short end of the adder. The tags
  are compared in stage 4, with the full address from its register.
- **No byte enables:** flo32 found them unreliable on the board with the open tools. A
  store of less than a cell reads the cell with the tag and writes the whole cell back.
- **A miss** reads one line, one DDR3 burst of 8. A dirty line goes out after that.
- **The write-through region** (`../computer/address-map.md`) is not kept in the D-cache, but
  for the line read last, as the blitter writes there too (`../display/blitter.md`). Stores go
  to the write-combining buffer; a load of a line that still waits there sees the newest
  bytes.
- **The I-cache asks the D-cache first** when it lacks a line, as the newest code may be
  only there; stage 4 goes before it.
- **Store snoop:** the I-cache's tags have a second read port; a store drops its line.
- The boot RAM is not cached: 64 KB, 32 block RAMs, 2 ports (fetch reads lines, stage 4
  cells).

Together about 70 of the 340 block RAMs with the tags.

## Ticks

What an instruction costs when its code and data are in the caches:

| | flo32 | flo64 |
|---|---|---|
| most instructions | 1 | 1 |
| a push or pop | 2, a store 1 | 1 |
| a load (LDR ..) | 2 | 1 |
| using a loaded value at once | + 1 | + 1 |
| ROT, DROT, LPUSH, LPOP, ABS, MIN .. | 2 and the memory | 2 |
| CONS | 4 and the memory | 4 |
| MUL, SMUL | 1 | 3 |
| CBR, CJMPL, NEXT2, NEXT3 not taken; taken | 1; 3 | 1; 3 |
| calls and jumps (JSR, JMP ..) | 2 | 2 |
| RET | 1 .. 3 | 1 .. 3 |
| UNEXT, going on; at its end | 1; 3 | 1; 3 |

**What is left to gain:** `ADD ADD` waits 1 tick, as the second needs the S that the first
one loads. A register with the cell at PSP + 8 (the third of the stack) would save it.
Later, once the processor runs and the counters (`perf.md`) show what it brings.

## Clocks

The processor starts at the board's **50 MHz**, without a PLL. Then it is
raised as far as it routes. The DDR3 controller has its own clock; what lies between them
is part of the memory system (`../docs/plan.md`, step 2).

## The order of building

Each part gets a test bench, run once when it is new.

1. `stage3`: ALU, shifter, flags, conditions, multiplier, forwarding, the stack
   pointers and the other registers of execute (done, below). `execute.v`, which connects
   them, comes with `stage2`, as the decoder's control word decides its shape. The FPU (`fpu`)
   is a part of its own, tested against the PC's floats; it joins after step 6.
2. `stage2`: register file, decoder, sequencer.
3. `stage1`: fetch with the line store.
4. `stage4`: the checks, the stack caches, the store buffer; the boot RAM as the only
   memory.
5. The whole processor on random machine code against a reference that runs one
   instruction at a time (flo32's `decode_tb`), with faults at random places, then with
   interrupts (`irq_tb`).
6. On the board: the boot RAM, the serial port and a smoke test.
7. The I-cache and D-cache, with the DDR3.

## What is built

**`stage3`** (2026-12-23): all parts of execute, not yet connected. `make -j3 test` there checks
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
| the ALU with shifter, counters, flags and conditions | `alu.v`, `shifter.v`, `count.v`, `flags.v`, `cond.v` | 3,100 | 0 | 77.0 MHz (13.0 ns) |
| the shifter alone | `shifter.v` | 1,741 | 0 | 79.6 MHz |
| the counters alone | `count.v` | 208 | 0 | 118 MHz |
| the multiplier | `mul.v` | 406 | 12 | 97.6 MHz |
| **the whole path** of execute, without the multiplier | the ALU's and `forward.v`, `sread.v`, `stackregs.v`, `limits.v`, `status.v`, `specials.v` | 6,514 | 0 | **52.8 MHz** (18.9 ns) |

The LUTs include a few for the test around the part. Two changes brought the
ALU from 56 to 77 MHz: the control wires from decode, and a zero flag that does not wait
for the adder's carry.

**The whole path** (`timing/path.v`) is forwarding, the ALU, its result back into forwarding
and into the stack pointers, a jump, the stack check in stage 4 and its undo. 50 MHz are
met with 1.1 ns to spare. That is little: in the full processor stage 4's stall and its
other checks come into the same tick, and the chip is fuller. The longest path is an
operand from forwarding through the adder. If it gets too long, the forwarding of a value
written into a stack pointer or taken as a jump's address can wait a tick.

Not yet tried on the board.
