// asm.fs: the vocabulary ASSEMBLER, flo64 code from FORTH (assembler.md), after flo32's. In the image as text; COLD compiles it behind
// wordlists.fs. An instruction is a word named as in ../cpu/isa.md with a comma, its operands in front of it in the order of isa.md:
//   CODE name .. END-CODE   CODE name .. END-INLINE   : name .. [ASM .. ASM] .. ;      R1 R2 R3 ADD3,

VOCABULARY ASSEMBLER
ALSO ASSEMBLER DEFINITIONS

// ================================================================ laying down code
// An instruction is a cell x while it is made: the opcode in bits 7 .. 0, byte 1 above it, ..
: ILEN ( x -- n )  6 RSHIFT 3 AND 1+ ;   // its length
: LE, ( x n -- )  0 ?DO DUP 255 AND C, 8 RSHIFT LOOP DROP ;   // n bytes, the lowest first
: LEFT ( -- n )  32 HERE 31 AND - ;   // the bytes left in this line
: LINE, ( -- )  HERE 31 AND IF $3C C, BEGIN HERE 31 AND WHILE 0 C, REPEAT THEN ;   // a SKIP and 0s up to the next line
: CUT ( x -- x n )   // how many bytes of x go here: all, or up to the line's end if the others are 0 (the line rule), or 0: it does not fit
  DUP ILEN LEFT 2DUP > IF NIP 2DUP 8 * RSHIFT IF DROP 0 THEN ELSE DROP THEN ;
: INS, ( x -- )  CUT DUP 0= IF DROP LINE, CUT THEN LE, ;
: ROOM ( n -- )  LEFT > IF LINE, THEN ;   // room for a jump of n bytes, before its offset is worked out
: AT ( n -- a )  HERE SWAP LEFT > IF 31 OR 1+ THEN ;   // where it will be

// ================================================================ operands
: FITS? ( n bits -- f )  1- ARSHIFT DUP 0= SWAP -1 = OR ;   // signed
: ?FITS ( n bits -- n )  OVER SWAP FITS? 0= ABORT" asm: out of reach" ;
: SIGNED ( n bits -- u )   // a signed constant as a field
  2DUP FITS? 0= ABORT" asm: the constant is too big"  64 SWAP - TUCK LSHIFT SWAP RSHIFT ;
: UNSIGNED ( u bits -- u )  OVER SWAP RSHIFT ABORT" asm: the constant is negative or too big" ;
// A register is its selector + $10000, so it cannot be taken for a number
: REG? ( x -- f )  $10000 $10040 WITHIN ;
: REG ( x -- sel )  DUP REG? 0= ABORT" asm: not a register" $3F AND ;
: FREG ( x -- sel )  REG DUP $23 > ABORT" asm: only r0 .. r31, T, S, R, L" ;
: OUT? ( sel -- f )  DUP $23 > SWAP $27 <> AND ;   // outside the register file, and not PC
: ?ONE ( sel1 sel2 -- sel1 sel2 )  2DUP OUT? SWAP OUT? AND ABORT" asm: two registers outside the register file" ;
: AREG ( x -- sel )   // for an address
  REG DUP $23 > IF DUP $26 <> OVER $27 <> AND OVER $2D <> AND OVER $30 <> AND OVER $32 <> AND ABORT" asm: not a register for addresses" THEN ;
: -PC ( sel -- sel )  DUP $27 = ABORT" asm: not PC" ;
: COND ( c -- c )  DUP 15 U> ABORT" asm: not a condition" ;
: NOT-COND ( c -- c' )  COND DUP 13 > ABORT" asm: A and TZ have no opposite" 1 XOR ;
: B1 ( x u -- x' )  8 LSHIFT OR ;   : B2 ( x u -- x' )  16 LSHIFT OR ;   : B3 ( x u -- x' )  24 LSHIFT OR ;   // u into byte 1, 2, 3

// ---- many words of one kind: xt makes each of them from its x, which grows by step
: SERIES ( x step n xt "names" -- )  SWAP 0 DO 2 PICK OVER EXECUTE ROT 2 PICK + -ROT LOOP 2DROP DROP ;
: CONST: ( x "name" -- )  CONSTANT ;
$10000 1 40 ' CONST: SERIES
  R0 R1 R2 R3 R4 R5 R6 R7 R8 R9 R10 R11 R12 R13 R14 R15 R16 R17 R18 R19 R20 R21 R22 R23 R24 R25 R26 R27 R28 R29 R30 R31
  T S R L EADDR FST FP PC
$10028 1 8 ' CONST: SERIES  TMPL TMPH ST HLIM VEC LSP LSPL LSPH
$10030 2 6 ' CONST: SERIES  PSP RSP PSPL RSPL IPSP IRSP
$10035 2 2 ' CONST: SERIES  PSPH RSPH
$1003C 1 4 ' CONST: SERIES  IPSPL IPSPH IRSPL IRSPH
0 1 16 ' CONST: SERIES  EQ NE CS CC MI PL VS VC HI LS GE LT GT LE A TZ
2 1 2 ' CONST: SERIES  HS LO
// behind FCMP
EQ CONSTANT FEQ   NE CONSTANT FNE   MI CONSTANT FLT   LS CONSTANT FLE   GT CONSTANT FGT   GE CONSTANT FGE   VS CONSTANT FUN

// ================================================================ no operands
: OP: ( x "name" -- )  CREATE ,  DOES> @ INS, ;
$00 1 $3D ' OP: SERIES
  NOP, RET, DUP, DROP, SWAP, OVER, DIP, NIP, TUCK, DRIP, PUSH, POP, PUSHS, POPS, ROT, DROT,
  ADD, ADC, SUB, SBC, CSUB, DIVS, MUL, SMUL, AND, OR, XOR, INV, NEG, MULS, CMP, EXEC,
  ASL, ASR, LSL, LSR, ROL, ROR, ROLC, RORC, INC, DEC, INCW, DECW, CAR, CDR, RPLACA, RPLACD,
  LEAVE, CONS, TADD, TSUB, LPUSH, LPOP, RTI, WAIT, PUSHF, POPF, RDUP, RDROP, SKIP,
$007F $100 10 ' OP: SERIES  CLRC, SETC, CLRZ, SETZ, CLRN, SETN, CLRV, SETV, CLRE, SETE,
$005A $100 10 ' OP: SERIES  FSQRT, FNEG, FABS, ITOF, FTOI, FTOIZ, FTOID, FTOIU, FWIDE, FNARROW,
$105A $100 7 ' OP: SERIES  FADD, FSUB, FMUL, FDIV, FCMP, FMIN, FMAX,
$005B $100 6 ' OP: SERIES  UDIV, UMOD, DIV, MOD, DIVD, MODD,
$085B $200 3 ' OP: SERIES  UDIVMOD, DIVMOD, DIVMODD,

// ================================================================ constants
: LIT8, ( n -- )  8 SIGNED $40 SWAP B1 INS, ;   // T = n; the old T is lost: DUP, first
: LIT16, ( n -- )  16 SIGNED $80 SWAP B1 INS, ;
: LIT24, ( n -- )  24 SIGNED $C0 SWAP B1 INS, ;
: LITX24, ( u -- )  24 UNSIGNED $C7 SWAP B1 INS, ;   // T = T << 24 + u
: LIT, ( x -- )   // T = x, the shortest way
  DUP 8 FITS? IF LIT8, EXIT THEN  DUP 16 FITS? IF LIT16, EXIT THEN  DUP 24 FITS? IF LIT24, EXIT THEN
  DUP 24 ARSHIFT RECURSE  $FFFFFF AND LITX24, ;
: SHI: ( x "name" -- )  CREATE ,  DOES> @ SWAP 6 UNSIGNED B1 INS, ;   // ( n -- )
$0058 $4000 4 ' SHI: SERIES  LSLI, LSRI, ASLI, ASRI,
$0059 $4000 4 ' SHI: SERIES  ROLI, RORI, ROCLI, ROCRI,
: U8: ( x "name" -- )  CREATE ,  DOES> @ SWAP 8 UNSIGNED B1 INS, ;   // ( u -- )
$46 U8: ENTER,   $49 U8: INTR,   $4A U8: EXC,
: SCF, ( u -- )  5 UNSIGNED $4D SWAP B1 INS, ;
: ENTER2, ( u -- )  16 UNSIGNED $86 SWAP B1 INS, ;
: ENTER3, ( u -- )  24 UNSIGNED $C6 SWAP B1 INS, ;
: TTAG, ( mask value -- )  8 UNSIGNED $87 SWAP B2 SWAP 8 UNSIGNED B1 INS, ;
: SET, ( cond -- )  COND 4 LSHIFT $4B SWAP B1 INS, ;
: SETB, ( cond -- )  COND 4 LSHIFT 1+ $4B SWAP B1 INS, ;

// ================================================================ registers
: TR: ( x "name" -- )  CREATE ,  DOES> @ >R   // ( dst src -- ), one of them T
  OVER T = IF NIP REG $40 OR ELSE T <> ABORT" asm: one of them must be T" REG THEN R> SWAP B1 INS, ;
$4C TR: MOVR,
$50 1 8 ' TR: SERIES  ADDR, ADCR, SUBR, SBCR, ANDR, ORR, XORR, CMPR,
: STEP: ( x "name" -- )  CREATE ,  DOES> @ SWAP REG B1 INS, ;   // ( reg -- )
$0044 $4000 4 ' STEP: SERIES  INCR, INCWR, DECR, DECWR,
: ADDI2, ( reg n -- )  8 SIGNED $8A SWAP B2 SWAP REG -PC B1 INS, ;
: CMPI2, ( reg n -- )  8 SIGNED $408A SWAP B2 SWAP REG -PC B1 INS, ;
: MOVI2, ( dst n -- )  8 SIGNED $808C SWAP B2 SWAP REG B1 INS, ;
: MOV2, ( dst src -- )  REG $8C SWAP B2 SWAP REG B1 INS, ;
: SET2, ( reg cond -- )  COND 4 LSHIFT $8B SWAP B2 SWAP FREG B1 INS, ;
: SETB2, ( reg cond -- )  COND 4 LSHIFT 1+ $8B SWAP B2 SWAP FREG B1 INS, ;
: ALU2: ( x "name" -- )  CREATE ,  DOES> @ >R REG SWAP REG SWAP ?ONE R> SWAP B2 SWAP B1 INS, ;   // ( dst src -- )
$90 1 8 ' ALU2: SERIES  ADD2, ADC2, SUB2, SBC2, AND2, OR2, XOR2, CMP2,
: 2REG: ( x "name" -- )  CREATE ,  DOES> @ SWAP FREG B2 SWAP FREG B1 INS, ;   // ( dst src -- ), both in the register file
$0089 $4000 3 ' 2REG: SERIES  ABS, CLZ, PCNT,
$98 1 12 ' 2REG: SERIES  LSL2, LSR2, ASR2, ROL2, ROR2, ASL2, ROCL2, ROCR2, MIN2, MAX2, MINU2, MAXU2,
$B0 1 6 ' 2REG: SERIES  FADD2, FSUB2, FMUL2, FDIV2, FCMP2, FMIN2,
$40B5 2REG: FMAX2,
: ALU3: ( x "name" -- )  CREATE ,  DOES> @ >R REG SWAP REG SWAP ?ONE R> SWAP B3 SWAP B2 SWAP REG B1 INS, ;   // ( dst src1 src2 -- )
$D0 1 7 ' ALU3: SERIES  ADD3, ADC3, SUB3, SBC3, AND3, OR3, XOR3,
$D7 ALU3: (CMP3),
: CMP3, ( dst src1 src2 -- )  2 PICK REG -PC DROP (CMP3), ;
: 3REG: ( x "name" -- )  CREATE ,  DOES> @ SWAP FREG B3 SWAP FREG B2 SWAP FREG B1 INS, ;
$D8 1 12 ' 3REG: SERIES  LSL3, LSR3, ASR3, ROL3, ROR3, ASL3, ROCL3, ROCR3, MIN3, MAX3, MINU3, MAXU3,
$F0 1 4 ' 3REG: SERIES  FADD3, FSUB3, FMUL3, FDIV3,
$00F4 $4000 3 ' 3REG: SERIES  FMA3, FMS3, FNMA3,
$00F5 $4000 2 ' 3REG: SERIES  FMIN3, FMAX3,
: SPLIT: ( x n xt "names" -- )   // the number I in two fields: its bits 3 .. 2 in byte 1, 1 .. 0 in byte 2
  SWAP 0 DO I 2 RSHIFT 14 LSHIFT I 3 AND 22 LSHIFT OR 2 PICK OR OVER EXECUTE LOOP 2DROP ;
$B6 10 ' 2REG: SPLIT:  FSQRT2, FNEG2, FABS2, ITOF2, FTOI2, FTOIZ2, FTOID2, FTOIU2, FWIDE2, FNARROW2,
$B7 6 ' 2REG: SPLIT:  UDIV2, UMOD2, DIV2, MOD2, DIVD2, MODD2,
$F6 6 ' 3REG: SPLIT:  UDIV3, UMOD3, DIV3, MOD3, DIVD3, MODD3,

// ================================================================ loads and stores
: LD: ( x "name" -- )  CREATE ,  DOES> @ SWAP AREG B2 SWAP FREG B1 INS, ;   // ( data addr -- )
$000084 $4000 4 ' LD: SERIES  LDRB, LDRH, LDRW, LDR,
$800084 $4000 3 ' LD: SERIES  LDRSB, LDRSH, LDRSW,
$000085 $4000 4 ' LD: SERIES  STRB, STRH, STRW, STR,
: OFFSET ( x n -- x' )   // a constant, in bytes
  OVER 14 RSHIFT 3 AND  2DUP 1 SWAP LSHIFT 1- AND ABORT" asm: the offset is no multiple of the size"  ARSHIFT 8 SIGNED B3 $400000 OR ;
: OFFSET-REG ( base x reg -- base x' )
  REG -PC  2 PICK REG ?ONE  $24 < OVER $24 < AND  2 PICK AND 1 AND ABORT" asm: a store reads only two registers of the register file"  B3 ;
: LD3: ( x "name" -- )  CREATE ,  DOES> @ SWAP DUP REG? IF OFFSET-REG ELSE OFFSET THEN  SWAP AREG B2 SWAP FREG B1 INS, ;   // ( data base off -- )
$0000C4 $4000 4 ' LD3: SERIES  LDRB3, LDRH3, LDRW3, LDR3,
$8000C4 $4000 3 ' LD3: SERIES  LDRSB3, LDRSH3, LDRSW3,
$0000C5 $4000 4 ' LD3: SERIES  STRB3, STRH3, STRW3, STR3,
: LDA, ( reg x -- )   // any x into r0 .. r31; T and the stacks stay
  OVER REG 31 > ABORT" asm: LDA, takes r0 .. r31"  DUP 8 FITS? IF MOVI2, EXIT THEN  DUP, LIT, T MOVR, DROP, ;

// ================================================================ jumps: to an address on the stack
: REL ( a n -- off )  DUP AT + - ;   // the offset, if the next instruction has n bytes
: JUMP, ( a op -- )  DUP ILEN >R SWAP R@ REL R@ 1- 8 * DUP >R ?FITS R> SIGNED B1 R> ROOM INS, ;
: JSRS, ( a -- )  $42 JUMP, ;   : JMPS, ( a -- )  $43 JUMP, ;
: JSR, ( a -- )  $82 JUMP, ;   : JMP, ( a -- )  $83 JUMP, ;
: JSRL, ( a -- )  $C2 JUMP, ;   : JMPL, ( a -- )  $C3 JUMP, ;
: JUMPM, ( a op -- )   // counts in lines
  OVER 31 AND ABORT" asm: the target is not at the start of a line"
  4 ROOM SWAP 5 ARSHIFT HERE 5 ARSHIFT - 24 ?FITS 24 SIGNED B1 INS, ;
: JSRM, ( a -- )  $CA JUMPM, ;   : JMPM, ( a -- )  $CB JUMPM, ;
: SHORTEST, ( a op -- )   // op: $42 a call, $43 a jump
  OVER 2 REL 8 FITS? IF JUMP, EXIT THEN  $40 + OVER 3 REL 16 FITS? IF JUMP, EXIT THEN
  OVER 31 AND IF $40 + JUMP, ELSE $48 + JUMPM, THEN ;
: CALL, ( a -- )  $42 SHORTEST, ;   : GOTO, ( a -- )  $43 SHORTEST, ;
: (BR) ( cond a n -- )   // CBR (3) or CBRL (4)
  >R R@ REL R@ 2 - 8 * 4 + DUP >R ?FITS R> SIGNED  ( cond off )
  DUP 15 AND ROT COND 4 LSHIFT OR  SWAP 4 RSHIFT 8 LSHIFT OR  R@ 4 = IF $C1 ELSE $81 THEN SWAP B1  R> ROOM INS, ;
: CBR, ( cond a -- )  3 (BR) ;   : CBRL, ( cond a -- )  4 (BR) ;
: BR, ( cond a -- )  DUP 3 REL 12 FITS? IF CBR, ELSE CBRL, THEN ;
: LOCAL, ( a x -- )   // the target must be in the instruction's own line
  CUT 0= IF LINE, THEN  SWAP HERE XOR 5 RSHIFT ABORT" asm: the target is in another line"  INS, ;
: CJMPL, ( cond a -- )  TUCK 31 AND 16 /MOD $4E + ROT COND 4 LSHIFT ROT OR B1 LOCAL, ;
: UNEXT, ( a -- )  DUP 31 AND $48 SWAP B1 LOCAL, ;   // counts in R
: NEXT2, ( reg a -- )  3 REL 8 ?FITS 8 SIGNED $88 SWAP B2 SWAP FREG B1 3 ROOM INS, ;
: NEXT3, ( reg a -- )  4 REL 16 ?FITS 16 SIGNED $C8 SWAP B2 SWAP FREG B1 4 ROOM INS, ;
: NEXT, ( reg a -- )  DUP 3 REL 8 FITS? IF NEXT2, ELSE NEXT3, THEN ;

// ================================================================ IF, .. THEN, and the others: the condition is that of going on into the part
: OPEN, ( cond -- a )  4 ROOM HERE SWAP 4 LSHIFT $C1 SWAP B1 4 LE, ;   // a CBRL that THEN, makes ready
: IF, ( cond -- a )  NOT-COND OPEN, ;
: AHEAD, ( -- a )  A OPEN, ;
: THEN, ( a -- )
  HERE OVER 4 + - 20 ?FITS 20 SIGNED  ( a off )  DUP 15 AND 2 PICK 1+ C@ OR 2 PICK 1+ C!  4 RSHIFT 2DUP SWAP 2 + C!  8 RSHIFT SWAP 3 + C! ;
: ELSE, ( a1 -- a2 )  AHEAD, SWAP THEN, ;
: BEGIN, ( -- a )  HERE ;
: UNTIL, ( a cond -- )  NOT-COND SWAP BR, ;
: AGAIN, ( a -- )  GOTO, ;
: WHILE, ( a1 cond -- a2 a1 )  IF, SWAP ;
: REPEAT, ( a2 a1 -- )  AGAIN, THEN, ;

// ================================================================ code words
VARIABLE CODE-XT   VARIABLE CODE-DEPTH
: ASM] ( -- )  PREVIOUS ] POSTPONE BEGIN DROP ;   // (a jump may come here: the call before must not become a jump at the ;)
: END-CODE ( -- )   // it can be found now
  DEPTH CODE-DEPTH @ <> ABORT" asm: the stack changed (IF, without THEN,?)"  CODE-XT @ 2 - DUP C@ $FB AND SWAP C!  PREVIOUS ;
: END-INLINE ( -- )   // with a RET, and its callers get a copy of its code
  HERE CODE-XT @ -  DUP 31 > ABORT" asm: more than 31 bytes to copy"  RET,  CODE-XT @ 3 - C!  END-CODE ;

FORTH-WORDLIST SET-CURRENT
: CODE ( "name" -- )  PARSE-NAME HEADER HERE CODE-XT !  HERE 2 - DUP C@ 4 OR SWAP C!  DEPTH CODE-DEPTH !  ALSO ASSEMBLER ;   // hidden until END-CODE
: [ASM ( -- )  POSTPONE [ ALSO ASSEMBLER ; IMMEDIATE   // machine code in a colon word, up to ASM]
PREVIOUS
