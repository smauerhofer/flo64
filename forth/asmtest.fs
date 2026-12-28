// asmtest.fs: the tests of the assembler (asm.fs), an image of its own. Behind them comes build/asmcheck.fs, which test.py makes: every
// instruction of ../computer/asm.py with other operands, and the bytes that asm.py makes of it.

: TRY ( a n -- ior )  ['] EVALUATE CATCH DUP IF NIP NIP THEN ;

// ---------------------------------------------------------------- code words
CODE PLUS ( a b -- c )  ADD, RET, END-CODE   CODE 3* ( n -- 3n )  R0 T MOVR, 1 LSLI, T R0 ADDR, END-INLINE   : THRICE 3* 1+ ;
T{ 3 4 PLUS 5 3* 5 THRICE ' 3* 3 - C@ ' 3* 6 + C@ ' PLUS 3 - C@ ' PLUS 31 AND -> 7 15 16 6 1 0 0 }T
T{ GET-ORDER GET-CURRENT -> COMPUTER-WORDLIST FORTH-WORDLIST SYSTEM-WORDLIST 3 FORTH-WORDLIST }T
CODE SPIN ( u -- n )  R0 0 MOVI2, PUSH, DROP, LINE, BEGIN, R0 INCR, UNEXT, DUP, T R0 MOVR, RET, END-CODE   T{ 7 9 SPIN -> 7 10 }T
CREATE DATA 1 , 2 , 3 , 40 ,   VARIABLE HITS
CODE SUM ( a n -- sum )  R0 T MOVR, DROP, R1 T MOVR, 0 LIT,  BEGIN, R0 0 CMPI2, NE WHILE, R2 R1 LDR, T R2 ADDR, R1 INCWR, R0 DECR, REPEAT, RET, END-CODE
T{ 5 DATA 4 SUM DATA 0 SUM -> 5 46 0 }T
CODE HIT ( -- )  R0 HITS LDA, R1 R0 LDR, R1 INCR, R1 R0 STR, RET, END-CODE   T{ 0 HITS ! 6 HIT HIT HITS @ -> 6 2 }T
CODE SIGN ( n -- -1 | 0 | 1 )  T 0 CMPI2, LT IF, -1 LIT, ELSE, T 0 CMPI2, NE IF, 1 LIT, THEN, THEN, RET, END-CODE   T{ -9 SIGN 0 SIGN 9 SIGN -> -1 0 1 }T
CODE LOG ( u -- n )  R0 0 MOVI2, BEGIN, R0 INCR, 1 LSRI, EQ UNTIL, T R0 MOVR, RET, END-CODE   T{ 1 LOG 256 LOG -1 LOG -> 1 9 64 }T
CODE SKIPS ( n -- n' )  AHEAD, INC, INC, THEN, INC, RET, END-CODE   T{ 5 SKIPS -> 6 }T
CODE TWICE ( n -- n' )  ' 1+ CALL, ' THRICE GOTO, END-CODE   T{ 5 TWICE -> 19 }T
CODE FLOAT ( n -- n' )  ITOF, DUP, FMUL, FTOI, RET, END-CODE   T{ 12 FLOAT -> 144 }T
CODE FRAME ( a b -- a-b )  2 ENTER, T FP 0 STR3, S FP -8 STR3, R0 FP -8 LDR3, R1 FP 0 LDR3, LEAVE, DROP, R0 R1 SUB2, T R0 MOVR, RET, END-CODE   T{ 1 9 4 FRAME -> 1 5 }T
// in a colon word
: SCALE ( a n -- a' )  1+ [ASM 3 LSLI, ADD, ASM] 1+ ;   T{ 100 2 SCALE -> 125 }T
: JUMPS ( n -- n' )  [ASM T 0 CMPI2, NE IF, ASM] DUP PLUS [ASM THEN, ASM] ;   T{ 0 JUMPS 2 JUMPS -> 0 4 }T   // the call at the end stays a call
: INDEX3 ( -- n )  0 5 0 DO [ASM T R ADDR, ASM] LOOP ;   T{ INDEX3 -> 10 }T   : POPPED ( a b -- b b )  DROP [ASM ASM] DUP ;   T{ 1 2 POPPED -> 1 1 }T
// hidden until END-CODE; the depth
: SAME? 1 ;   CODE SAME? ' SAME? CALL, INC, RET, END-CODE   T{ SAME? -> 2 }T
T{ S" CODE BADCODE NE IF, RET, END-CODE" TRY PREVIOUS -> -2 }T   T{ S" BADCODE" TRY -> -13 }T
CODE NINE ( -- 9 )  DUP, 0 LIT, BEGIN, INC, T 9 CMPI2, EQ IF, RET, THEN, AGAIN, END-CODE   T{ NINE -> 9 }T
CODE EMPTY END-INLINE   T{ 4 EMPTY ' EMPTY 3 - C@ -> 4 0 }T
T{ S" CODE BIG $12345678 LIT, $12345678 LIT, $12345678 LIT, $12345678 LIT, $12345678 LIT, $12345678 LIT, END-INLINE" TRY PREVIOUS -> -2 }T

ALSO ASSEMBLER
// ---------------------------------------------------------------- the literals, the shortest one
VARIABLE DP0   : HERE0 ( -- )  LINE, HERE DP0 ! ;   : LEN ( -- n )  HERE DP0 @ - ;
: RUNS ( x -- f )  DUP >R HERE0 DUP, LIT, RET, 0 DP0 @ EXECUTE R> = NIP ;   : LITS ( x -- n )  HERE0 LIT, LEN ;
T{ 127 LITS -129 LITS $7FFFFF LITS $800000 LITS $7FFFFFFF LITS $80000000 LITS $800000000000 LITS 1 63 LSHIFT LITS -> 2 3 4 6 6 7 10 11 }T
T{ 5 RUNS -5 RUNS $1234 RUNS $123456 RUNS $12345678 RUNS $12345678 NEGATE RUNS $123456789A RUNS $123456789ABC RUNS $123456789ABCDEF0 RUNS -1 1 RSHIFT RUNS
  -> -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 }T
// ---------------------------------------------------------------- the shortest jump
T{ HERE0 DP0 @ CALL, LEN HERE0 DP0 @ 300 - CALL, LEN HERE0 DP0 @ 40000 + CALL, LEN HERE0 DP0 @ 40001 + CALL, LEN -> 2 3 4 4 }T
T{ HERE0 DP0 @ GOTO, DP0 @ C@ HERE0 $80000 GOTO, DP0 @ C@ DP0 @ 40001 + HERE0 GOTO, DP0 @ C@ -> $43 $CB $C3 }T
T{ HERE0 NE DP0 @ 2045 - BR, LEN HERE0 NE DP0 @ 2046 - BR, LEN HERE0 R1 DP0 @ 125 - NEXT, LEN HERE0 R1 DP0 @ 126 - NEXT, LEN -> 3 4 3 4 }T
T{ LINE, 30 ALLOT 3 AT HERE - 2 AT HERE - LINE, -> 2 0 }T   // a jump of 3 bytes begins in the next line
// ---------------------------------------------------------------- what is refused
: BAD ( a n -- )  TRY -2 <> IF 1 WRONG +! THEN 1 TESTS +! ;   // ABORT" asm: .."
DEPTH CONSTANT D0
S" R1 PSP RSP ADD3," BAD   S" PSP FP ADD2," BAD   S" R1 5 ADD2," BAD   S" FP R1 ABS," BAD   S" R1 PSP MIN2," BAD   S" R1 R2 FP LSL3," BAD
S" R1 R2 MOVR," BAD   S" PC 1 ADDI2," BAD   S" PC R1 R2 CMP3," BAD   S" R1 128 ADDI2," BAD   S" R1 -129 MOVI2," BAD   S" 64 LSLI," BAD   S" -1 LSLI," BAD
S" R1 R2 4 LDR3," BAD   S" R1 R2 1024 LDR3," BAD   S" R1 R2 -130 LDRB3," BAD   S" R1 R2 R3 STR3," BAD   S" R1 R2 PC LDR3," BAD   S" R1 FP PSP LDR3," BAD
S" FP R1 LDR," BAD   S" R1 ST LDR," BAD   S" R1 16 SET2," BAD   S" A IF," BAD   S" TZ IF," BAD   S" 32 SCF," BAD   S" 256 INTR," BAD   S" -1 ENTER2," BAD
S" 32768 LIT16," BAD   S" $1000000 LITX24," BAD   S" HERE 200 + JSRS," BAD   S" HERE 40000 + JMP," BAD   S" HERE 31 INVERT AND 33 + JSRM," BAD
S" LINE, HERE 32 + UNEXT," BAD   S" LINE, NE HERE 1- CJMPL," BAD   S" NE HERE 3000 + CBR," BAD   S" R1 HERE 200 + NEXT2," BAD   S" ST HERE NEXT2," BAD
S" PC PSP R1 ADD3," TRY WRONG +!   S" R1 PC R2 LDR3," TRY WRONG +!   S" R1 PSP R2 STR3," TRY WRONG +!   S" R1 PC PSP ADD3," TRY WRONG +!
T{ DEPTH D0 - -> 0 }T
// ---------------------------------------------------------------- the Lisp heap: a CONS without room, exception 4
CODE PAIR ( x y -- p ) CONS, END-INLINE   CODE HP! ( a -- ) L T MOVR, DROP, END-INLINE   CODE HP@ ( -- a ) DUP, T L MOVR, END-INLINE   CODE HLIM! ( a -- ) HLIM T MOVR, DROP, END-INLINE
T{ 0 HLIM! $11 HP! S" 4 8 PAIR" TRY -> -257 }T
: MAKE-ROOM ( x y -- x' y' )  1 HITS +! LISP-HEAP @ DUP 1+ HP! 17 + HLIM! SWAP 4 + SWAP PAUSE ;
T{ 0 HITS ! ' MAKE-ROOM 'HEAP-FULL !  4 8 PAIR 12 16 PAIR HITS @ HP@ LISP-HEAP @ - 2 PICK 1- 2@ -> LISP-HEAP @ 1+ LISP-HEAP @ 17 + 1 33 16 12 }T
T{ 20 24 PAIR LISP-HEAP @ - HITS @ LISP-HEAP @ 2@ 0 'HEAP-FULL ! 0 HLIM! -> 1 2 24 24 }T
// ---------------------------------------------------------------- for asmcheck.fs
HERE 65536 + -32 AND CONSTANT AREA   VARIABLE DP1
: X ( n -- )  HERE DP1 ! AREA + DP ! ;   // code goes to AREA + n
: CHECKED ( f -- )  1 TESTS +!  DP1 @ DP !  0= IF 1 WRONG +! CR ." WRONG: " SOURCE DROP FROM @ + >IN @ FROM @ - TYPE SPACE AREA @ HEX U. DECIMAL THEN  >IN @ FROM ! ;
: Y ( x -- )  DUP ILEN DUP HERE AREA - =  SWAP 8 * 64 SWAP - >R AREA @ R@ LSHIFT R> RSHIFT  ROT = AND CHECKED ;   // the one instruction x is there
: Z ( n end crc -- )  >R HERE AREA - = SWAP AREA + HERE OVER - CRC32 R> = AND CHECKED ;   // the code from AREA + n to AREA + end
