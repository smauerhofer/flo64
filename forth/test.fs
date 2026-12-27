// test.fs: the tests of the kernel's words, only in the image for the simulation (make test). COLD compiles it.
//   T{ what is done -> what must be on the stack }T
// What needs a terminal, or shows something, is in typed.txt. test.py checks that every word is in one of the two.

T{ -> }T   T{ 1 -> 1 }T   T{ 1 2 3 -> 1 2 3 }T
-1 1 RSHIFT CONSTANT MAX-INT   MAX-INT INVERT CONSTANT MIN-INT   -1 CONSTANT MAX-U

// ---------------------------------------------------------------- the stacks
T{ 1 2 DUP -> 1 2 2 }T           T{ 1 2 DROP -> 1 }T              T{ 1 2 SWAP -> 2 1 }T
T{ 1 2 OVER -> 1 2 1 }T          T{ 1 2 3 NIP -> 1 3 }T           T{ 1 2 TUCK -> 2 1 2 }T
T{ 1 2 3 ROT -> 2 3 1 }T         T{ 1 2 3 -ROT -> 3 1 2 }T        T{ 1 2 2DUP -> 1 2 1 2 }T
T{ 1 2 3 2DROP -> 1 }T           T{ 1 2 3 4 2SWAP -> 3 4 1 2 }T   T{ 1 2 3 4 2OVER -> 1 2 3 4 1 2 }T
T{ 0 ?DUP -> 0 }T                T{ 5 ?DUP -> 5 5 }T              T{ 7 8 9 0 PICK -> 7 8 9 9 }T
T{ 7 8 9 1 PICK -> 7 8 9 8 }T    T{ 7 8 9 2 PICK -> 7 8 9 7 }T    T{ 6 7 8 9 3 PICK -> 6 7 8 9 6 }T
T{ DEPTH 1 2 3 DEPTH NIP NIP NIP SWAP - -> 4 }T
: R1 >R 5 R> ;            T{ 1 2 R1 -> 1 5 2 }T
: R2 >R R@ R> ;           T{ 3 R2 -> 3 3 }T
: R3 2>R 9 2R> ;          T{ 1 2 R3 -> 9 1 2 }T
: R4 2>R 2R@ 2R> ;        T{ 1 2 R4 -> 1 2 1 2 }T
: R5 >R >R R> R> ;        T{ 1 2 R5 -> 1 2 }T
: R6 >R RDUP R> R> ;      T{ 4 R6 -> 4 4 }T
: R7 >R >R RDROP R> ;     T{ 4 5 R7 -> 5 }T
: ALLSTACK 2DUP 2OVER 2SWAP -ROT TUCK ROT NIP OVER ;
T{ 1 2 3 4 ALLSTACK -> 1 2 3 4 3 4 4 3 4 }T

// ---------------------------------------------------------------- arithmetic
T{ 3 4 + -> 7 }T   T{ MAX-INT 1 + -> MIN-INT }T   T{ 3 4 - -> -1 }T
T{ %1100 %1010 AND -> %1000 }T   T{ %1100 %1010 OR -> %1110 }T   T{ %1100 %1010 XOR -> %0110 }T
T{ 0 INVERT -> -1 }T   T{ 5 NEGATE -> -5 }T   T{ MIN-INT NEGATE -> MIN-INT }T
T{ 5 1+ -> 6 }T   T{ -1 1+ -> 0 }T   T{ 5 1- -> 4 }T   T{ 5 2* -> 10 }T   T{ -5 2/ -> -3 }T   T{ MIN-INT 2/ 2* -> MIN-INT }T
T{ 8 CELL+ -> 16 }T   T{ 3 CELLS -> 24 }T   T{ 3 CHAR+ -> 4 }T   T{ 3 CHARS -> 3 }T
T{ -5 ABS -> 5 }T   T{ 5 ABS -> 5 }T
T{ 3 -4 MIN -> -4 }T   T{ 3 -4 MAX -> 3 }T   T{ -4 3 MIN -> -4 }T   T{ -4 3 MAX -> 3 }T
T{ 3 -4 UMIN -> 3 }T   T{ 3 -4 UMAX -> -4 }T
T{ 1 63 LSHIFT -> MIN-INT }T   T{ $F0 4 RSHIFT -> $F }T   T{ -1 60 RSHIFT -> 15 }T   T{ -16 2 ARSHIFT -> -4 }T
T{ 1 0 LSHIFT -> 1 }T   T{ $8000000000000001 4 LROTATE -> $18 }T   T{ $18 4 RROTATE -> $8000000000000001 }T
T{ -1 PCNT -> 64 }T   T{ $101 PCNT -> 2 }T   T{ 1 CLZ -> 63 }T   T{ 0 CLZ -> 64 }T   T{ 1 LOG2 -> 0 }T   T{ $FFFF LOG2 -> 15 }T
T{ 6 -7 * -> -42 }T   T{ $100000000 $100000001 * -> $100000000 }T
T{ -1 -1 UM* -> 1 -2 }T   T{ -1 2 UM* -> -2 1 }T   T{ -1 2 M* -> -2 -1 }T   T{ MIN-INT MIN-INT M* -> 0 $4000000000000000 }T
T{ 17 5 / -> 3 }T   T{ -17 5 / -> -3 }T   T{ -17 5 MOD -> -2 }T   T{ 17 -5 MOD -> 2 }T   T{ -17 5 /MOD -> -2 -3 }T
T{ -1 2 U/ -> MAX-INT }T   T{ -1 10 UMOD -> 5 }T   T{ -1 10 U/MOD -> 5 $1999999999999999 }T
T{ -17 5 /F -> -4 }T   T{ -17 5 MODF -> 3 }T   T{ 17 -5 MODF -> -3 }T   T{ -17 5 /MODF -> 3 -4 }T
T{ 17 0 5 UM/MOD -> 2 3 }T   T{ 1 -2 -1 UM/MOD -> 0 -1 }T   T{ 5 1 2 UM/MOD -> 1 $8000000000000002 }T   T{ -1 -2 -1 UM/MOD -> -2 -1 }T
T{ -17 -1 5 SM/REM -> -2 -3 }T   T{ 17 0 -5 SM/REM -> 2 -3 }T   T{ -17 -1 -5 SM/REM -> -2 3 }T   T{ 17 0 5 SM/REM -> 2 3 }T
T{ -17 -1 5 FM/MOD -> 3 -4 }T   T{ 17 0 -5 FM/MOD -> -3 -4 }T   T{ -17 -1 -5 FM/MOD -> -2 3 }T   T{ -15 -1 5 FM/MOD -> 0 -3 }T
T{ MAX-INT 3 7 */ -> $36DB6DB6DB6DB6DB }T   T{ -7 3 2 */ -> -10 }T   T{ -7 3 2 */MOD -> -1 -10 }T
T{ MAX-INT DUP DUP */MOD -> 0 MAX-INT }T

// ---------------------------------------------------------------- 128 bits
T{ 5 S>D -> 5 0 }T   T{ -5 S>D -> -5 -1 }T   T{ -1 1 UM+ -> 0 1 }T   T{ 2 3 UM+ -> 5 0 }T
T{ -1 0 1 0 D+ -> 0 1 }T   T{ 0 1 1 0 D- -> -1 0 }T   T{ -1 0 1 M+ -> 0 1 }T   T{ 0 1 -1 M+ -> -1 0 }T
T{ 1 0 DNEGATE -> -1 -1 }T   T{ 0 1 DNEGATE -> 0 -1 }T   T{ -1 -1 DABS -> 1 0 }T   T{ 3 4 DABS -> 3 4 }T
T{ MIN-INT 1 D2* -> 0 3 }T   T{ 0 3 D2/ -> MIN-INT 1 }T   T{ 0 -1 D2/ -> MIN-INT -1 }T
T{ 0 0 D0= -> -1 }T   T{ 0 1 D0= -> 0 }T   T{ 1 0 D0= -> 0 }T   T{ 1 -1 D0< -> -1 }T   T{ -1 0 D0< -> 0 }T
T{ 1 2 1 2 D= -> -1 }T   T{ 1 2 1 3 D= -> 0 }T   T{ 1 2 2 2 D= -> 0 }T
T{ 1 2 2 2 D< -> -1 }T   T{ -1 1 0 2 D< -> -1 }T   T{ 0 2 -1 1 D< -> 0 }T   T{ 0 -1 0 0 D< -> -1 }T   T{ 1 2 1 2 D< -> 0 }T
T{ 0 -1 0 0 DU< -> 0 }T   T{ 0 0 0 -1 DU< -> -1 }T

// ---------------------------------------------------------------- comparisons
T{ 1 1 = -> -1 }T   T{ 1 2 = -> 0 }T   T{ 1 2 <> -> -1 }T   T{ 1 1 <> -> 0 }T
T{ MIN-INT MAX-INT < -> -1 }T   T{ 1 1 < -> 0 }T   T{ 2 1 < -> 0 }T   T{ MAX-INT MIN-INT > -> -1 }T   T{ 1 1 > -> 0 }T
T{ 1 1 <= -> -1 }T   T{ 2 1 <= -> 0 }T   T{ -1 1 <= -> -1 }T   T{ 1 1 >= -> -1 }T   T{ -1 1 >= -> 0 }T
T{ 1 -1 U< -> -1 }T   T{ -1 1 U< -> 0 }T   T{ 1 1 U< -> 0 }T   T{ -1 1 U> -> -1 }T   T{ 1 1 U> -> 0 }T
T{ 1 1 U<= -> -1 }T   T{ -1 1 U<= -> 0 }T   T{ -1 1 U>= -> -1 }T   T{ 1 1 U>= -> -1 }T   T{ 1 -1 U>= -> 0 }T
T{ 0 0= -> -1 }T   T{ 5 0= -> 0 }T   T{ 0 0<> -> 0 }T   T{ 5 0<> -> -1 }T   T{ -1 0< -> -1 }T   T{ 0 0< -> 0 }T
T{ 0 0>= -> -1 }T   T{ -1 0>= -> 0 }T   T{ 1 0> -> -1 }T   T{ 0 0> -> 0 }T   T{ -1 0> -> 0 }T   T{ 0 0<= -> -1 }T   T{ 1 0<= -> 0 }T
T{ 3 1 5 WITHIN -> -1 }T   T{ 5 1 5 WITHIN -> 0 }T   T{ 1 1 5 WITHIN -> -1 }T   T{ 0 1 5 WITHIN -> 0 }T   T{ 0 -5 5 WITHIN -> -1 }T
T{ TRUE FALSE BL -> -1 0 32 }T

// ---------------------------------------------------------------- memory
CREATE BUF 256 ALLOT   VARIABLE V
T{ $1122334455667788 V !  V @ -> $1122334455667788 }T
T{ V W@  V 4 + W@  V H@  V C@  V 7 + C@ -> $55667788 $11223344 $7788 $88 $11 }T
T{ $F1F2F3F4F5F6F7F8 V !  V SW@ V SH@ V SC@ -> $FFFFFFFFF5F6F7F8 $FFFFFFFFFFFFF7F8 -8 }T
T{ 0 V !  -1 V W!  V @ -> $FFFFFFFF }T   T{ 0 V !  -1 V 2 + H!  V @ -> $FFFF0000 }T   T{ 0 V !  -1 V 1+ C!  V @ -> $FF00 }T
T{ 5 V !  7 V +!  V @ -> 12 }T   T{ 1 2 BUF 2!  BUF 2@  BUF @  BUF CELL+ @ -> 1 2 2 1 }T
T{ S" ABC" DROP 1- 1+ C@ -> 65 }T   T{ 3 BUF C! BUF COUNT -> BUF 1+ 3 }T   T{ 100 20 3 /STRING -> 103 17 }T
: SAME? ( a a n -- f )  0 ?DO OVER I + C@ OVER I + C@ <> IF 2DROP FALSE UNLOOP EXIT THEN LOOP 2DROP TRUE ;
: NUMBERED ( -- )  256 0 DO I BUF I + C! LOOP ;
: AT ( n -- c )  BUF + C@ ;
T{ NUMBERED BUF BUF 100 + 50 CMOVE  99 AT 100 AT 149 AT 150 AT -> 99 0 49 150 }T
T{ NUMBERED BUF 3 + BUF 101 + 30 CMOVE  100 AT 101 AT 130 AT 131 AT -> 100 3 32 131 }T
T{ NUMBERED BUF BUF 8 + 40 CMOVE  8 AT 16 AT 47 AT 48 AT -> 0 0 7 48 }T
T{ NUMBERED BUF BUF 3 + 40 CMOVE  3 AT 41 AT 42 AT 43 AT -> 0 2 0 43 }T
T{ NUMBERED BUF BUF 8 + 40 CMOVE>  7 AT 8 AT 47 AT 48 AT -> 7 0 39 48 }T
T{ NUMBERED BUF BUF 3 + 41 CMOVE>  2 AT 3 AT 43 AT 44 AT -> 2 0 40 44 }T
T{ NUMBERED BUF BUF 5 + 100 MOVE  4 AT 5 AT 104 AT 105 AT -> 4 0 99 105 }T
T{ NUMBERED BUF 8 + BUF 101 MOVE  0 AT 100 AT 101 AT -> 8 108 101 }T
T{ NUMBERED BUF BUF 10 + 0 MOVE  10 AT -> 10 }T
T{ NUMBERED BUF 3 + 50 77 FILL  2 AT 3 AT 30 AT 52 AT 53 AT -> 2 77 77 77 53 }T
T{ NUMBERED BUF 8 + 16 $1FE FILL  7 AT BUF 8 + @ BUF 16 + @ 24 AT -> 7 $FEFEFEFEFEFEFEFE $FEFEFEFEFEFEFEFE 24 }T
T{ NUMBERED BUF 1+ 3 ERASE  BUF @ -> $0706050400000000 }T   T{ NUMBERED BUF 0 ERASE  1 AT -> 1 }T

// ---------------------------------------------------------------- variables, the dictionary
T{ BASE @ -> 10 }T   T{ HEX 10 DECIMAL -> 16 }T   T{ STATE @ -> 0 }T
: IN-STATE [ STATE @ ] LITERAL ;   T{ IN-STATE -> 0 }T
: NOW-STATE STATE @ ; IMMEDIATE    : THEN-STATE NOW-STATE LITERAL ;   T{ THEN-STATE -> -1 }T
T{ HERE 5 ALLOT HERE SWAP - -> 5 }T   T{ -5 ALLOT -> }T   T{ ALIGN HERE 7 AND -> 0 }T   T{ 1 ALIGNED 8 ALIGNED -> 8 8 }T
T{ HERE 1 C, 2 C, 3 H, 4 W, 5 , DUP @ SWAP CELL+ @ -> $0000000400030201 5 }T
T{ UNUSED 8 ALLOT UNUSED - -> 8 }T   T{ HERE UNUSED + -> $08000000 }T   T{ ' UNUSED ' ALLOT = -> 0 }T
: ALLOT-ALL $10000000 ALLOT ;   T{ ' ALLOT-ALL CATCH -> -8 }T
CREATE CR1 11 , 22 ,   T{ CR1 @ CR1 CELL+ @ ' CR1 >BODY CR1 - -> 11 22 0 }T   T{ ' CR1 31 AND -> 0 }T   T{ ' CR1 LAST = -> -1 }T
VARIABLE V2   T{ V2 @ 6 V2 ! V2 @ -> 0 6 }T
T{ 3 4 ' + EXECUTE -> 7 }T   : EX ['] - EXECUTE ;   T{ 9 4 EX -> 5 }T
T{ PAD -> $3BF01800 }T   T{ SOURCE-ID -> -1 }T   T{ SOURCE SWAP DROP 5000 > -> -1 }T
T{ HLD @ PAD - -> 0 }T   T{ S0 @ $3BFF7FF8 = R0 @ $3BFFFFF8 = -> -1 -1 }T
T{ DP @ HERE = CURRENT @ FORTH-WORDLIST = #ORDER @ CONTEXT @ SYSTEM-WORDLIST = -> -1 -1 3 -1 }T
T{ HANDLER @ 0<> 'KEY @ ' (KEY) = 'EMIT @ ' (EMIT) = -> -1 -1 -1 }T
T{ ROOT-WORDLIST COMPUTER-WORDLIST - -> $200 }T

// ---------------------------------------------------------------- constants of every length: each value compiled and read back
0 CONSTANT C0  127 CONSTANT C1  -128 CONSTANT C2  128 CONSTANT C3  -32768 CONSTANT C4  32768 CONSTANT C5  $7FFFFF CONSTANT C6
$800000 CONSTANT C7  $7FFFFFFF CONSTANT C8  $80000000 CONSTANT C9  $7FFFFFFFFF CONSTANT C10  $123456789ABC CONSTANT C11
$800000000000 CONSTANT C12  $123456789ABCDEF0 CONSTANT C13  $-800001 CONSTANT C14  $8000000000000000 CONSTANT C15
T{ C0 C1 C2 C3 -> 0 127 -128 128 }T   T{ C4 1+ C5 1- -> -32767 32767 }T   T{ C6 1+ C7 = -> -1 }T   T{ C8 1+ C9 = -> -1 }T
T{ C10 1+ 39 RSHIFT -> 1 }T   T{ C11 32 RSHIFT C11 $FFFFFFFF AND -> $1234 $56789ABC }T   T{ C12 47 RSHIFT -> 1 }T
T{ C13 32 RSHIFT C13 $FFFFFFFF AND -> $12345678 $9ABCDEF0 }T   T{ C14 1+ NEGATE C7 = -> -1 }T   T{ C15 MIN-INT = -> -1 }T
: LITS 0 127 -128 128 -32768 32768 $7FFFFF $800000 $7FFFFFFF $80000000 ;
T{ LITS -> C0 C1 C2 C3 C4 C5 C6 C7 C8 C9 }T
: LITS2 $7FFFFFFFFF $123456789ABC $800000000000 $123456789ABCDEF0 $-800001 $8000000000000000 $100000000000000 256 $10000 ;
T{ LITS2 -> C10 C11 C12 C13 C14 C15 1 56 LSHIFT 1 8 LSHIFT 1 16 LSHIFT }T
: LINL C13 C11 C7 C3 C0 V2 BL ;   T{ LINL -> C13 C11 C7 C3 C0 V2 32 }T
// the line rule: the same literals at each place in a line
: PADDED ( n -- )  :NONAME SWAP 0 ?DO POSTPONE CHARS LOOP  $11 POSTPONE LITERAL $1234 POSTPONE LITERAL $100 POSTPONE LITERAL
  $123456789ABCDEF0 POSTPONE LITERAL $10000 POSTPONE LITERAL POSTPONE + POSTPONE ; ;
: PLACES ( -- n )  0 33 0 DO I PADDED EXECUTE  $123456789ABDDEF0 = SWAP $100 = AND SWAP $1234 = AND SWAP $11 = AND - LOOP ;
T{ PLACES -> 33 }T

// ---------------------------------------------------------------- compiling
: SQ DUP * ;   : SQ4 SQ SQ ;   T{ 3 SQ4 -> 81 }T
: GD1 [CHAR] A [ CHAR B ] LITERAL ;   T{ GD1 -> 65 66 }T
: FAC DUP 1 > IF DUP 1- RECURSE * THEN ;   T{ 20 FAC -> 2432902008176640000 }T
: P1 POSTPONE DUP POSTPONE IF ; IMMEDIATE   : P2 P1 5 ELSE 6 THEN ;   T{ 1 P2 0 P2 -> 1 5 0 6 }T
: EARLY DUP 0= IF DROP 99 EXIT THEN 1+ ;   T{ 0 EARLY 5 EARLY -> 99 6 }T
T{ :NONAME 7 * ; 6 SWAP EXECUTE -> 42 }T
: CC [ ' SQ COMPILE, ] 1+ ;   T{ 4 CC -> 17 }T
: L2 [ 5 6 ] 2LITERAL ;   T{ L2 -> 5 6 }T
: TAILS IF SQ ELSE SQ4 THEN ;   T{ 2 1 TAILS 2 0 TAILS -> 4 16 }T
: FAR1 SQ ;  HERE 40000 ALLOT DROP  : FAR2 SQ FAR1 SQ4 ;   T{ 1 FAR2 2 FAR2 -> 1 65536 }T

// ---------------------------------------------------------------- control structures
: IF1 IF 1 THEN 2 ;   T{ 0 IF1 5 IF1 -> 2 1 2 }T
: IF2 IF 1 ELSE 2 THEN ;   T{ 0 IF2 -1 IF2 MIN-INT IF2 -> 2 1 1 }T
: AH 1 AHEAD 2 THEN 3 ;   T{ AH -> 1 3 }T
: BU BEGIN DUP 1- DUP 0= UNTIL ;   T{ 4 BU -> 4 3 2 1 0 }T
: BW 0 BEGIN OVER WHILE OVER + SWAP 1- SWAP REPEAT NIP ;   T{ 10 BW -> 55 }T
: BA BEGIN 1+ DUP 100 > IF EXIT THEN AGAIN ;   T{ 0 BA -> 101 }T
: D1 0 SWAP 0 DO I + LOOP ;   T{ 10 D1 -> 45 }T
: D2 ?DO I LOOP ;   T{ 3 0 D2 -> 0 1 2 }T   T{ 3 3 D2 -> }T   T{ 1 -2 D2 -> -2 -1 0 }T
: D3 DO I LEAVE 99 LOOP 7 ;   T{ 5 0 D3 -> 0 7 }T
: D4 2 0 DO 12 10 DO J I LOOP LOOP ;   T{ D4 -> 0 10 0 11 1 10 1 11 }T
VARIABLE STEP   : D5 ROT STEP ! DO I STEP @ +LOOP ;   T{ 2 10 0 D5 -> 0 2 4 6 8 }T   T{ 3 10 0 D5 -> 0 3 6 9 }T   T{ -1 0 3 D5 -> 3 2 1 0 }T
T{ -3 0 9 D5 -> 9 6 3 0 }T   T{ -3 0 8 D5 -> 8 5 2 }T   T{ 1 MIN-INT MAX-INT D5 -> MAX-INT }T
: D6 0 -ROT DO 1+ DUP 5 = IF UNLOOP EXIT THEN LOOP 100 + ;   T{ 9 0 D6 4 0 D6 -> 5 104 }T
: D7 0 SWAP 0 ?DO I 3 = IF LEAVE THEN I 5 = IF LEAVE THEN 1+ LOOP ;   T{ 2 D7 9 D7 -> 2 3 }T
: F1 0 SWAP FOR 1+ NEXT ;   T{ 0 F1 9 F1 -> 1 10 }T
: F2 0 SWAP FOR R@ + 0 0 0 0 0 0 0 DROP DROP DROP DROP DROP DROP DROP 1 1 1 2DROP DROP NEXT ;   T{ 4 F2 -> 10 }T
: FILLED ( n -- )  0 ?DO $123456789ABCDEF0 POSTPONE LITERAL POSTPONE DROP LOOP ; IMMEDIATE
: F3 0 SWAP FOR 1+ [ 20 ] FILLED NEXT ;   T{ 6 F3 -> 7 }T
: LONG1 0 SWAP 0 DO 1+ [ 200 ] FILLED DUP 3 = IF [ 300 ] FILLED 10 + THEN LOOP ;   T{ 2 LONG1 5 LONG1 -> 2 15 }T
// loops at each place in a line
: LOOPED ( n -- xt )  :NONAME SWAP 0 ?DO POSTPONE CHARS LOOP  0 POSTPONE LITERAL 5 POSTPONE LITERAL POSTPONE FOR POSTPONE 1+ POSTPONE NEXT
  3 POSTPONE LITERAL 0 POSTPONE LITERAL POSTPONE DO POSTPONE 1+ POSTPONE LOOP POSTPONE BEGIN POSTPONE 1- POSTPONE DUP 4 POSTPONE LITERAL
  POSTPONE < POSTPONE UNTIL POSTPONE ; ;
T{ : LP 0 33 0 DO I LOOPED EXECUTE + LOOP ; LP -> 99 }T
: CS CASE 1 OF 10 ENDOF 2 OF 20 ENDOF DUP 100 + SWAP ENDCASE ;   T{ 1 CS 2 CS 3 CS -> 10 20 103 }T

// ---------------------------------------------------------------- defining words
: CON CREATE , DOES> @ ;   77 CON C77   88 CON C88   T{ C77 C88 -> 77 88 }T
: C2X C77 C88 + ;   T{ C2X -> 165 }T
: ARR CREATE CELLS ALLOT DOES> SWAP CELLS + ;   5 ARR A5   T{ 9 3 A5 ! 3 A5 @ 3 A5 0 A5 - -> 9 24 }T
: WEIRD CREATE DOES> 1 + DOES> 2 + ;   WEIRD W1   T{ ' W1 >BODY HERE = -> -1 }T   T{ W1 HERE - -> 1 }T   T{ W1 HERE - -> 2 }T
: NODOES 5 CONSTANT ;   : BADDOES DOES> 1 ;   NODOES X5   T{ ' BADDOES CATCH -> -31 }T
5 VALUE VA   T{ VA 6 TO VA VA -> 5 6 }T   : SETVA TO VA ;   T{ 9 SETVA VA -> 9 }T
DEFER DE   T{ ' DE CATCH -> -1 }T   T{ ' 1+ IS DE 4 DE -> 5 }T   : SETDE ['] 1- IS DE ;   T{ SETDE 4 DE -> 3 }T
T{ : CO 5 ; COMPILE-ONLY S" CO" ' EVALUATE CATCH NIP NIP -> -14 }T
T{ : A$b 3 ; a$B A$B -> 3 3 }T   T{ S" (X)" HEADER LAST HERE = -> -1 }T
: DUPE 1 ;  : DUPE2 DUPE ;  : DUPE 2 ;   T{ DUPE DUPE2 -> 2 1 }T
: DUPE DUPE 10 + ;   T{ DUPE -> 12 }T

// ---------------------------------------------------------------- the peephole, short words: LEN is what ; found out about a word's code
: LEN ( xt -- n )  3 - C@ ;   : OP ( xt i -- byte )  + C@ ;
: E1 1 + ;   : E2 -1 + ;   : E3 8 + ;   : E4 -8 + ;   : E5 0 + 0 - ;   : E6 5 + ;   : E7 1000 - ;   : E8 MIN-INT - ;
T{ ' E1 LEN ' E2 LEN ' E3 LEN ' E4 LEN ' E5 LEN ' E6 LEN ' E7 LEN -> 1 1 1 1 0 3 8 }T
T{ ' E1 C@ ' E2 C@ ' E3 C@ ' E4 C@ -> $28 $29 $2A $2B }T
T{ 7 E1 7 E2 7 E3 7 E4 7 E5 7 E6 7 E7 7 E8 -> 8 6 15 -1 7 12 -993 $8000000000000007 }T
: G1 5 AND ;   : G2 $FF00 OR ;   : G3 -1 XOR ;   T{ ' G1 LEN ' G2 LEN ' G3 LEN 6 G1 6 G2 6 G3 -> 5 9 5 4 $FF06 -7 }T
: G4 63 LSHIFT ;  : G5 4 RSHIFT ;  : G6 1 ARSHIFT ;  : G7 1 LROTATE ;  : G8 1 RROTATE ;  : G9 0 LSHIFT ;  : G10 64 RSHIFT ;
T{ ' G4 LEN ' G5 LEN ' G6 LEN ' G7 LEN ' G8 LEN ' G9 LEN ' G10 LEN -> 2 2 2 2 2 0 8 }T
T{ 1 G4 -1 G5 -5 G6 MIN-INT G7 1 G8 9 G9 -> MIN-INT $0FFFFFFFFFFFFFFF -3 1 MIN-INT 9 }T   T{ 5 G10 -> 5 64 RSHIFT }T
: H1 8 * ;  : H2 1 * ;  : H3 6 * ;  : H4 $8000000000000000 * ;  : H5 16 U/ ;  : H6 16 UMOD ;  : H7 1 UMOD ;  : H8 0 * ;  : H9 7 UMOD ;
T{ ' H1 LEN ' H2 LEN ' H3 LEN ' H4 LEN ' H5 LEN ' H6 LEN -> 2 0 5 2 2 5 }T
T{ 5 H1 5 H2 5 H3 5 H4 -1 H5 -1 H6 9 H7 5 H8 9 H9 -> 40 5 30 MIN-INT $0FFFFFFFFFFFFFFF 15 0 0 2 }T
: J1 5 = ;   : J2 300 < ;   : J3 0= ;   T{ ' J1 LEN 5 J1 6 J1 299 J2 300 J2 0 J3 -> 5 -1 0 -1 0 -1 }T
// pops and pushes
: K1 DROP 5 ;  : K2 + 5 ;  : K3 NIP 5 ;  : K4 + DUP ;  : K5 + 5 + ;  : K6 DROP DUP ;  : K7 XOR BASE ;  : K8 - 5 ;  : K9 * DUP ;
T{ ' K1 LEN ' K2 LEN ' K3 LEN ' K4 LEN ' K5 LEN ' K6 LEN ' K7 LEN -> 2 5 4 5 4 2 8 }T
T{ 1 2 K1 1 2 K2 1 2 K3 1 2 K4 -> 1 5 3 5 2 5 3 3 }T   T{ 1 2 K5 1 2 K6 7 2 K8 3 4 K9 -> 8 1 1 5 5 12 12 }T   T{ 5 6 K7 -> 3 BASE }T
: L1 OVER + ;  : L3 OVER - ;  : L4 OVER AND ;  : L5 OVER OR ;  : L6 OVER XOR ;  : L7 SWAP DROP ;  : L8 SWAP OVER ;
T{ ' L1 LEN ' L3 LEN ' L4 LEN ' L5 LEN ' L6 LEN ' L7 LEN ' L8 LEN -> 3 3 3 3 3 1 1 }T
T{ 3 5 L1 3 5 L3 3 5 L4 3 5 L5 3 5 L6 -> 3 8 3 2 3 1 3 7 3 6 }T   T{ 3 5 L7 3 5 L8 -> 5 5 3 5 }T
: M1 DUP >R 1+ R> DROP ;   : M2 >R DROP R@ R> + ;   T{ 5 M1 1 2 3 M2 -> 6 1 6 }T   T{ ' M1 LEN ' M2 LEN -> 0 0 }T
// comparisons before IF, WHILE, UNTIL
: N1 < IF 1 ELSE 2 THEN ;  : N2 5 = IF 1 ELSE 2 THEN ;  : N3 0< IF 1 ELSE 2 THEN ;  : N4 300 U>= IF 1 ELSE 2 THEN ;  : N5 0> IF 1 ELSE 2 THEN ;
T{ 1 2 N1 2 2 N1 -1 1 N1 -> 1 2 1 }T   T{ 5 N2 6 N2 -1 N3 0 N3 300 N4 299 N4 -1 N4 -> 1 2 1 2 1 2 1 }T   T{ 1 N5 0 N5 -1 N5 -> 1 2 2 }T
: N6 BEGIN 1- DUP 3 <= UNTIL ;  : N7 BEGIN DUP 3 <> WHILE 1- REPEAT ;  : N8 = 0= IF 1 ELSE 2 THEN ;   T{ 9 N6 9 N7 1 1 N8 1 2 N8 -> 3 3 2 1 }T
T{ ' N2 @ $FFFFFFFFFF AND -> $C10305608A }T   T{ ' N1 @ $FFFFFFFF AND -> $C103031E }T
// nothing is taken back over a branch's target, [ .. ], or the start of a word
: O1 IF DROP 5 THEN 1 + ;   : O2 IF 5 ELSE 6 THEN + ;   : O3 IF 1 = ELSE 2 = THEN IF 3 ELSE 4 THEN ;   : O4 5 BEGIN 1 + DUP 9 = UNTIL ;
T{ 7 8 1 O1 7 0 O1 -> 7 6 8 }T   T{ 10 1 O2 10 0 O2 -> 15 16 }T   T{ 1 1 O3 1 0 O3 2 0 O3 -> 3 4 3 }T   T{ O4 -> 9 }T
: O5 5 [ ] + ;   : O6 DROP [ ] 5 ;   T{ ' O5 LEN ' O6 LEN 1 O5 1 2 O6 -> 4 4 6 1 5 }T   : O7 IF + THEN DUP ;   T{ 1 2 1 O7 1 2 0 O7 -> 3 3 1 2 2 }T
// short words
: Q1 DUP * ;   : Q2 Q1 Q1 ;   : Q3 Q2 1+ ;   T{ ' Q1 LEN ' Q2 LEN ' Q3 LEN 3 Q3 -> 3 6 7 82 }T
: FIVE 5 ;   : Q4 FIVE + ;   : Q5 C13 ;   : Q6 Q5 XOR ;   T{ ' Q4 LEN 1 Q4 Q5 0 Q6 -> 3 6 C13 C13 }T
: Q7 R@ ;  : Q8 5 SQ4 ;   T{ ' Q7 LEN ' FAC LEN -> 0 0 }T   T{ 7 :NONAME 1+ ; EXECUTE -> 8 }T
T{ INLINE-MAX @ 0 INLINE-MAX ! -> 15 }T   : Q9 1+ ;   T{ ' Q9 LEN 5 Q9 -> 0 6 }T   T{ 99 INLINE-MAX ! -> }T
: Q10 1000 + 2000 XOR 3000 + 40 AND ;   : Q11 Q10 Q10 ;   : Q12 1000 + 2000 XOR 3000 + 4000 XOR ;   T{ ' Q10 LEN ' Q12 LEN ' Q11 LEN -> 29 0 0 }T
T{ 77 Q11 -> 77 1000 + 2000 XOR 3000 + 40 AND 1000 + 2000 XOR 3000 + 40 AND }T   T{ 15 INLINE-MAX ! -> }T

// ---------------------------------------------------------------- finding words
T{ S" DUP" (FIND) NIP -> ' DUP -1 }T   T{ S" dup" (FIND) NIP -> ' DUP -1 }T   T{ S" IF" (FIND) -> ' IF 3 -1 }T
T{ S" NOSUCHWORD" 2DUP (FIND) DROP D= -> -1 }T   T{ S" NOSUCHWORD" (FIND) NIP NIP -> 0 }T   T{ S" " (FIND) NIP NIP -> 0 }T
T{ S" ABCDEFGHIJKLMNOPQRSTUVWXYZABCDEFGHIJ" (FIND) NIP NIP -> 0 }T
T{ S" DUP" FORTH-WORDLIST SEARCH-WORDLIST -> ' DUP -1 }T   T{ S" IF" FORTH-WORDLIST SEARCH-WORDLIST -> ' IF 1 }T
T{ S" DUP" SYSTEM-WORDLIST SEARCH-WORDLIST -> 0 }T   T{ S" (KEY)" SYSTEM-WORDLIST (SEARCH) -> ' (KEY) 0 -1 }T
T{ BL WORD DUP FIND -> ' DUP -1 }T   T{ BL WORD ; FIND -> ' ; 1 }T   T{ BL WORD QQQ DUP FIND NIP SWAP COUNT NIP -> 0 3 }T
T{ S" WORDS" ROOT-WORDLIST SEARCH-WORDLIST -> ' WORDS -1 }T

// ---------------------------------------------------------------- parsing
T{ PARSE-NAME   abc  NIP -> 3 }T   T{ CHAR xyz -> 'x' }T   T{ CHAR ( PARSE ab( DROP DUP C@ SWAP 1+ C@ -> 'a' 'b' }T
T{ 'x' PARSE x NIP -> 0 }T   T{ 'x' WORD xxabcx COUNT NIP -> 3 }T   T{ ( a comment ) 1 /* one
   over lines */ 2 // to the end
   3 \ too
   4 -> 1 2 3 4 }T
T{ S" a b" NIP -> 3 }T   T{ S" 12" DROP S" 345" DROP C@ SWAP C@ -> '3' '1' }T
: STR1 S" hello" ;   T{ STR1 NIP STR1 DROP C@ STR1 + 1- C@ -> 5 'h' 'o' }T   : STR2 S" " 5 ;   T{ STR2 ROT DROP -> 0 5 }T
T{ S" 1 2 +" EVALUATE -> 3 }T   T{ S" INTERPRET 5 6" EVALUATE -> 5 6 }T   T{ S" S' 1 2' DROP" DROP C@ -> 'S' }T   : EV S" 3 4 *" EVALUATE ;   T{ EV -> 12 }T   T{ S" " EVALUATE -> }T

// ---------------------------------------------------------------- numbers
T{ S" 123" NUMBER? -> 123 1 }T   T{ S" -$1f" NUMBER? -> 0 }T   T{ S" $-1f" NUMBER? -> -31 1 }T   T{ S" %101" NUMBER? -> 5 1 }T
T{ S" #10" NUMBER? -> 10 1 }T   T{ S" 'a'" NUMBER? -> 97 1 }T   T{ S" 12a" NUMBER? -> 0 }T   T{ S" -" NUMBER? -> 0 }T   T{ S" $" NUMBER? -> 0 }T
T{ S" ." NUMBER? -> 0 }T   T{ S" -5." NUMBER? -> -5 -1 2 }T   T{ S" $10000000000000000." NUMBER? -> 0 1 2 }T
T{ S" $10000000000000000" NUMBER? -> 0 }T   T{ S" $FFFFFFFFFFFFFFFF" NUMBER? -> -1 1 }T   T{ S" 18446744073709551615" NUMBER? -> -1 1 }T
T{ S" 340282366920938463463374607431768211455." NUMBER? -> -1 -1 2 }T
T{ S" $100000000000000000000000000000000." NUMBER? -> 0 }T   T{ S" " NUMBER? -> 0 }T
T{ $1.  -2. -> 1 0 -2 -1 }T   : DLIT 5. -6. ;   T{ DLIT -> 5 0 -6 -1 }T
: TEXT= ( a n a n -- f )  ROT OVER <> IF 2DROP DROP FALSE EXIT THEN SAME? ;
T{ 123 0 <# #S #> S" 123" TEXT= -> -1 }T   T{ -1 -1 <# #S #> S" 340282366920938463463374607431768211455" TEXT= -> -1 }T
T{ 5 0 <# # # '.' HOLD # -1 SIGN #> S" -0.05" TEXT= -> -1 }T   T{ $ABCDEF. HEX <# #S #> DECIMAL S" ABCDEF" TEXT= -> -1 }T
T{ 0 0 S" 12345x" >NUMBER NIP -> 12345 0 1 }T   T{ 0 0 S" 18446744073709551617" >NUMBER NIP -> 1 1 0 }T
T{ HEX 0 0 S" fFg" >NUMBER DECIMAL NIP -> 255 0 1 }T   T{ '7' DIGIT? '8' DIGIT? 'a' DIGIT? '/' DIGIT? -> 7 -1 8 -1 0 0 }T

// ---------------------------------------------------------------- CATCH, THROW, the exceptions
: T1 5 THROW ;   T{ ' T1 CATCH -> 5 }T   T{ 1 2 ' + CATCH -> 3 0 }T   T{ 0 THROW -> }T
: T2 1 2 3 ['] T1 CATCH ;   T{ T2 -> 1 2 3 5 }T   : T3 >R T1 R> ;   T{ 7 ' T3 CATCH NIP -> 5 }T
: T4 ['] T1 CATCH 1+ THROW ;   T{ ' T4 CATCH -> 6 }T   T{ ' ABORT CATCH -> -1 }T
: T5 ABORT" no" 3 ;   T{ 0 T5 -> 3 }T   T{ 1 ' T5 CATCH NIP -> -2 }T   T{ S" nosuch" ' EVALUATE CATCH NIP NIP -> -13 }T
T{ S" '" ' EVALUATE CATCH NIP NIP -> -16 }T   T{ S" : " ' EVALUATE CATCH NIP NIP -> -16 }T
T{ S" CREATE A2345678901234567890123456789012" ' EVALUATE CATCH NIP NIP -> -19 }T
T{ S" CREATE A234567890123456789012345678901" ' EVALUATE CATCH -> 0 }T   T{ A234567890123456789012345678901 HERE = -> -1 }T
: TRY ( a n -- code )  ['] EVALUATE CATCH NIP NIP  0 STATE ! ;
T{ S" : Z LOOP" TRY 0<> -> -1 }T
: DZ 0 / ;   T{ 1 ' DZ CATCH NIP -> -10 }T   T{ 1 0 0 ' UM/MOD CATCH NIP NIP NIP -> -10 }T   T{ 1 5 5 ' UM/MOD CATCH NIP NIP NIP -> -11 }T
T{ 1 0 ' MOD CATCH NIP NIP -> -10 }T   T{ 1 0 ' U/MOD CATCH NIP NIP -> -10 }T
T{ BUF 1+ ' @ CATCH NIP -> -23 }T   T{ 5 BUF 2 + ' W! CATCH NIP NIP -> -23 }T   T{ $50000000 ' @ CATCH NIP -> -9 }T
T{ $50000000 ' EXECUTE CATCH NIP -> -280 }T
CREATE UNDEF $41 C, 0 C, 1 C,   T{ UNDEF ' EXECUTE CATCH NIP -> -256 }T
: UNDER BEGIN DROP AGAIN ;   T{ ' UNDER CATCH -> -4 }T   : OVERF BEGIN DUP AGAIN ;   T{ ' OVERF CATCH -> -3 }T
: ROVER BEGIN 0 >R AGAIN ;   T{ ' ROVER CATCH -> -5 }T
: DEEP RECURSE 1 DROP ;   T{ ' DEEP CATCH -> -5 }T   T{ 1 2 3 -> 1 2 3 }T
CREATE FAULT $49 C, 200 C, 1 C,   T{ FAULT ' EXECUTE CATCH NIP -> -258 }T

// an error in a device's handler: the software interrupt 62, vector 126
$70001000 CONSTANT IRQC   1 62 LSHIFT CONSTANT SOFT
: HANDLED  SOFT IRQC ! SOFT IRQC $30 + !  1 0 / DROP ;
: VEC! ( xt n -- )  8 * $10000 + >R 5 RSHIFT R@ 5 RSHIFT - $FFFFFF AND 8 LSHIFT $CB OR R> W! ;
' HANDLED 126 VEC!
: RAISE  SOFT IRQC $18 + !  SOFT IRQC $28 + !  1000 0 DO LOOP ;
T{ ' RAISE CATCH -> -10 }T   T{ ' RAISE CATCH -> -10 }T   T{ 1 2 + -> 3 }T

// ---------------------------------------------------------------- above 8 MB: longer literals, the far calls
$800000 HERE - 100 + ALLOT
T{ : HI1 SQ FAR1 ; 2 HI1 -> 16 }T   VARIABLE HV   T{ 5 HV ! HV @ HERE $800000 U> -> 5 -1 }T   : HVV HV @ 1+ ;   T{ HVV -> 6 }T
33 CON HC   T{ HC ' HC >BODY @ -> 33 33 }T   T{ $800000 ALLOT : HI2 HC HI1 ; HI2 -> 1185921 }T   55 CON HD   T{ HD -> 55 }T

CR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR
