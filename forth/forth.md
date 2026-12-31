# flo64: the FORTH kernel

The description. It takes over flo32's FORTH (`../../flo32/forth`)
and says what changes with 64-bit cells, lines of 32 bytes and flo64's devices. What is not
named here stays as in flo32: its `README.md`, `dictionary.md`, `memory.md` and `tasks.md`.

What the user decided is at the end ("Decided"). **Built so far:** steps 1 to 8 of "The steps", tried in simulation only; the rest of this file is the plan.

## In short

| | flo32 | flo64 |
|---|---|---|
| a cell, a double | 32, 64 bits | 64, 128 bits |
| an xt, an address | 32 bits | 32 bits, zero-extended in a cell |
| code | subroutine threaded, inlining, peephole | the same |
| a word's code starts at | a line of 16 bytes | a line of 32 bytes |
| word lists | 32 threads | the same 32 threads, the same hash |
| header cell | 32 bits: LEN, INL, LINK, flags packed | 64 bits: a field of its own for each |
| reach of a call | 8 MB (JSRL) | 256 MB (JSRM), as every xt is at a line |
| GP and UP reach | 256 bytes each | 2 KB each: all globals, all user variables |
| `/`, `MOD`, `/MOD` | 33 DIVS | one instruction; by 0: THROW -10 |
| floats | none | 64 bits, on the parameter stack |
| dictionary | 2 MB | 128 MB |
| FORTH heap | 3.5 MB | 576 MB |
| block buffers | 4 | 16 |
| the screen's text | 80 x 60 | 160 x 45 |

## Registers

| register | what |
|---|---|
| T, S, R | the tops of the two stacks |
| r0 .. r29 | scratch: free in every word, not kept across a call |
| r30 = GP | the globals + 1024 |
| r31 = UP | the running task's user area + 1024 |
| L, HLIM | the Lisp heap; the same for all tasks |
| FP | a frame on the return stack, for locals later |

LDR3's constant offset counts in cells, -1024 .. +1016 bytes. So with the pointer in the middle
one instruction reaches all 256 cells of a 2 KB area. In flo32 only a part of the globals was
in reach, and the others needed their address.

A device's handler runs on the interrupts' stacks and keeps every register it changes. It may
use GP, never UP.

## A word

The header is right in front of the code, as in flo32:

    ... RET | pad | name | header cell | code ... RET | pad | ...
                                       ^
                                       xt: a multiple of 32

    xt - 8         the header cell
    xt - 8 - len   the name, in capitals
    xt             the code
    xt + 32        the body of a CREATE'd word

`:` puts HERE so that HERE + len + 8 is a multiple of 32.

### The header cell

| bits | bytes | field | |
|---|---|---|---|
| 31..0 | xt - 8 | LINK | the xt of the next older word in its thread; 0: the end |
| 39..32 | xt - 4 | LEN | the name's length, 0 .. 31 |
| 47..40 | xt - 3 | INL | 0: a call; 1 .. 31: copy this many bytes of the code |
| 55..48 | xt - 2 | FLAGS | bit 0 IMMEDIATE, 1 COMPILE-ONLY, 2 HIDDEN, 3 CREATED (it has a body) |
| 63..56 | xt - 1 | PEEP | the word's place in the peephole's table, 0: none; COLD fills it in for the kernel's words |

With 64 bits nothing has to be packed: LINK is a whole address, INL reaches a whole line, and
every field is loaded alone (LDRW, LDRB) without masks.

### The 32 threads

As in flo32 (`dictionary.md` there, `name_thread` in `forth.s`):

    thread = (length + first character + last character) mod 32

A word list is 32 cells (now 256 bytes), each the xt of the newest word of its thread. A name is
always in the same thread, so only that one is searched. Capitals and small letters are 32
apart, so they give the same thread.

On flo32's board 32 threads made a search 24 to 42 times faster than one, and 2.8 times for
the newest word. `(FIND)`, `SEARCH-WORDLIST`, `WORDS` and `WORDLIST` work as there; the search order
too: up to 8 word lists, then ROOT. The word lists are FORTH, COMPUTER, SYSTEM, ROOT, EDITOR,
ASSEMBLER and FILE.

The kernel's own words are linked when it is assembled, with the same hash. In flo32
`tools/heads.py` wrote the links into the source; here the assembler works them out ("Building").

## Compiling

### Calls

| distance | call | tail call |
|---|---|---|
| -128 .. 127 bytes | JSRS, 2 bytes | JMPS |
| 32 KB | JSR, 3 bytes | JMP |
| 256 MB | JSRM, 4 bytes | JMPM |

JSRM counts in lines, and every xt is at the start of one, so JSRL is not needed. `;` and `EXIT`
make a call that was just compiled a jump: its opcode + 1, as in flo32.

`EXECUTE` is `PUSH DROP EXEC`, 3 bytes.

### Literals

| value | code | bytes |
|---|---|---|
| -128 .. 127 | `DUP LIT8` | 3 |
| 16 bits, signed | `DUP LIT16` | 4 |
| 24 bits, signed: also an address below `0080_0000` | `DUP LIT24` | 5 |
| 32 bits, signed: every address of the computer | `DUP LIT8 LITX24` | 7 |
| 40, 48 bits, signed | `DUP LIT16 LITX24`, `DUP LIT24 LITX24` | 8, 9 |
| all others | `DUP LIT16 LITX24 LITX24` | 12 |

A `VARIABLE` or `CONSTANT` compiles as its literal.

### Inlining, the peephole

As in flo32: primitives are copied; a literal fuses with the operation after it; a comparison
with the `IF` after it; a pop with the push after it. New or different:

- `INLINE-MAX` may be up to 31. It starts at **15**, as in flo32: there the games grew by 1 to 4 %
  with it. The performance counters can show whether more helps here.
- `n /` and `n MOD` for a power of 2 stay divisions: a shift rounds down, `/` towards 0.
  `n U/` becomes `LSRI`.
- `CELLS` is `LSLI 3`, `CELL+` is `INCW`.
- A copied word may have no call and no jump, nothing on the return stack, no PC and no FP.

The line rule is flo32's `c_ins`, with 32 for 16: an instruction whose bytes past the line are all 0
is cut off there; for any other one a SKIP goes in front.

### Control structures

As in flo32. `IF` is `CMPI2 T, 0`, `DROP`, `CBRL EQ`; a branch back takes the shortest of CJMPL, CBR,
CBRL. `FOR ... NEXT` becomes UNEXT when it fits into one line.

**`DO ... LOOP` stays as in flo32**: R the index, under it the limit. The other usual way, an index
moved so that the overflow flag ends the loop, was measured on the processor (2026-12-27, all in
the caches; a small program like those of `../cpu/stage1/ticks_tb.v`):

| ticks a round, with 2 NOP | the limit compared | the overflow flag |
|---|---|---|
| no `I` in the loop | 11 | 6 |
| `I +` once | 14 | 15 |
| `I +` twice | 18 | 25 |

There `I` has to add the offset back each time. Most loops use `I`, so nothing is gained. `LOOP`:

    LDR3    r0, RSP, 8          ; the limit
    INCR    R
    CMP2    R, r0
    CBR     NE, <

`UNLOOP` is `LDR3 R, RSP, 16`, `ADDI2 RSP, 16`; ADDI2 on a stack pointer leaves its stack cache as it is.

### Defining words

| word | code at the xt | body |
|---|---|---|
| `CREATE` | `DUP LIT xt+32 RET` | xt + 32 on |
| `VARIABLE` | the same, INL 5 or 7 | one cell |
| `CONSTANT` | `DUP LIT n RET`, at most 13 bytes | - |
| `DOES>` | the line becomes `DUP LIT xt+32`, `JMPM` to the code behind `DOES>` | xt + 32 on |
| `:NONAME` | as `:`, a header cell 0 in front | - |

The code behind `DOES>` begins at a line, so JMPM reaches it.

New code needs nothing special: it is seen from the next jump or call on (`../cpu/isa.md`, "Code that a
program writes").

## Numbers and memory

### Loads and stores

| bits | load | sign-extended | store | instruction |
|---|---|---|---|---|
| 64 | `@` | | `!` | LDR, STR |
| 32 | `W@` | `SW@` | `W!` | LDRW, LDRSW, STRW |
| 16 | `H@` | `SH@` | `H!` | LDRH, LDRSH, STRH |
| 8 | `C@` | `SC@` | `C!` | LDRB, LDRSB, STRB |

The names follow flo64's instructions (word 32, halfword 16); and `W,` `H,` `C,`. **Almost all
device registers have 32 bits and want `W@` and `W!`**: `@` gives 0 there, and `!` does nothing.
This is the most frequent change in flo32's sources, beside `4 *` in place of `CELLS`.

### Integers

- `*` is `MUL NIP`; `UM*` and `M*` are `MUL SWAP` and `SMUL SWAP`.
- `/` `MOD` `/MOD` are DIV, MOD, DIVMOD: signed, towards 0, as in flo32. `U/` `UMOD` and the ones that
  round down, `/F` and `MODF`, are one instruction too.
- `UM/MOD`, `SM/REM`, `FM/MOD`, `*/`, `*/MOD` with 128 bits between: 65 DIVS.
- The number input is flo32's: `BASE`, `$`, `#`, `%`, then `-`, or `'c'`: so `$-1F`, not `-$1F`. A number with a `.` at its end is a double.
  A number with more bits than its cells is no number (flo32 dropped the upper bits).

### Floats

A float is a cell on the parameter stack; there is no float stack (`../cpu/fpu.md`). So `DUP`, `SWAP`, `@`
and `!` are for floats too.

- One instruction each: `F+ F- F* F/ FSQRT FNEGATE FABS FMIN FMAX S>F F>S FMA`; and
  `F< F> F= F<> F<= F>= F0= F0<`.
- `SF@` and `SF!` for 32 bits in memory.
- `1.5E0`, `-2E`, `1E-3` in the input are floats, if `BASE` is ten: a number with an `E`.
- In FORTH: `F.` `FS.` `>FLOAT`, `FSIN FCOS FATAN FEXP FLN` and the like. All of them: `float.md`.
- **A flag decides what an error does** (too big, by 0, invalid): `TRUE FTRAPS` and it THROWs, `FALSE FTRAPS`
  and the result is infinity or NaN and the program goes on. `FTRAPS?` ( -- f ) tells. The flag is in the processor: the
  enable bits OF, DZ and NV of FST, so it costs no time. Each task has its own; a new one and OPERATOR start with
  TRUE. NX and UF are never enabled, as nearly every result is rounded. `FERRORS@` and `FERRORS-CLEAR` are for the
  flags that FST collects meanwhile.

## The memory

| address | size | what |
|---|---|---|
| `0001_0000 - 0001_07FF` | 2 KB | the vector table, the image's beginning |
| `0001_0800 ...` | | the kernel |
| `HERE - 07FF_FFFF` | 128 MB | **the dictionary** |
| `0800_0000 - 2BFF_FFFF` | 576 MB | **the FORTH heap**: `ALLOCATE`, the tasks |
| `2C00_0000 - 3BEF_FFFF` | 255 MB | **the Lisp heap** |
| `3BF0_0000 - 3BFF_FFFF` | 1 MB | **the system area**: globals, queues, block buffers, OPERATOR |
| `3C00_0000 - 3FFF_FFFF` | 64 MB | write-through: text, the blitter's fonts, two screens, surfaces (`graphics.md`, "How it is made") |

- `DICT-LIMIT!`, `LISP-LIMIT!` and `NO-SCHEME` move the borders in the startup block, as in flo32.
- A literal below `0080_0000` has 5 bytes, above it 7. So the first 8 MB of the dictionary have the
  shorter variables.
- JSRM reaches 256 MB, so every word can call every other one.

### The system area

| + | size | what |
|---|---|---|
| `0_0000` | 2 KB | the globals (GP = + 1024) |
| `0_0800` | 2 KB | OPERATOR's user area (UP = + 1024) |
| `0_1000` | 4 KB | OPERATOR's TIB, WORD's buffer, HOLD, PAD |
| `0_2000` | 4 KB | the input queue |
| `0_3000` | 4 KB | UART0's output queue |
| `0_4000` | 4 KB | the keyboard's reports, 64 of 8 bytes |
| `0_5000` | 12 KB | LEAVE stack, `S"`'s buffer, from `0_5800` the buffers' table, from `0_6000` the CRC-32's table, from `0_6800` the records of the interrupts (`devices.md`) |
| `0_8000` | 32 KB | the received bytes of UART1 to 8, 4 KB each |
| `1_0000` | 64 KB | the 16 block buffers, 4 KB each |
| `2_0000` | 32 KB | the interrupts' return stack |
| `2_8000` | 32 KB | the interrupts' parameter stack |
| `3_0000` | 768 KB | free |
| `F_0000` | 32 KB | OPERATOR's parameter stack |
| `F_8000` | 32 KB | OPERATOR's return stack |

OPERATOR's stacks are those the boot loader starts the kernel with (`3BFF_0000 - 3BFF_FFFF`), so
COLD only sets their limits. All stacks begin at a multiple of 32. How areas share the sets of the D-cache
matters less than in flo32: the stacks have caches of their own, and the D-cache has 32 KB in 2 ways.

### The user area

flo32's, in cells: STATUS, LINK, the saved pointers, the limits, `S0 R0 BASE STATE H >IN` and so on;
new are FST and 30 cells for r0 .. r29 (exceptions 7 and 14,
below). 2 KB are 256 cells; `USER` has 112 of them.

## Start

1. The boot loader hands over (`../computer/boot.md`): VEC, PSP, RSP, r1 = where from.
2. **COLD** clears the system area but OPERATOR's stacks, sets GP, UP, the limits, iPSP and iRSP, FST, the word lists.
3. The devices: UART0, the screen, timer 0 (a millisecond; the clock's rate comes from
   `7000_0004`, so it need not be known when the kernel is built), the keyboard; then `SETE`.
4. The words written in FORTH, in the image as text: `EVALUATE`.
5. `flo64 FORTH, n bytes free`.
6. The first block of the range SYSTEM (the vocabulary FILE), then the startup block; not with S2 held. An error there is shown, and the start goes on.
   Then QUIT.

INTR 0 or an error at a push starts at entry 0: COLD again.

## Exceptions

| n | what | FORTH |
|---|---|---|
| 1 | undefined opcode | THROW -256 |
| 2 | misaligned | -23 |
| 3 | no such address | -9 |
| 4 | the Lisp heap is full | the word in `'HEAP-FULL` ( car cdr -- car cdr ) makes room, then the CONS again; without one -257 |
| 5 | a jump to nowhere | -280 (new; flo32 uses up to -279) |
| 6 | division by 0 | -10 |
| 7 | a device without room | `PAUSE`, then the store again |
| 8, 9 | parameter stack: overflow, underflow | -3, -4 |
| 10, 11 | return stack | -5, -6 |
| 12, 13 | Lisp stack | -276, -277 |
| 14 | the blitter's queue is full | `PAUSE`, then the command again |
| 16 .. 20 | float: rounded, too small, too big, by 0, invalid | -41, -54, -43, -42, -46 |
| others | | -258 |

- The message shows the address where it happened, for 2, 3, 7 and 14 also EADDR.
- **Exceptions 7 and 14** come in the middle of any word, which has values in r0 .. r29. So the
  handler puts these 30 registers into the task's user area before its `PAUSE`, and takes them back
  before RTI. That costs 60 loads and stores, but only when there is no room.
- INTR and EXC are not checked against the limits, so RSPL leaves 64 cells free below it, as in flo32.
- With E = 0 (a part that no other task may break into) there is no PAUSE: the store is made again until the device has room.
- In a device's handler (I = 1) nothing may PAUSE: 7 and 14 are errors there (-258).
- **An error in a device's handler** ends all handlers: iRSP and iPSP get their start values, then an RTI
  with E = 1, I = 0, LEVEL = 0 goes to THROW on the task's stacks. There is no EOI to be sent, as in flo32.

## Interrupts

| device | number | handler |
|---|---|---|
| timer 0 | 2 | `MILLIS`, wakes tasks in `MS`, and KEYBOARD when a held key is to repeat |
| video frame | 4 | `FRAMES` |
| keyboard | 8 | the reports into a queue; wakes the task KEYBOARD; follows the mouse (`mouse.md`) |
| UART0 | 14 | received bytes into the input queue; the output queue into the FIFO, 16 at a time |
| UART1 to 8, timers 1 to 3, the interrupt inputs, Ethernet, the picture decoder | 15 to 22; 3, 23, 24; 32 to 49; 6; 27 | one for all: counts, keeps the bytes, wakes the task that waits (`devices.md`) |

Others are off until a word turns them on (`UART-OPEN`, the sound, `NET-ON`). Handlers are short and
do not SETE.

**The keyboard**, unlike in flo32: the handler only keeps the report. A task makes characters of it (the US layout, the
escape sequences, Caps Lock) and puts them into the input queue.

## Tasks

flo32's (`tasks.md`): cooperative, a ring, `PAUSE`, `MS`, `TASK`, `TERMINAL`, `ACTIVATE`, `GET`, `RELEASE`.

- PAUSE saves T, S, R, PSP, RSP, FP, FST and LSP with its limits; r0 .. r29 not.
- Writing PSP and RSP makes their stack caches let go of the old task's lines, which go to memory by
  themselves. No SCF is needed.
- A handler never uses a task's stacks, so interrupts are off only for the scan of the ring, which must
  not miss a wake-up before its WAIT, and for the switch itself.
- A task area is at a multiple of 32. The stacks of `TASK` have 2 KB each: 192 cells and the 64 below the limit
  for the return stack.

## The terminal

As in flo32 one input queue for UART0 and the keyboard, and `EMIT` to both the screen and UART0.

- **The screen:** 1280 x 720, x1, cells of 8 x 16: **160 columns, 45 rows**, font 8 (flo32's Latin-1 with each row
  twice). The text is at `3C00_0000`, 640 bytes a row. After reset the video unit shows 640 x 360 enlarged, 80 x 45; `80-COLUMNS`,
  `160-COLUMNS` and `60-ROWS` (640 x 480, 80 x 60) switch.
- The text window scrolls by the video unit's OFFSET, as in flo32: one row is blanked, nothing is copied.
- A block has 56 lines of 72 characters. The editor has two views, F8 changes between them:
  - **the block alone**, in two halves side by side: 28 rows, 2 x 80 columns, all 56 lines at once;
  - **the block and its shadow block together**: the source on the left, the shadow on the right, line beside line, as a
    shadow line documents the same source line. 41 of the 56 lines show, and both sides scroll together. F10 moves the
    cursor from one side to the other. `u LIST+` prints all 56 lines of both without the editor (`editor.md`).
- UART0 has 115,200 baud after the start.

## The card and the blocks

**The card's layout stays flo32's**: blocks of 4 KB, block 0 the volume, 1 .. 255 BOOT, FONTS, SYSTEM, SOURCE, DIR,
DATA; the same source blocks with the same header, fields of 32 bits, magic words, CRC and time. So
flo32's tools (`blocks.py`) and its cards' sources can be used, and only the image in BOOT differs.

- `INSTALL` writes the kernel to BOOT: an image as `../computer/boot.md` has it, from the card's byte 4096.
  It comes over the serial port, as in flo32.
- **16 buffers** instead of 4, so LOADs may nest 16 deep.
- While the card writes, `SD-WRITE` does a `PAUSE`: other tasks run.
- **Apps are guarded against loading twice**, as in flo32, by the first line of their first block:

      [DEFINED] INVADERS [IF] INVADERS \\S [THEN]     // loaded already: started, the LOAD ends

  For a library, which has nothing to start:

      [DEFINED] MATRIX [IF] \\S [THEN]

  `blocks.py` refuses a file whose block of type `app` does not begin so.

## The performance counters

`xt PERF` runs a word and shows the counts; `PERF-START` `PERF-STOP` `PERF@` `.PERF` (`../cpu/perf.md`). They
show ticks for each instruction, the misses of the caches, and what the program waited for.

## The words

flo32's (`reference.md` there), plus those named above.

## Building

| file | what |
|---|---|
| `forth.s` | the kernel |
| `memmap.inc` | addresses, offsets, numbers |
| `core.fs` | the core's words written in FORTH: `D.` `>NUMBER` `VALUE` `DEFER` `CASE` and theirs |
| `asm.fs` | the vocabulary ASSEMBLER, `CODE`: `assembler.md` |
| `editor.fs` | `EKEY`, `LIST+`, the block editor `EDIT`: `editor.md` |
| `graphics.fs` | pictures, layers, sprites, the copper: `graphics.md` |
| `sound.fs` | tones, samples, sounds without gaps: `sound.md` |
| `mouse.fs` | the mouse and its pointer: `mouse.md` |
| `devices.fs` | UART1 to 8, SPI, I2C, the timers, the interrupt inputs, the clock: `devices.md` |
| `picture.fs` | JPEG pictures through the decoder: `picture.md` |
| `net.fs` | Ethernet, ARP, IP, ping, UDP, DHCP: `net.md` |
| `inet.fs` | names, the time, files from the PC, TCP: `net.md` |
| `netsend.py`, `netsendcheck.py` | a file to the board over the network (`make netblocks`, `make netinstall`); its test |
| `float.fs`, `perf.fs` | the floats, `PERF`: `float.md` |
| `tasks.fs` | the FORTH heap, the tasks, `MS` |
| `screen.fs`, `keyboard.fs` | the screen's words that need no speed; characters from the USB keyboard |
| `wordlists.fs` | word lists, `VOCABULARY`, the search order |
| `source/file.fb` | the vocabulary FILE, the directories: source blocks for the card's range SYSTEM (`make system`) |
| `blocks.fs` | the card, blocks, source blocks, `[IF]`, the volume, `INSTALL` |
| `card.py`, `cardcheck.py`, `live.cpp` | a new card in one go (`make card`: `apps.md`); its tests; what connects them with the simulation |
| `blocks.py` | source blocks from a text file on the PC (`make blocks`) |
| `tasktest.fs`, `cardtest.fs`, `loadtest.fs`, `cardtyped.txt`, `loaddemo.fb` | the tests of the tasks, the card and `LOAD`, in images of their own; what is typed behind those of the card; an app for them |
| `screentest.fs`, `screentyped.txt` | the tests of the screen and the keyboard; what is typed at the serial port and at the USB keyboard |
| `filetest.fs`, `roomtest.fs`, `dirtest.fs`, `roomtyped.txt` | the tests of the directories, in three images; what is typed behind `roomtest.fs`. The word lists' tests are in `tasktest.fs` and `typed.txt` |
| `asmtest.fs` | the tests of the assembler; behind them `build/asmcheck.fs`, made by `test.py`: every instruction, and its bytes from `../computer/asm.py` |
| `edittest.fs`, `pairtest.fs`, `edittyped.txt` | the tests of the editor, two images; `edittester.fs` is what they share |
| `gfxtest.fs`, `gfxtyped.txt` | the tests of the graphics; what is typed behind them. `test.py` looks at the picture |
| `soundtest.fs`, `playtest.fs` | the tests of the sound and of `PLAY`; `test.py` compares each sample that goes out |
| `mousetest.fs`, `mousetyped.txt` | the tests of the mouse, and of the editor with it; what is typed and moved behind them |
| `devtest.fs` | the tests of the devices; what is connected to them is in `forth_tb.v` |
| `nettest.fs`, `inettest.fs` | the tests of the network, with frames that `test.py` makes and reads |
| `pictest.fs`, `pictyped.txt` | the tests of the JPEG pictures (`make jpegtest`); `test.py` makes the files, with Pillow, and compares the picture with the decoder's model |
| `floattest.fs` | the tests of the floats and of `PERF`; behind them `build/floatcheck.fs`, and in another image `build/funccheck.fs`, both made by `test.py`: numbers and the exact results |
| `test.fs`, `typed.txt` | the tests: in the image, only for the simulation; and what is typed at the prompt, with the answers |
| `tester.fs` | `T{ .. -> .. }T`, and `CHECKED` for the checks that `test.py` makes |
| `bench.fs` | small programs whose ticks are counted (`make bench`) |
| `forth_tb.v`, `test.py` | the test bench; what judges its output, and makes the random programs |
| `Makefile` | `make`, `make test`, `make send PORT=COM4`, `make install PORT=COM4`, `make blocks FB=file.fb FIRST=1024 PORT=COM4`, `make system PORT=COM4`, `make file FILE=song.mp3 PORT=COM4`, `make slides`, `make apps`, `make card PORT=COM4` |
| `source/` | the directories (`file.fb`), the apps and what they share (`apps.md`) |
| `tools/` | what makes the slideshows' letters and photos |
| `apptest.py` | the tests of the apps (`make apps`) |
| `reference.md` | every word, made from the sources |

**The assembler** is `../computer/asm.py`. It has what the kernel needs (2026-12-27): `.include`, `.incbin`, macros, local labels,
all instructions, jumps that grow, and

    HEAD    w_dup, "DUP", 0, 1          ; xt, name, flags, INL

which lays down pad, name and header cell, and links the word into its thread itself. `.chain SYSTEM` puts the
words after it into another list, `.threads SYSTEM` lays down the 32 cells of a list for COLD. So flo32's `heads.py` is not needed, and no link can be wrong in the source.

**The test** runs the whole computer with Verilator, as `make test` in `../computer`. The tests are FORTH text in the image,
not typed over the serial port: a character there takes 4,400 ticks. The kernel answers on UART0 with the number of errors, and the test bench
reads it. flo32 needed 0.3 s at 42 MHz to compile its own FORTH sources, 13 million ticks; the computer's test program had
0.74 million in 10 seconds. That makes an estimate of 3 minutes for a full start. The kernel's tests are 22
images, nine at a time (`SIDE=9`): 25 to 55 million ticks each (the bench stops at 60), about 28 minutes together. Each is ended after 15 minutes, `test`, `inettest`, `pairtest`, `playtest` and `pictest` after 22.

**No bitstream**, until the board is there.

## The core, as it is built

`forth.s`, `core.fs`, `tasks.fs`, `wordlists.fs`, `asm.fs`, `screen.fs`, `keyboard.fs`, `blocks.fs`, `editor.fs`, `float.fs`, `perf.fs`, `graphics.fs`, `sound.fs`, `mouse.fs`, `devices.fs`, `picture.fs`, `net.fs` and `inet.fs`, 187 KB, and `source/file.fb`: 1672 words. `make test` boots the kernel from a card on the simulated computer: 2695 tests (`T{ 3 4 + -> 7 }T`) and
130 typed lines, 0 wrong (2026-12-31; since the picture decoder is in the computer, only the tests of the pictures, the directories, the devices, the network and the floats' functions have run again). It checks too that each word is in one of the tests, but for the four that only compiled code calls.
Where it differs from flo32, or from the plan above:

- `NUMBER?` ( a n -- 0 | x 1 | lo hi 2 ) gives how many cells the number has; flo32: -1 for one.
- `(FIND)` and `(SEARCH)` give the word's FLAGS byte, not its header cell. The name is put into capitals once, then compared.
- **`EVALUATE` puts the source before it back also when there is a THROW**; so a `CATCH` around it can go on reading.
- **After a return stack underflow no CATCH gets it**: the frame CATCH keeps on that stack was popped, and popped cells are lost, as the stack
  cache drops them. THROW sees that RSP is above HANDLER, shows the message and goes to QUIT. A parameter stack underflow can be caught, but
  the cells that were popped have any value.
- An error message of a processor's exception shows where it was, for 2 and 3 the address too:
  `no such address at 000119C0, address 50000000`.
- A long literal takes 11 bytes instead of 12 if 8 bits are enough for its upper part.
- New: `AHEAD`, `2LITERAL`, `COMPILE-ONLY`, and `\` as a comment too.
- Errors of the compiler: more LOOPs than DOs, or a branch over more than 512 KB, is -22; loops nested too deep -7; a full dictionary -8 (only `ALLOT`
  looks); `DOES>` for a word that CREATE did not make -31.

### The peephole, as it is built

`COMPILE,` looks at the word before, if no branch goes to the place between, and not over `[ ... ]`. `T{ .. }T` checks every rule here.

| source | code |
|---|---|
| `1 +` `-1 +` `8 +` `-8 +`; `n -` as `-n +` | `INC` `DEC` `INCW` `DECW` |
| `n +`, 8 bits; `0 +` | `ADDI2 T, n`; nothing |
| `n AND` `OR` `XOR`, 8 bits | `MOVI2 r13, n`, `ANDR T, r13` |
| the same with a wider n, `+` too | `MOV2 r13, T`, `LIT n`, `ANDR T, r13` |
| `n LSHIFT` `RSHIFT` `ARSHIFT` `LROTATE` `RROTATE`, 0 .. 63 | `LSLI n` .. |
| `n *`, `n U/`, `n UMOD`, n = 2^k | `LSLI k`, `LSRI k`, `n - 1 AND` |
| `n =` and the 9 other comparisons, 8 bits | `CMPI2 T, n`, `SET EQ` |
| a comparison (also `0=` `0<>` `0<` `0>=` `0>` `0<=`) before `IF` `WHILE` `UNTIL` | its flags, the opposite condition: `CMP DROP DROP CBRL GE` |
| a pop of S before a push: `DROP 5`, `+ 5`, `NIP 5`, `+ DUP` | `LIT8 5`; `ADD2 S, T`, `LIT8 5`; `MOVR S, T`, `LIT8 5`; `ADD2 S, T`, `MOVR T, S` |
| `OVER +` (`-` `AND` `OR` `XOR`), `DUP >R`, `R> DROP`, `SWAP DROP`, `SWAP OVER` | `ADD2 T, S`, `PUSH`, `RDROP`, `NIP`, `TUCK` |

- New against flo32: `U/`, `UMOD`, `<=` `>=` `U<=` `U>=` `0>=` `0>` `0<=`, `SWAP DROP`, `SWAP OVER`; shifts up to 63.
- **Short colon words**: `;` sets INL if the code has at most `INLINE-MAX` bytes (in SYSTEM; 15 at the start, 31 at most, 0: none), no call, no
  jump and nothing on the return stack. `: SQ DUP * ;` is copied, 3 bytes. A word that is only a literal compiles as that literal.
- PEEP in the header says at once whether the table has a word; searching the table for each word made the compiler slower by another 9 %.

**What it brings**, `make bench`, the ticks on the simulated computer (the results are the same):

| program | before | with it | |
|---|---|---|---|
| sieve | 166,405 | 151,629 | - 9 % |
| Fibonacci, recursive | 66,209 | 42,254 | - 36 % |
| bubble sort | 148,578 | 143,336 | - 4 % |
| 8 x 8 matrices | 41,455 | 37,039 | - 11 % |
| CRC-32, bit by bit | 51,369 | 42,664 | - 17 % |
| Collatz | 70,650 | 47,865 | - 32 % |
| the compiler itself, 20 definitions | 243,006 | 310,086 | + 28 % |

`INLINE-MAX` = 31 changes nothing here: none of these programs has a short word of 16 to 31 bytes. It stays at 15, until larger programs run.

**200 random programs** run beside the tests: each is interpreted word by word, where the peephole has nothing to do, and compiled as two words;
both must leave the same stack. `make test SEED=2` takes others. Two sets were right; a kernel with one wrong rule, made to try this, gave 11 errors.

Not tested: an input queue that runs over; a branch that
is too far.

### The tasks, as they are built

`tasks.fs` has flo32's words: `TASK TERMINAL ACTIVATE HALT KILL GET RELEASE HIS USER OPERATOR .TASKS .NAME`; the kernel has `PAUSE STOP WAKE SLEEP UP@` and the
facilities `SCREEN SERIAL KEYS`; in COMPUTER are `MS MILLIS CPU-HZ CYCLES`. flo32's `tasks.md` describes them. An example:

    TASK CLOCK   VARIABLE SECONDS
    : TICKS  CLOCK ACTIVATE  BEGIN 1000 MS  1 SECONDS +!  AGAIN ;   TICKS
    .TASKS

- **PAUSE looks first**: if no other task is awake it comes back at once, 41 ticks with the loop around it. A change to another task takes 113 (`make bench`),
  2.3 us at 50 MHz.
- `n MS` ends with the n-th interrupt of timer 0, so the first millisecond is a part of one, and a task that does `1000 MS` in a loop keeps the pace.
- KEY and EMIT put the task to sleep until UART0's interrupt. **Different from flo32:** a second task that waits for the same looks again at each turn;
  in flo32 it takes the first one's place, which then sleeps on.
- **An error that a task does not catch** stops it, as in flo32. New: it lets go what it owns, and `.TASKS` shows the error:
  `asleep  CLOCK  stopped by error -10`. `ACTIVATE` starts it again. `ACTIVATE` and `HALT` let go what the task owned, too.
- A THROW makes E = 1.
- **Exceptions 7 and 14** keep r0 .. r29, the flags, T and S. The test stores 60 bytes into UART1, whose FIFO has 16, while another task writes all
  registers; and it gives the blitter 41 commands at once.
- The task's name in the user area is the xt of its word, 0 for OPERATOR.
- **The FORTH heap**: `ALLOCATE FREE RESIZE` as in flo32, with 32 bytes in front of each block and data at a multiple of 32. An error is -59, -60, -61. A `TASK` needs
  6.7 KB, a `TERMINAL` 9.2 KB.
- `HERE` is 0 in a task: only OPERATOR compiles.

Tested: 68 tests, and `.TASKS` at the prompt. In the simulation the board's register says 5 MHz, so a millisecond has 5000 ticks. Four mistakes put in on purpose (registers not
taken back, PAUSE with E = 0, the second waiting task as in flo32, a limit not loaded) were all found. Not tested: two tasks with Lisp stacks.

### The card and the blocks, as they are built

`blocks.fs`, all of it in FORTH. In COMPUTER: `SD-INIT SD-READ SD-WRITE SD-BLOCKS SD-CSD SD-CID SD-INFO`, `NOW NOW!`. In FORTH: `BLOCK BUFFER UPDATE SAVE-BUFFERS
EMPTY-BUFFERS FLUSH BLOCKS DAMAGED? LOAD THRU \S ?\S \\S ?\\S LIST LINE NEW-SOURCE TITLE CHAIN SHADOW DOC INDEX`, `[IF] [ELSE] [THEN] [DEFINED] [UNDEFINED]`,
`NEW-VOLUME VOLUME RANGE SET-RANGE STARTUP`, `RECEIVE RECEIVED INSTALL`, `BLK SCR CARD .ERROR`. They do what flo32's `memory.md` and `README.md` say. A new card:

    S" MYCARD" NEW-VOLUME               the volume block with the ranges
    INSTALL                             the kernel into BOOT; on the PC: make install PORT=COM4
    1024 RECEIVE                        source blocks; on the PC: make blocks FB=demo.fb FIRST=1024 PORT=COM4
    1024 LOAD   1024 STARTUP            and COLD LOADs block 1024 from now on

- **A read or a write has three tries**; between them the card is started again. So another card, or one that was stopped in the middle of a block, needs no
  `SD-INIT`; but the buffers still hold the old card's blocks until `EMPTY-BUFFERS`. The CRC that the card sends with each block is not
  checked, as in flo32: source blocks have their own.
- `SD-READ` and `SD-WRITE` give 0 or -33, -34, and want an address that is a multiple of 8.
- **One task at a time** has the card and the buffers: the facility `CARD`. The words take it themselves and let it go, also after an error. While the card looks
  for a block or writes, the other tasks run. So **`BLOCK` may do a `PAUSE`**; its address is good until the task's next `BLOCK` or `PAUSE`.
- `BLK`, `SCR` and the buffer that `UPDATE` means belong to each task. A `TERMINAL` can LOAD, too.
- **A buffer that a LOAD reads is not taken** for another block; each task counts its own LOADs, 4 bits for each buffer (PINS). When all 16 are in use: -275. So LOADs
  nest 16 deep, and 15 deep in the same block.
- **An error in a block says where**: `nosuch ? in block 600 line 5`; line 0 is the first, as in `LIST`. New against flo32. (Only if the
  same line has caught the same error in a block before, it names that place.)
- `EVALUATE` sets BLK to 0 while it runs, as FORTH 2012 wants, so a `//` in its text goes to the end of the text's line, not of the block's.
- **The time** in a source block is `NOW`, the seconds since 2020-01-01. COLD takes it from the real-time clock (`devices.md`); without one it counts from COLD, or from what `NOW!` sets.
- **Over the serial port** a bad image is -263, also when no byte comes for half a second; the rest of it is read and thrown away, so FORTH does not
  interpret it. `send.py` puts a header with load = 0 around a file that is no program; `INSTALL` and the boot loader refuse such a one.
- `NEW-VOLUME` on a card below 256 MB: SOURCE ends where the card ends.
- An error message shows an address only for the exception it is about; before, one that a CATCH had taken could leave its address to the next message.
- `DICT-LIMIT!`, `LISP-LIMIT!` and `NO-SCHEME` are not written yet.

Reading a block takes about 93,000 ticks, 1.9 ms at 50 MHz; 66,000 of them are the bits at 25 MHz.

Tested in simulation, with a model of a card (`../spi/sd_model.v`): 72 tests and 24 typed lines, in two images. Among them a block
that fails four times, no card, a card of the older kind (SDSC), two tasks that use the buffers at once, images with a wrong byte and without
an end. Seven mistakes put in on purpose (a buffer taken from a LOAD,
only one try, a changed block not saved, no facility, ..) were all found. Not tested: a real card; a card that says no to a write; `send.py` with
FORTH at the other end.

### The screen and the keyboard, as they are built

The characters, scrolling and the cursor are in `forth.s`, the rest in `screen.fs` and `keyboard.fs`. In FORTH: `PAGE`, `AT-XY`. In COMPUTER:

| words | |
|---|---|
| `160-COLUMNS`, `80-COLUMNS`, `60-ROWS` | the three sizes: 160 x 45, 80 x 45, and flo32's 80 x 60 with 640 x 480 pixels; a change clears the screen |
| `COLUMNS` ( -- n ), `ROWS` ( -- n ) | the size now |
| `CLS`; `COL`, `ROW` | the whole screen blank; the cursor, two variables |
| `TEXT-WINDOW` ( top rows -- ), `TEXT-WINDOW@` | the rows that scroll and that `PAGE` clears; the others stay as they are |
| `COLOURS` ( -- a ), `INK` ( n -- ), `PAPER` ( n -- ) | the cell without its character, for what is written from now on; two colours of the palette. New: `INK`, `PAPER` |
| `BLINK`, `-BLINK`, `BLINK-RATE` ( n -- ) | |
| `T!` ( c row col ink paper -- ) | a character anywhere, the cursor stays |
| `FONT` ( n f -- ) | the card's font n into font f, 0 .. 7. Font f + 8 is the same with each row twice, for 160 columns: the video unit does that |
| `FRAMES` ( -- a ), `VSYNC` ( -- ) | the pictures since COLD; the task waits for the next one |
| `KEY-DELAY`, `KEY-RATE` ( -- a ) | 500 and 33 ms: when a held key repeats, and how often; `0 KEY-DELAY !`: never |

- **EMIT writes to both**, UART0 and the screen. At column 160 the screen goes on in the next row by itself.
- **After COLD** the screen is clear, green on black (`$A6`, 0, as flo32), and the graphics, the sprites, the copper, the sound and the mouse are off.
- Scrolling writes one row. The text window's OFFSET counts from the next picture on, so for up to 1/60 s the new row is seen at the top.
- **The cursor** flashes while a task waits in KEY. Different from flo32: when another task writes meanwhile, the cursor moves along and leaves no
  flashing cell behind.
- `AT-XY`, `PAGE` and colours are for the screen only; the serial port gets the characters without them.
- **The task KEYBOARD** is made by COLD, from the FORTH heap. It has the US layout; `KEYMAP` is its table, 57 characters without Shift and 57 with it, in the order
  of the USB codes. For another layout, change the bytes. The keypad, the lock keys with their LEDs and the escape sequences are flo32's.
- **KEY? may do a PAUSE**: when nothing has come yet, but KEYBOARD has something to do. So a loop with KEY? and no PAUSE sees the keyboard, too. A program that does
  neither gets the keys later: 63 reports wait, about 30 keys; then only the last state is kept.
- A held key repeats only while the input queue is empty, and stops when the keyboard is pulled out.
- New against flo32: a report "too many keys" is left out, so the keys that stay down do not count as pressed again.
- `SYSTEM`'s `KEYBOARD-ON` starts the task again if an error has stopped it. After `KEYBOARD KILL` there is no way back but COLD.

Tested in simulation: 51 tests, and 19 typed lines, most of them at a keyboard that sends the module's bytes. At the end the bench takes a whole
picture of 1280 x 720 dots, and `test.py` reads the 45 rows back from the dots, with their colours: they are what the serial port got.
Eight mistakes put in on purpose: six were found at once (scrolling without the blank row, GONE ignored, KEY? without its PAUSE, ..), and the
other two (a flashing cell left behind, "too many keys" taken as keys) after two tests had been made sharper.
Not tested: 80 columns as a picture, only its registers and cells; a real keyboard and a real monitor.

The graphics: `graphics.md`; the mouse: `mouse.md`.

### The word lists and the directories, as they are built

**The word lists** are in `wordlists.fs`, as flo32's:

| words | in | |
|---|---|---|
| `FORTH`, `ONLY`, `ALSO`, `PREVIOUS`, `DEFINITIONS`, `ORDER`, `GET-ORDER`, `SET-ORDER` | ROOT | always found, whatever the search order is; so `ONLY` always gets you back |
| `VOCABULARY` ( "name" -- ), `WORDLIST` ( -- wid ), `GET-CURRENT`, `SET-CURRENT`, `.VOC` ( wid -- ) | FORTH | |
| `COMPUTER`, `SYSTEM` | FORTH | the vocabularies of the kernel, each in place of the first of the order |
| `VOC-LINK`, `(VOC)` | SYSTEM | all vocabularies; what one does |

    VOCABULARY GAME   ALSO GAME DEFINITIONS      new words go into GAME
    ONLY FORTH DEFINITIONS                       as after COLD: FORTH, then COMPUTER

- More than 8 word lists are -49; taking the last one out is -50. The order and CURRENT belong to each task.
- Different from flo32: `ORDER` takes a vocabulary's name from its header, so the word list has no copy of it.

**The directories** are the vocabulary FILE, source blocks and not part of the kernel: `make system PORT=COM4`, then `512 RECEIVE`. COLD loads them at
every start. What they do and the layout on the card are flo32's (its `README.md`, "Directories"), so a card can go from one computer to the other.

    MKDIR music   CD music   0 RECEIVE-FILE song.mp3     on the PC: make file FILE=song.mp3 PORT=COM4
    DIR   LS   PWD   CD ..   RUN apps/demo

In FORTH: `DIR LS PWD CD CD.. MKDIR RMDIR RM DELETE ADD-FILE ADD-SOURCE OPEN SET-SIZE RUN FREE-RANGE RECEIVE-FILE .FORMATS -TRAILING`. The helpers are in FILE.

- `LS` takes the next word as a path: `LS CD` lists a directory named CD. So a command behind `LS` alone needs a line of its own.
- `RECEIVED`, and so a received file's length, is a multiple of 8 (flo32: 4).
- An entry is copied before it is shown, because other tasks run while something is printed, and may take the block's buffer.
- `SHOW` shows a picture (JPEG: `picture.md`; flo32's format: `graphics.md`); `PLAY` plays WAV files and flo32's sounds (`sound.md`).
- In `blocks.fs`, for the time of an entry: `DAYS>DATE`, `DATE>DAYS`, `.0R`, `.STAMP`.
- **`CRC32` is in machine code** now. In FORTH it took 115,000 ticks for a block, more than reading the block from the card.

Tested in simulation: 60 tests and 20 typed lines; the simulated card gets FILE as source blocks, and small ranges, so that they run full. Among them a
directory of 65 entries in two blocks, no free block, a damaged directory. Eight mistakes put in on purpose (`ALSO` with the wrong word list, a
removed directory's block not free, a name found by its beginning, ..) were all found. Not tested: a real card; `make file` and `make system` with a board.

### The assembler, as it is built

`assembler.md` describes it for its user. The words are flo32's, the instructions flo64's. How it is made:

- Every instruction is a word that holds its opcode bits and adds its operands to them. A definer such as `3REG:` makes all of one kind, and
  `SERIES` many of them from a list of names, so the 254 instructions need few lines.
- `ASM]` marks HERE as the target of a jump, so a call right before it stays a call at the `;`.
- `LIT,` needs one byte less than `asm.py`'s LIT for some large numbers.

Tested in simulation: 896 tests. For each of the 254 instructions up to four sets of operands, all registers and conditions, and the bytes that
`asm.py` makes of them; 40 random programs that begin anywhere in a line, for the line rule; code words that run; 37 wrong lines that must be refused.
Eight mistakes put in on purpose (a cut that loses a byte, a jump over a line's end, `ASM]` without its mark, ..) were all found.
COLD needs 1.8 million ticks more for it, 0.04 s at 50 MHz.

### The editor, as it is built

`editor.md` describes it. It is flo32's in its keys and colours, written anew for two blocks at a time and 160 columns, with the mouse.
It is the first part of the kernel that uses `CODE`.

Tested in simulation: 43 tests, most of them of several keys: what is then on the screen, in the copies and on the card; and EDIT from the USB keyboard. Among
them a damaged block, a missing shadow block, blocks that must not be edited, and the screen as it was before, also with 80 columns and a text window. Eight mistakes put in
on purpose were all found; one of them only by a test added for it (F3 on the source block threw away the changes on the other one).
Not tested: a real card, monitor and keyboard.

## The steps

Each is tested in simulation before the next one.

1. **Done** (2026-12-27): the assembler, HEAD, the threads (`../computer/computer.md`, "The assembler").
2. **Done** (2026-12-27): the core: COLD, UART0, exceptions, QUIT, numbers, `(FIND)`, the compiler without the peephole, control structures, `CREATE DOES>`,
   CATCH and THROW; with tests of every word ("The core, as it is built").
3. **Done** (2026-12-27): the peephole and short colon words; the same tests, and the counters before and after ("The peephole, as it is built").
4. **Done** (2026-12-27): the tasks, timer 0, `MS`, exceptions 7 and 14, and the FORTH heap, from which the tasks have their memory ("The tasks, as
   they are built").
5. **Done** (2026-12-27): the card, blocks, `LOAD`, the volume, `INSTALL` ("The card and the blocks, as they are built").
6. **Done** (2026-12-28): the screen, the keyboard ("The screen and the keyboard, as they are built").
7. **Done** (2026-12-28): the word lists and the directories ("The word lists and the directories, as they are built"), the
   assembler in FORTH (`assembler.md`), and the block editor with `LIST+` (`editor.md`).
8. **Done** (2026-12-28): floats, `PERF` ("The floats, as they are built").
9. The devices' words, then the apps, guarded. **Done** (2026-12-28): the graphics (`graphics.md`), the sound (`sound.md`), the mouse (`mouse.md`), the serial devices with the timers, the interrupt inputs and the clock (`devices.md`), the network (`net.md`), later the JPEG pictures (`picture.md`, 2026-12-31), the apps from the flo32 (`apps.md`), among them Scheme (`scheme.md`) and the GUI LCARS (`lcars.md`).

## The floats, as they are built

`float.md` describes them for their user. How they are made:

- **The interpreter** asks `NUMBER?` first. What it does not know goes to the word in `'FLOAT` ( a n -- 0 | x 1 ), which `float.fs` sets to `FLOAT?`: so
  `forth.s` knows nothing of floats, and the text before `float.fs` compiles without them.
- **Reading and printing** are exact: `BIG` is a whole number of up to 128 cells, multiplied and divided by powers of ten 10^19 at a time; `STICKY` remembers whether
  anything was cut off below, which decides at a half. `PACK` makes a float of 64 bits and an exponent, also a denormal one.
  Of a number with some 790 digits and more the rest goes only into `STICKY`. `SHORTEST` tries 15, 16 and 17 digits and reads them back. The three words use the same variables
  and do no `PAUSE`, so tasks do not disturb each other.
- **The functions** use fdlibm's polynomials. `LN2` gives the logarithm as the sum of two floats, thanks to `FMA`; so `FLOG` is right for powers of ten, and
  `F**` stays exact for large exponents. `REDUCE` takes an angle modulo pi/2 with whole numbers: it multiplies by those 256 bits of 2/pi that matter.
- `FLOOR` and its like convert to a cell and back, but leave a float from 2^52 on as it is.
- Errors come from real instructions: `FLN` of 0 divides by 0. So `FTRAPS` works for functions without another flag. `FEXP` multiplies in two steps, so that
  a result too big is one for the processor too.

Tested: 387 checks of reading, printing, arithmetic, errors and `PERF`, and 425 of the functions. Of eight mistakes put in on purpose seven were found at once; for the
eighth, `FLOG` without the second part of 1/ln 10, the test had to become stricter: `FLN` and `FLOG` must now give the nearest float.

## Decided

By the user, 2026-12-27:

| | |
|---|---|
| the dictionary | 32 threads, as flo32 |
| names for 32 and 16 bits | `W@` = 32, `H@` = 16, as flo64's instructions |
| the assembler | `asm.py`, extended; the C# toolchain is not needed for the kernel |
| the screen | 160 x 45; a source block and its shadow block can be shown together |
| the card's layout | flo32's |
| float exceptions | both: a flag decides whether an error THROWs or gives infinity or NaN |
| the memory | as proposed, but with a dictionary of 128 MB |
