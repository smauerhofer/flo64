// bench.fs: small programs whose ticks and instructions are counted (make bench; ../cpu/perf.md). Only in an image for the simulation.

$70004000 CONSTANT PERF-IO
: COUNTER ( off -- n )  PERF-IO + @ ;
: BENCH ( "name" -- )  \ runs it once for the caches, then counts
  >IN @ PARSE-NAME TYPE >IN ! '  DUP EXECUTE DROP
  7 PERF-IO W!  EXECUTE  0 PERF-IO W!
  ."  result " .  ." ticks " $08 COUNTER .  ." instructions " $58 COUNTER .  ." jumps " $60 COUNTER .  ." stack " $68 COUNTER . CR ;

// ---- the programs, each ( -- result )
CREATE FLAGS 2048 ALLOT
: SIEVE ( -- n )  FLAGS 2048 1 FILL  0
  2048 0 DO FLAGS I + C@ IF  I DUP + 3 + DUP I +
    BEGIN DUP 2048 < WHILE 0 OVER FLAGS + C! OVER + REPEAT 2DROP 1+ THEN LOOP ;
: FIB ( n -- n )  DUP 2 < IF DROP 1 ELSE DUP 1- RECURSE SWAP 2 - RECURSE + THEN ;
: FIB16 ( -- n )  16 FIB ;
CREATE CELLS1 64 CELLS ALLOT
: 'C ( i -- a )  CELLS CELLS1 + ;
: SORT ( -- n )  64 0 DO I 37 * 63 AND I 'C ! LOOP
  63 0 DO 63 I - 0 DO I 'C @ I 1+ 'C @ 2DUP > IF I 'C ! I 1+ 'C ! ELSE 2DROP THEN LOOP LOOP  10 'C @ ;
CREATE MA 64 CELLS ALLOT   CREATE MB 64 CELLS ALLOT
: M@ ( row col m -- x )  >R SWAP 3 LSHIFT + CELLS R> + @ ;
: MATRIX ( -- n )  64 0 DO I MA I CELLS + ! I 3 + MB I CELLS + ! LOOP  0
  8 0 DO 8 0 DO 0 8 0 DO J I MA M@ I J MB M@ * + LOOP + LOOP LOOP ;
: CRC ( -- n )  -1  256 0 DO I $FF AND XOR 8 0 DO DUP 1 AND IF 1 RSHIFT $EDB88320 XOR ELSE 1 RSHIFT THEN LOOP LOOP INVERT $FFFFFFFF AND ;
VARIABLE TOTAL   VARIABLE STEPS
: COLLATZ ( -- n )  0 TOTAL !  60 1 DO I BEGIN DUP 1 <> WHILE DUP 1 AND 0= IF 2 U/ ELSE 3 * 1+ THEN 1 TOTAL +! REPEAT DROP LOOP  TOTAL @ ;
: SOURCE1 ( -- a n )  S" : ZZ 0 SWAP 0 DO I DUP * 5 + 3 AND + DUP 100 > IF 7 - THEN LOOP ;" ;
: COMPILER ( -- n )  HERE 20 0 DO SOURCE1 EVALUATE LOOP HERE SWAP - ;
TASK OTHER   : SPINS  OTHER ACTIVATE BEGIN PAUSE AGAIN ;
: SWITCH ( -- n )  SPINS 500 0 DO PAUSE LOOP OTHER HALT PAUSE 1000 ;   \ 1000 changes of the task
: SAME ( -- n )  1000 0 DO PAUSE LOOP 1000 ;   \ nobody else is awake

CR
BENCH SWITCH   BENCH SAME   BENCH SIEVE   BENCH FIB16   BENCH SORT   BENCH MATRIX   BENCH CRC   BENCH COLLATZ   BENCH COMPILER
