# The assembler in FORTH

The vocabulary **ASSEMBLER** (`asm.fs`), after flo32's. It is part of the kernel: COLD compiles it, so it is there after every start. Its
instructions are all those of `../cpu/isa.md`, written the FORTH way: the operands first, then the mnemonic with a comma.

| word | what |
|---|---|
| `CODE name ... END-CODE` | a word in machine code; its code ends with `RET,` or a jump |
| `CODE name ... END-INLINE` | the same, with the `RET` added; its callers get a copy of the code, at most 31 bytes |
| `: name ... [ASM ... ASM] ... ;` | machine code in the middle of a colon word |

They put ASSEMBLER first in the search order and take it out again. In between FORTH's words are still found, behind ASSEMBLER's: `HERE`,
`'`, numbers, constants, any arithmetic for an operand.

## Examples

    CODE 3* ( n -- 3n )           // copied into its callers: no call
        R0 T MOVR,  1 LSLI,  T R0 ADDR,
    END-INLINE

    CODE SUM ( a n -- sum )       // the sum of the n cells at a
        R0 T MOVR,  DROP,         // r0 = n
        R1 T MOVR,  0 LIT,        // r1 = a, T = 0
        BEGIN, R0 0 CMPI2, NE WHILE,
            R2 R1 LDR,  T R2 ADDR,  R1 INCWR,  R0 DECR,
        REPEAT,
        RET,
    END-CODE

    VARIABLE HITS
    CODE HIT ( -- )               // HITS + 1
        R0 HITS LDA,              // r0 = the variable's address
        R1 R0 LDR,  R1 INCR,  R1 R0 STR,
        RET,
    END-CODE

    CODE 2EMIT ( c -- )           // the character twice
        DUP,  ' EMIT CALL,        // a call of a FORTH word
        ' EMIT GOTO,              // the last one as a jump: EMIT's RET goes back
    END-CODE

    : SCALE ( a n -- a' )  1+ [ASM 3 LSLI, ADD, ASM] ;

## The operands

They come in the order of `isa.md`, the destination first:

| isa.md | FORTH |
|---|---|
| `MOVR r5, T` | `R5 T MOVR,` |
| `ADD3 r1, r2, r3` | `R1 R2 R3 ADD3,` |
| `LDR3 r1, FP, -8` | `R1 FP -8 LDR3,` |
| `SET2 r3, HS` | `R3 HS SET2,` |
| `CBR NE, loop` | `NE loop CBR,` |

- **Registers** are constants: `R0 .. R31`, `T S R L`, `PC`, and `EADDR FST FP TMPL TMPH ST HLIM VEC LSP LSPL LSPH PSP RSP PSPL PSPH RSPL RSPH
  IPSP IRSP IPSPL IPSPH IRSPL IRSPH`. Each is its number + $10000, so it cannot be taken for a number: `LDR3,` takes a register or a constant as its
  offset. (In flo32 it is + $100; flo64's offsets reach further.)
- `R0` is the register here, not FORTH's variable; `LS` is the condition, not the directories' word.
- **Conditions**: `EQ NE CS HS CC LO MI PL VS VC HI LS GE LT GT LE A TZ`; behind `FCMP,` also `FEQ FNE FLT FLE FGT FGE FUN`.
- **Constants**: `LIT,` takes any number and picks the shortest of `LIT8,` `LIT16,` `LIT24,` and `LITX24,` behind them. It replaces T; `DUP,` first keeps
  it. `reg x LDA,` puts any number into r0 .. r31; T and the stacks stay.
- The offset of `LDR3,` and its kin is in bytes and must be a multiple of the size.
- **What isa.md forbids is an error**, with a message `asm: ...`: two registers outside the register file, `STR3,` with three registers of the file, a constant
  that is too big, a target out of reach, ...

## Jumps

A jump takes the **address** it goes to: `HERE`, what `BEGIN,` left, or a word's xt.

| word | |
|---|---|
| `CALL,` `GOTO,` ( a -- ) | the shortest call or jump that reaches; behind them `JSRS, JSR, JSRL, JSRM,` and `JMPS, JMP, JMPL, JMPM,` |
| `BR,` ( cond a -- ) | `CBR,` or `CBRL,` |
| `NEXT,` ( reg a -- ) | `NEXT2,` or `NEXT3,` |
| `CJMPL,` ( cond a -- ), `UNEXT,` ( a -- ) | only to an address in the same line of 32 bytes |
| `LINE,` ( -- ) | a SKIP and 0s up to the next line, so that a short loop behind it fits into one line |

The usual control structures leave their addresses on the stack while the code is made:

| words | |
|---|---|
| `cond IF, ... ELSE, ... THEN,` | the part runs if the condition holds; a CBRL with the opposite one |
| `AHEAD, ... THEN,` | a jump forward |
| `BEGIN, ... cond UNTIL,` | back until the condition holds |
| `BEGIN, ... AGAIN,` | back always |
| `BEGIN, ... cond WHILE, ... REPEAT,` | on while it holds |

`A` and `TZ` have no opposite; for them test T with `T 0 CMPI2,`.

**The line rule** is kept by itself: an instruction that would cross a line's end is cut off there if only 0s are lost, else a SKIP goes in front of it.

## In a code word

| | |
|---|---|
| T, S | the two top cells of the parameter stack; the others are in memory at PSP |
| R | the return address; inside `DO ... LOOP`, with `[ASM`, the index |
| r0 .. r29 | free; no word keeps them across a call |
| r30, r31 | the globals and the task's user area: **keep them** |

- `END-INLINE` is only for code that may be copied to any place: no calls, no jumps, nothing with PC or the return stack. It does not check this.
- A word can be found only after its `END-CODE`; until then its name means the older word. `END-CODE` finds an `IF,` without its `THEN,`.
- After an error in the middle ASSEMBLER is still in the search order: `ONLY`.
- There are no labels with names, no `;CODE` and no disassembler; `DUMP` shows the bytes.
