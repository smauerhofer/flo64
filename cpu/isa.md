# flo64 instruction set

**Status: route confirmed (2026-12-11): flo32 widened.** Nothing is built yet. Points marked
**[assumption]** are choices made for this draft that Stefan has not confirmed.

## Where it comes from

flo64 is **flo32's instruction set, widened to 64 bits** (confirmed by Stefan,
2026-12-11). The opcode bytes, the operand bytes, the
stack registers T, S, R, L and the pipeline stay as in `flo32/cpu/isa.md`. This file
lists what is the same, then every change, then the whole opcode table for flo64.
For the long description of an opcode that this file does not change, read its
section in `flo32/cpu/isa.md` with the substitutions of "What changes" applied
(4 bytes a word becomes 8 bytes a cell, bit 31 becomes bit 63, and so on).

Why widen flo32 instead of starting again:

- flo32 already fits the project's rules: 1 to 4 byte opcodes with the length in the
  top 2 bits of byte 0, and 32 general registers.
- Its FORTH kernel (subroutine threaded, with inlining), its Scheme, its toolchain
  (`flo32as`, `flo32ld`, ...) and its five pipeline stages all run on the board.
  flo64 can take each of them over and change only what 64 bits changes.

## The project's rules, and how flo64 meets them

| rule | in flo64 |
|------|----------|
| registers are 64 bits | every register is 64 bits: r0 .. r31, T, S, R, L, PSP, RSP, FP, LSP, TMPL, TMPH, the limits, VEC, HLIM, ST (bits 63..6 of ST read 0) |
| 32 x 64-bit register file | r0 .. r31, 64 bits each; T, S, R, L next to them, as in flo32 |
| opcodes of 1 to 4 bytes, length in the top 2 bits of byte 0 | unchanged from flo32 (below) |
| 32-bit memory interface | the SDRAM is 32 bits wide; the cache talks to it 32 bits a tick **[assumption: "memory interface" means the SDRAM side; the processor's data port to the cache is 64 bits, one cell an access]** |
| 256-bit cache lines | a line is 32 bytes, aligned to 32: one burst of 8 SDRAM columns. Fetch reads a whole line at once |

## Format

Unchanged from flo32. An instruction is 1 to 4 bytes, little-endian: the first byte
is the one at the PC, and it is the opcode byte:

    bit   7 6    5 4 3 2 1 0
          size   opcode

| size bits | length  | opcode bytes |
|-----------|---------|--------------|
| 00        | 1 byte  | 0x00 .. 0x3F |
| 01        | 2 bytes | 0x40 .. 0x7F |
| 10        | 3 bytes | 0x80 .. 0xBF |
| 11        | 4 bytes | 0xC0 .. 0xFF |

The operand bytes are as in flo32: byte 1 the destination register (bits 5..0) and
opx (bits 7..6), byte 2 source register 1, byte 3 source register 2. A register is
selected with 6 bits: bit 5 = 0 for r0 .. r31, 1 for a special register. 0x00 is NOP.

## Data

- A **cell** is 64 bits, 8 bytes: the size of a register, of a stack entry, of a
  FORTH cell, of a return address.
- Sizes in memory: byte (8), halfword (16), **word (32)**, **cell (64)**.
  Little-endian.
- Alignment as in flo32: memory access clears the low address bits of a halfword,
  word or cell (1, 2 or 3 bits), so the memory always sees an aligned address
  **[assumption: no misaligned-address exception yet; flo32 has none either]**.

## Addresses

The PC and every address are 64 bits. The machine decodes 32 of them: an address is
**the low 32 bits, sign-extended** to 64 ("canonical"). So the top half of the 32-bit
map lands at the top of the 64-bit space, and a 16-bit or 24-bit constant (LIT16,
LIT24) reaches the I/O and the block RAM directly. **[assumption]**

| addresses (64 bits)                       | what |
|-------------------------------------------|------|
| 0x0000_0000_0000_0000 - 0x0000_0000_007F_FFFF | SDRAM, 8 MB, through the cache |
| 0xFFFF_FFFF_F000_0000 - 0xFFFF_FFFF_F000_3FFF | block RAM, 16 KB: the boot loader (a line wide, 8 blocks hold 16 KB as cheaply as 8) |
| 0xFFFF_FFFF_FFFF_0000 - 0xFFFF_FFFF_FFFF_FFFF | I/O, 64 KB (64 bits wide, as the data port: every load and store size works there; flo32's devices adapted to it) |
| anything else, and every non-canonical address | nothing: reads 0, writes ignored (as flo32) |

    LIT16 -0x10000      ; T = 0xFFFF_FFFF_FFFF_0000, the first I/O address (3 bytes)

After reset the PC is 0xFFFF_FFFF_F000_0000: the processor boots from the block RAM,
which loads the FORTH kernel from the SD card into the SDRAM at 0 and starts it (as
flo32's boot loader, `flo32/computer/boot.s`).

## What changes from flo32

### Width

- Every register, the ALU and the flags are 64 bits. N is bit 63, C the carry out of
  bit 63, V the signed overflow at 64 bits. Where flo32 sets V from bit 30 (AND, OR,
  XOR, INV, ANDR .. XORR, AND2 .., AND3 ..), flo64 takes bit 62.
- ROLC and RORC rotate 65 bits (T and C). ASL, ASR, LSR keep / fill bit 63.
- MUL and SMUL give a 128-bit product in {S, T}. MULS and DIVS are single steps of a
  64 x 64 multiply and a 128 / 64 divide (64 steps each), on {T, TMPL} / {C, T, TMPL}.
  The ALU's double-width shifts work on {TMPH, TMPL}, 128 bits.
- CLZ gives 64 for 0; ABS sets V for 0x8000_0000_0000_0000.
- The register shifts (LSL2 .., LSL3 ..) take the count from bits 5..0 of the source.

### Cells instead of words

- The stacks (PSP, RSP, LSP and their interrupt banks) move by 8 bytes. ENTER n
  reserves n **cells** (8n bytes).
- INCW, DECW, INCWR, DECWR step by 8, and are renamed **INCC, DECC, INCCR, DECCR**
  (cell). The assembler keeps the old names as aliases, so FORTH sources move over
  unchanged.
- Loads and stores: byte 1 bits 7..6 of LDR / STR / LDR3 / STR3 are the size. 11 was
  free in flo32 and is now the cell:

  | bits 7..6 | flo32 | flo64 |
  |-----------|-------|-------|
  | 00 | byte (LDRB) | byte (LDRB, LDRSB) |
  | 01 | halfword (LDRH) | halfword (LDRH, LDRSH) |
  | 10 | word (LDR) | **word, 32 bits (LDRW, LDRSW)** |
  | 11 | free | **cell, 64 bits (LDR, STR)** |

  So **LDR / STR without a suffix always move a whole register**: in flo32 a word, in
  flo64 a cell. Byte 2 bit 7 (signed) now also applies to a word (LDRSW).

### Constants

- LIT8, LIT16, LIT24 sign-extend to 64 bits.
- LITH (0x45) still writes T[31:24], and now also sets T[63:32] to copies of the new
  bit 31. So LIT24 + LITH still load any **signed 32-bit** value, as in flo32, in 6
  bytes.
- **LITX (0xC7, new):** T = (T << 24) | u24, the 24-bit unsigned constant in bytes 1
  .. 3. Any 64-bit constant takes LIT16 + LITX + LITX (16 + 24 + 24 bits, 11 bytes):

      LIT16 0x0123          ; T = 0x0123
      LITX  0x456789        ; T = 0x0123_4567_89
      LITX  0xABCDEF        ; T = 0x0123_4567_89AB_CDEF

### Shifts by a constant

- SHI (0x47) keeps its layout (op in byte 1 bits 7..5, count 0 .. 31 in bits 4..0).
- **SHIH (0x4D, new):** the same, with count + 32: 32 .. 63. The assembler picks SHI
  or SHIH from the count (`LSLI 40` is SHIH).

### Jumps inside a line

A line is now 32 bytes. CJMPL (0x41) and UNEXT (0x48) keep their 4-bit offset and jump
within the **aligned 16-byte half** of the line they are in: PC[3:0] = the offset,
PC[63:4] stay. Their encoding and the assembler's rule are those of flo32. **[assumption;
the other choice is to make the offset 5 bits by taking a bit from the condition]**

### The line boundary rule

As in flo32, with 32-byte lines: fetch sees one line at a time; bytes past the end of
the line are read as 0, so an instruction may cross into the next line only if the
bytes it puts there are 0, otherwise the assembler pads with NOPs. With lines twice as
long, padding is needed half as often.

### Interrupts and exceptions

- The vector table is unchanged: INTR n and EXC n jump to VEC + 4n, VEC 1 KB aligned.
  Each entry holds a 4-byte jump (JMPL, ±8 MB, the whole SDRAM).
- A device's INTR saves the old I in **bit 32** of the return address (flo32: bit 31,
  which a 64-bit address needs). RTI: PC = R[31:0] sign-extended, I = R[32].
- Return addresses on the stacks are cells.

### LISP

- A value is a cell; the low 2 bits stay the tag (00 fixnum, 01 cons, 10 object, 11
  immediate). A fixnum holds 62 bits. **[assumption: 2 tag bits, as flo32]**
- A cons cell is 16 bytes, 16-aligned: car at the cell, cdr 8 bytes after it. With
  the tag: CAR reads T - 1, CDR T + 7; CONS steps L by 16.
- LPUSH / LPOP move LSP by 8.

### Trimmed to save LUTs (decided 2026-12-11)

The 64-bit execute stage came out at twice flo32's size, so four parts were made
smaller. Measured in `stage3` (yosys 0.33, `-nowidelut`): from 8,181 to 7,443 LUT, from
1,338 to 986 ALU cells, from 1,975 to 1,655 flip-flops.

- **The stack limits are 32 bits** (PSPL, PSPH, RSPL, RSPH, LSPL, LSPH and the
  interrupts' set). They read as 0 above bit 31, and the checks compare bits 31..3 of
  the pointers: the stacks live in the 8 MB of SDRAM. (Before: about 1,100 LUT and
  550 ALU cells more.)
- **MIN2 .. MAXU2, MIN3 .. MAXU3 and ABS are two steps** of the sequencer: a compare,
  then a select in execute. Their flags are now those of the compare (C Z N V), not Z
  and N of the result. The opcodes and their operands do not change.

      MIN  dst, a, b:  CMP a, b;   dst = GT ? b : a      (MAX: LT, MINU: HI, MAXU: CC)
      ABS  dst, src:   CMP src, 0; dst = MI ? 0 - src : src

- **MUL and SMUL are two steps**: the on-chip multipliers' output registers hold the
  four 32 x 32 products a tick, the second step adds them. This is for the clock, not
  the size.
- CLZ and PCNT stay in the ALU: at 64 bits they cost about 80 LUT.
- The register file r0 .. r31 is in block RAM (decode; invisible to programs).

### Not changed

Every other opcode, its operand bytes and its flags, the special registers and their
selectors, the sequences (ROT, DROT two steps, CONS four), the stack limits and their
exceptions 8 .. 13, the interrupt stacks.

## Opcodes

Changes against flo32 are in the operation text; **new** marks the two new opcodes.

| opcode | length | mnemonic | operation |
|--------|--------|----------|-----------|
| 0x00   | 1      | NOP      | no operation |
| 0x01   | 1      | RET      | PC = R, pop the return stack into R |
| 0x02   | 1      | DUP      | push S onto the parameter stack, then S = T |
| 0x03   | 1      | DROP     | T = S, then pop the parameter stack into S |
| 0x04   | 1      | SWAP     | exchange S and T |
| 0x05   | 1      | OVER     | push S onto the parameter stack, then exchange S and T |
| 0x06   | 1      | DIP      | push S onto the parameter stack; S and T unchanged |
| 0x07   | 1      | NIP      | pop the parameter stack into S; T unchanged |
| 0x08   | 1      | TUCK     | push T onto the parameter stack; S and T unchanged |
| 0x09   | 1      | DRIP     | pop the parameter stack into T; S unchanged |
| 0x0A   | 1      | PUSH     | push R onto the return stack, R = T |
| 0x0B   | 1      | POP      | T = R, pop the return stack into R |
| 0x0C   | 1      | PUSHS    | push R onto the return stack, R = S |
| 0x0D   | 1      | POPS     | S = R, pop the return stack into R |
| 0x0E   | 1      | ROT      | ( a b c -- b c a ), two steps |
| 0x0F   | 1      | DROT     | ( a b c -- c a b ), Forth's -ROT, two steps |
| 0x10   | 1      | ADD      | T = S + T, pop the parameter stack into S; flags C Z N V |
| 0x11   | 1      | ADC      | T = S + T + C, pop the parameter stack into S; flags C Z N V |
| 0x12   | 1      | SUB      | T = S - T, pop the parameter stack into S; flags C Z N V (6502) |
| 0x13   | 1      | SBC      | T = S - T - (1 - C), pop the parameter stack into S; flags C Z N V (6502) |
| 0x14   | 1      | CSUB     | T = T - S if that needs no borrow, else T unchanged; flags C Z N V |
| 0x15   | 1      | DIVS     | one step of a 128 / 64 division on {C, T, TMPL} by S: subtract if it fits, then shift; flag C |
| 0x16   | 1      | MUL      | {S, T} = S * T, unsigned, 128 bits (S = high cell, T = low cell); flags Z N **flo64: two steps** |
| 0x17   | 1      | SMUL     | {S, T} = S * T, signed, 128 bits (S = high cell, T = low cell); flags Z N **flo64: two steps** |
| 0x18   | 1      | AND      | T = S & T, pop the parameter stack into S; flags C Z N V (V = bit 62) |
| 0x19   | 1      | OR       | T = S \| T, pop the parameter stack into S; flags C Z N V (V = bit 62) |
| 0x1A   | 1      | XOR      | T = S ^ T, pop the parameter stack into S; flags C Z N V (V = bit 62) |
| 0x1B   | 1      | INV      | T = ~T (invert all bits); flags Z N V (V = bit 62), C unchanged |
| 0x1C   | 1      | NEG      | T = 0 - T; flags C Z N V (6502) |
| 0x1D   | 1      | MULS     | one step of a 64 x 64 multiply on {T, TMPL} by S: add if TMPL[0], then shift right; no flags |
| 0x1E   | 1      | CMP      | flags of S - T as SUB (C Z N V, 6502); S, T and the stacks unchanged |
| 0x1F   | 1      | EXEC     | exchange R and PC: PC = R, R = the next instruction |
| 0x20   | 1      | ASL      | T = T << 1, bit 63 kept; flags C Z N V (V = 2* overflows) |
| 0x21   | 1      | ASR      | T = T >> 1, bit 63 kept; flags C Z N V (C = the bit out, V = 0) |
| 0x22   | 1      | LSL      | T = T << 1, 0 into bit 0; flags C Z N V (C = the bit out, V as ASL) |
| 0x23   | 1      | LSR      | T = T >> 1, 0 into bit 63; flags C Z N V (C = the bit out, V = 0) |
| 0x24   | 1      | ROL      | T rotated left by 1; flags C Z N V (C = the bit rotated, V = 0) |
| 0x25   | 1      | ROR      | T rotated right by 1; flags C Z N V (C = the bit rotated, V = 0) |
| 0x26   | 1      | ROLC     | T rotated left through C (65 bits); flags C Z N V (V = 0) |
| 0x27   | 1      | RORC     | T rotated right through C (65 bits); flags C Z N V (V = 0) |
| 0x28   | 1      | INC      | T = T + 1; flags C Z N V (as ADD) |
| 0x29   | 1      | DEC      | T = T - 1; flags C Z N V (as SUB, 6502: C = no borrow) |
| 0x2A   | 1      | INCC     | T = T + 8 (the next cell); flags C Z N V (as ADD). **flo64: renamed** (INCW is an alias) |
| 0x2B   | 1      | DECC     | T = T - 8 (the cell before); flags C Z N V (as SUB). **flo64: renamed** (DECW is an alias) |
| 0x2C   | 1      | CAR      | T = the cell at T - 1 (the car of a cons: tag 01); no flags |
| 0x2D   | 1      | CDR      | T = the cell at T + 7 (the cdr); no flags |
| 0x2E   | 1      | RPLACA   | the cell at T - 1 = S (set the car); the stack unchanged |
| 0x2F   | 1      | RPLACD   | the cell at T + 7 = S (set the cdr); the stack unchanged |
| 0x30   | 1      | LEAVE    | RSP = FP, then pop FP from the return stack (FP = R, R = pop); drops ENTER's frame |
| 0x31   | 1      | CONS     | ( car cdr -- cell ): a 16-byte cell at L, L = L + 16, four steps; if L > HLIM: exception 4 |
| 0x32   | 1      | TADD     | as ADD; V also when S or T is not a fixnum (low bits not 00); flags C Z N V |
| 0x33   | 1      | TSUB     | as SUB; V also when S or T is not a fixnum; flags C Z N V |
| 0x34   | 1      | LPUSH    | push T onto the Lisp stack (the cell at LSP = T, LSP = LSP - 8), then DROP; two steps |
| 0x35   | 1      | LPOP     | DUP, then pop the Lisp stack into T (LSP = LSP + 8, T = the cell at LSP); two steps |
| 0x36   | 1      | RTI      | the end of an interrupt handler: PC = R[31:0] sign-extended, I = R[32], E = 1, pop the return stack into R. **flo64: I moves from bit 31 to bit 32** |
| 0x37   | 1      | WAIT     | wait until a device asks for an interrupt (whatever E is), then go on; with E = 1 the interrupt is taken right after |
| 0x38   | 1      | PUSHF    | push R onto the return stack, R = ST (the flags, E and I) |
| 0x39   | 1      | POPF     | ST = R, the flags and E (bit 4; not I); pop the return stack into R |
| 0x3A   | 1      | RDUP     | push R onto the return stack; R stays (DUP for the return stack) |
| 0x3B   | 1      | RDROP    | pop the return stack into R (DROP for the return stack) |
| 0x40   | 2      | LIT8     | T = an 8-bit signed constant (byte 1) |
| 0x41   | 2      | CJMPL    | if the condition (byte 1 bits 7..4) holds: PC[3:0] = byte 1 bits 3..0 (a jump within the aligned 16-byte half of the line) |
| 0x42   | 2      | JSRS     | call: push R onto the return stack, R = the next instruction, jump to it + an 8-bit signed offset |
| 0x43   | 2      | JMPS     | jump to the next instruction + an 8-bit signed offset (JSRS + 1: nothing pushed, R unchanged) |
| 0x44   | 2      | INCR     | byte 1 = 00 reg: reg = reg + 1; flags C Z N V |
| 0x44   | 2      | DECR     | byte 1 = 10 reg: reg = reg - 1; flags C Z N V (6502) |
| 0x44   | 2      | INCCR    | byte 1 = 01 reg: reg = reg + 8; flags C Z N V (alias INCWR) |
| 0x44   | 2      | DECCR    | byte 1 = 11 reg: reg = reg - 8; flags C Z N V (6502) (alias DECWR) |
| 0x45   | 2      | LITH     | T[31:24] = an 8-bit constant (byte 1), T[63:32] = copies of the new bit 31; T[23:0], the stacks and the flags stay. **flo64: sign-extends** |
| 0x46   | 2      | ENTER    | push FP onto the return stack (push R, R = FP), FP = RSP, RSP = RSP - 8n (n cells: byte 1, unsigned) |
| 0x47   | 2      | LSLI .. RORI | SHI: T shifted / rotated by a constant 0 .. 31 (byte 1: op in bits 7..5, count in 4..0); flags C Z N V |
| 0x48   | 2      | UNEXT    | if R != 0: R = R - 1 and jump within the 16-byte half line (PC[3:0] = byte 1 bits 3..0); else drop R; no flags |
| 0x49   | 2      | INTR     | interrupt n (byte 1, 0 .. 255): push R onto the return stack, R = the next instruction, jump to VEC + 4n |
| 0x4A   | 2      | EXC      | exception n (byte 1): push R onto the return stack, R = this instruction, jump to VEC + 4n |
| 0x4B   | 2      | SET      | byte 1 = cond (7..4), 0 (3..1), 0 (0): T = -1 if the condition holds, else 0; no flags |
| 0x4B   | 2      | SETB     | as SET with byte 1 bit 0 = 1: T = 1 if the condition holds, else 0 |
| 0x4C   | 2      | MOVR     | copy T into a register (r0 .. r31, S, R, L, PSP, RSP, FP, PC, TMPL, TMPH, ST, HLIM, VEC, the stack limits, the i-names), or a register into T |
| 0x4D   | 2      | LSLI .. RORI (count 32 .. 63) | **flo64, new**: SHIH: as SHI (0x47), the count is byte 1 bits 4..0 + 32; flags C Z N V |
| 0x50   | 2      | ADDR     | add T to a register, or a register to T (the register named as in MOVR); flags C Z N V |
| 0x51   | 2      | ADCR     | as ADDR, with the carry: + C; flags C Z N V |
| 0x52   | 2      | SUBR     | T = T - register, or register = register - T (as ADDR); flags C Z N V (6502) |
| 0x53   | 2      | SBCR     | as SUBR, with the borrow: - (1 - C); flags C Z N V (6502) |
| 0x54   | 2      | ANDR     | T = T & register, or register = register & T (as ADDR); flags Z N V (V = bit 62), C unchanged |
| 0x55   | 2      | ORR      | as ANDR, with \|; flags Z N V (V = bit 62), C unchanged |
| 0x56   | 2      | XORR     | as ANDR, with ^; flags Z N V (V = bit 62), C unchanged |
| 0x57   | 2      | CMPR     | flags of the destination - the other (T - register, or register - T) as SUB; nothing written |
| 0x7F   | 2      | CLRC, SETC | EXT, byte 1 = 0x00 / 0x01: C = 0 / 1; the other flags stay |
| 0x7F   | 2      | CLRZ, SETZ | EXT, byte 1 = 0x02 / 0x03: Z = 0 / 1 |
| 0x7F   | 2      | CLRN, SETN | EXT, byte 1 = 0x04 / 0x05: N = 0 / 1 |
| 0x7F   | 2      | CLRV, SETV | EXT, byte 1 = 0x06 / 0x07: V = 0 / 1 |
| 0x7F   | 2      | CLRE, SETE | EXT, byte 1 = 0x08 / 0x09: E = 0: no interrupts from devices / E = 1: interrupts from devices on |
| 0x80   | 3      | LIT16    | T = a 16-bit signed constant (bytes 1, 2) |
| 0x81   | 3      | CBR      | if the condition (byte 1 bits 7..4) holds: jump to the next instruction + a 12-bit signed offset |
| 0x82   | 3      | JSR      | call, as JSRS, with a 16-bit signed offset |
| 0x83   | 3      | JMP      | jump, as JMPS, with a 16-bit signed offset (JSR + 1) |
| 0x84   | 3      | LDR      | load: reg = memory at the address in a register; byte 1 bits 7..6 the size (LDRB 00, LDRH 01, LDRW 10, **LDR 11: the 64-bit cell**), byte 2 bit 7 signed (LDRSB, LDRSH, LDRSW); no flags |
| 0x85   | 3      | STR      | store: memory at the address in a register = reg; the size as LDR (STRB, STRH, STRW, STR); no flags |
| 0x86   | 3      | ENTER2   | ENTER with a 16-bit unsigned n cells (bytes 1, 2) |
| 0x87   | 3      | TTAG     | Z = ((T & mask) == value), mask byte 1, value byte 2 (the low 8 bits of T); only Z changes |
| 0x88   | 3      | NEXT2    | if reg != 0 (byte 1): reg = reg - 1 and jump to the next instruction + an 8-bit signed offset (byte 2); else for R drop R; no flags |
| 0x89   | 3      | ABS      | byte 1 = 00 dst: dst = \|src\| (byte 2), 0x8000_0000_0000_0000 stays; **flo64: two steps, flags C Z N V of src - 0** |
| 0x89   | 3      | CLZ      | byte 1 = 01 dst: dst = the number of leading 0 bits of src (64 for 0); flags Z N |
| 0x89   | 3      | PCNT     | byte 1 = 10 dst: dst = the number of 1 bits of src; flags Z N |
| 0x8A   | 3      | ADDI2    | byte 1 = 00 reg: reg = reg + a signed 8-bit constant (byte 2); flags C Z N V |
| 0x8A   | 3      | CMPI2    | byte 1 = 01 reg: the flags of reg - the constant, as CMP; nothing written |
| 0x8B   | 3      | SET2     | byte 1 = 00 reg, byte 2 = cond (7..4), 0 (3..1), 0 (0): reg = -1 if the condition holds, else 0 (TZ: reg == 0); no flags |
| 0x8B   | 3      | SETB2    | as SET2 with byte 2 bit 0 = 1: reg = 1 or 0 |
| 0x8C   | 3      | MOV2     | byte 1 bit 7 = 0: dst = src, any two registers; no flags |
| 0x8C   | 3      | MOVI2    | byte 1 bit 7 = 1: dst = a signed 8-bit constant (byte 2); no flags |
| 0x90   | 3      | ADD2     | dst = dst + src: any two registers (byte 1 the destination and source 1, byte 2 source 2); flags C Z N V |
| 0x91   | 3      | ADC2     | dst = dst + src + C, as ADD2; flags C Z N V |
| 0x92   | 3      | SUB2     | dst = dst - src, as ADD2; flags C Z N V (6502) |
| 0x93   | 3      | SBC2     | dst = dst - src - (1 - C), as ADD2; flags C Z N V (6502) |
| 0x94   | 3      | AND2     | dst = dst & src, as ADD2; flags Z N V (V = bit 62), C unchanged |
| 0x95   | 3      | OR2      | dst = dst \| src, as ADD2; flags Z N V (V = bit 62), C unchanged |
| 0x96   | 3      | XOR2     | dst = dst ^ src, as ADD2; flags Z N V (V = bit 62), C unchanged |
| 0x97   | 3      | CMP2     | flags of dst - src as SUB; nothing written |
| 0x98   | 3      | LSL2     | dst = dst << src[5:0] (byte 1 dst, byte 2 src: r0 .. r31, T, S, R, L); flags as LSLI |
| 0x99   | 3      | LSR2     | dst = dst >> src[5:0], 0s in; flags as LSRI |
| 0x9A   | 3      | ASR2     | dst = dst >> src[5:0], the sign kept; flags as ASRI |
| 0x9B   | 3      | ROL2     | dst rotated left by src[5:0]; flags as ROLI |
| 0x9C   | 3      | ROR2     | dst rotated right by src[5:0]; flags as RORI |
| 0xA0   | 3      | MIN2     | dst = the smaller of dst, src (signed); **flo64: two steps, flags C Z N V of dst - src** |
| 0xA1   | 3      | MAX2     | dst = the larger of dst, src (signed); **flo64: two steps, flags of dst - src** |
| 0xA2   | 3      | MINU2    | dst = the smaller of dst, src (unsigned); **flo64: two steps, flags of dst - src** |
| 0xA3   | 3      | MAXU2    | dst = the larger of dst, src (unsigned); **flo64: two steps, flags of dst - src** |
| 0xC0   | 4      | LIT24    | T = a 24-bit signed constant (bytes 1 .. 3) |
| 0xC1   | 4      | CBRL     | if the condition (byte 1 bits 7..4) holds: jump to the next instruction + a 20-bit signed offset |
| 0xC2   | 4      | JSRL     | call, as JSRS, with a 24-bit signed offset |
| 0xC3   | 4      | JMPL     | jump, as JMPS, with a 24-bit signed offset (JSRL + 1) |
| 0xC4   | 4      | LDR3     | load from base + offset (byte 3: an offset register, or with byte 2 bit 6 a signed 8-bit offset); sizes and signed as LDR (LDRB3, LDRSB3, LDRH3, LDRSH3, LDRW3, LDRSW3, LDR3); no flags |
| 0xC5   | 4      | STR3     | store to base + offset, as LDR3 (STRB3, STRH3, STRW3, STR3); no flags |
| 0xC6   | 4      | ENTER3   | ENTER with a 24-bit unsigned n cells (bytes 1 .. 3) |
| 0xC7   | 4      | LITX     | **flo64, new**: T = (T << 24) \| a 24-bit unsigned constant (bytes 1 .. 3); the stacks and the flags stay |
| 0xC8   | 4      | NEXT3    | NEXT2 with a 16-bit signed offset (bytes 2, 3) |
| 0xD0   | 4      | ADD3     | dst = src1 + src2: any three registers (byte 1 the destination, byte 2 source 1, byte 3 source 2); flags C Z N V |
| 0xD1   | 4      | ADC3     | dst = src1 + src2 + C, as ADD3; flags C Z N V |
| 0xD2   | 4      | SUB3     | dst = src1 - src2, as ADD3; flags C Z N V (6502) |
| 0xD3   | 4      | SBC3     | dst = src1 - src2 - (1 - C), as ADD3; flags C Z N V (6502) |
| 0xD4   | 4      | AND3     | dst = src1 & src2, as ADD3; flags Z N V (V = bit 62), C unchanged |
| 0xD5   | 4      | OR3      | dst = src1 \| src2, as ADD3; flags Z N V (V = bit 62), C unchanged |
| 0xD6   | 4      | XOR3     | dst = src1 ^ src2, as ADD3; flags Z N V (V = bit 62), C unchanged |
| 0xD7   | 4      | CMP3     | flags of src1 - src2 as SUB, and dst = those flags {V, N, Z, C} (bits 3..0, 0 above) |
| 0xD8   | 4      | LSL3     | dst = src1 << src2[5:0] (byte 1 dst, byte 2 src1, byte 3 src2: r0 .. r31, T, S, R, L); flags as LSLI |
| 0xD9   | 4      | LSR3     | dst = src1 >> src2[5:0], 0s in |
| 0xDA   | 4      | ASR3     | dst = src1 >> src2[5:0], the sign kept |
| 0xDB   | 4      | ROL3     | dst = src1 rotated left by src2[5:0] |
| 0xDC   | 4      | ROR3     | dst = src1 rotated right by src2[5:0] |
| 0xE0   | 4      | MIN3     | dst = the smaller of src1, src2 (signed); **flo64: two steps, flags C Z N V of src1 - src2** |
| 0xE1   | 4      | MAX3     | dst = the larger of src1, src2 (signed); **flo64: two steps, flags of src1 - src2** |
| 0xE2   | 4      | MINU3    | dst = the smaller of src1, src2 (unsigned); **flo64: two steps, flags of src1 - src2** |
| 0xE3   | 4      | MAXU3    | dst = the larger of src1, src2 (unsigned); **flo64: two steps, flags of src1 - src2** |

Free for later: 1-byte 0x3C .. 0x3F; 2-byte 0x4E, 0x4F, 0x58 .. 0x7E; 3-byte 0x8D ..
0x8F, 0x9D .. 0x9F, 0xA4 .. 0xBF; 4-byte 0xC9 .. 0xCF, 0xDD .. 0xDF, 0xE4 .. 0xFF.

## Open points

- A misaligned-address and an unmapped-address exception (free numbers 5 .. 7, 14, 15).
- LDR3 / STR3's 8-bit offset is in bytes: ±16 cells. Scaling it by the size would
  reach ±128 cells, at the cost of flo32 compatibility of the encoding.
- 3 tag bits for LISP (cells are 8-aligned) instead of 2.
