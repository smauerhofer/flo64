// tasks.fs: the FORTH heap and the tasks (forth.md, "Tasks"). In the image as text; COLD compiles it behind core.fs.

// ================================================================ the FORTH heap
// FORTH-HEAP @ .. LISP-HEAP @ is a row of blocks, each at a multiple of 32: 32 bytes of header (the block's size, a multiple of 32,
// bit 0: in use; HEAP-MAGIC), then the data. FREE joins free neighbours, so two free blocks never touch. No word here does a PAUSE.
SYSTEM-WORDLIST CURRENT !
$A110CA7E CONSTANT HEAP-MAGIC
: HEAP-SIZE ( b -- u )  @ -32 AND ;
: HEAP-USED? ( b -- f )  @ 1 AND 0<> ;
: HEAP-NEXT ( b -- b' )  DUP HEAP-SIZE + ;
: HEAP-OK? ( b -- f )  DUP CELL+ @ HEAP-MAGIC = SWAP HEAP-SIZE 0<> AND ;
: HEAP-END? ( b -- f )  LISP-HEAP @ U>= ;
: HEAP-BYTES ( u -- n | 0 )  DUP $7FFFFFFF U> IF DROP 0 EXIT THEN 63 + -32 AND ;   // a block for u bytes; 0: too large
: HEAP-FIND ( a -- prev b -1 | 0 )   // the block with its data at a, and the one before it (0: none)
  32 - >R 0 FORTH-HEAP @
  BEGIN DUP HEAP-END? 0= WHILE
    DUP HEAP-OK? 0= IF 2DROP RDROP 0 EXIT THEN
    DUP R@ = IF RDROP -1 EXIT THEN
    NIP DUP HEAP-NEXT
  REPEAT 2DROP RDROP 0 ;
: HEAP-JOIN ( b -- )   // a free block and the one after it, if that is free too
  DUP HEAP-NEXT DUP HEAP-END? 0= IF DUP HEAP-USED? 0= IF @ SWAP +! EXIT THEN THEN 2DROP ;
: HEAP-SPLIT ( b n -- )   // block b keeps n bytes, free; the rest is a free block
  OVER HEAP-SIZE OVER - DUP 0= IF 2DROP DROP EXIT THEN
  >R 2DUP SWAP ! + R> OVER ! HEAP-MAGIC SWAP CELL+ ! ;
: HEAP-ROOM ( b -- u )   // its size, with the free block after it
  DUP HEAP-SIZE SWAP HEAP-NEXT DUP HEAP-END? IF DROP EXIT THEN
  DUP HEAP-USED? IF DROP ELSE HEAP-SIZE + THEN ;
: HEAP-CHECK ( -- b | 0 )   // the first block with a damaged header
  FORTH-HEAP @ BEGIN DUP HEAP-END? 0= WHILE DUP HEAP-OK? 0= IF EXIT THEN HEAP-NEXT REPEAT DROP 0 ;
LISP-HEAP @ FORTH-HEAP @ - FORTH-HEAP @ !   HEAP-MAGIC FORTH-HEAP @ CELL+ !   // empty
FORTH-WORDLIST CURRENT !

: ALLOCATE ( u -- a 0 | 0 -59 )   // the first free block that is large enough; not cleared
  HEAP-BYTES DUP 0= IF -59 EXIT THEN >R FORTH-HEAP @
  BEGIN DUP HEAP-END? 0= WHILE
    DUP HEAP-OK? 0= IF RDROP DROP 0 -59 EXIT THEN
    DUP HEAP-USED? 0= OVER HEAP-SIZE R@ U>= AND IF DUP R> HEAP-SPLIT 1 OVER +! 32 + 0 EXIT THEN
    HEAP-NEXT
  REPEAT DROP RDROP 0 -59 ;
: FREE ( a -- 0 | -60 )
  HEAP-FIND 0= IF -60 EXIT THEN
  DUP HEAP-USED? 0= IF 2DROP -60 EXIT THEN
  -1 OVER +! DUP HEAP-JOIN
  OVER IF OVER HEAP-USED? 0= IF DROP HEAP-JOIN 0 EXIT THEN THEN 2DROP 0 ;
: RESIZE ( a u -- a' 0 | a -61 )   // in place if there is room, else the data is copied
  HEAP-BYTES DUP 0= IF DROP -61 EXIT THEN >R
  DUP HEAP-FIND 0= IF RDROP -61 EXIT THEN NIP
  DUP HEAP-USED? 0= IF RDROP DROP -61 EXIT THEN
  DUP HEAP-ROOM R@ U>= IF -1 OVER +! DUP HEAP-JOIN DUP R> HEAP-SPLIT 1 SWAP +! 0 EXIT THEN
  HEAP-SIZE 32 - R> 32 - ALLOCATE IF 2DROP -61 EXIT THEN      ( a old a' )
  >R OVER R@ ROT MOVE FREE DROP R> 0 ;

// ================================================================ the user area
// A task is named by its r31. The offsets are those of memmap.inc.
SYSTEM-WORDLIST CURRENT !
: (USER) ( off "name" -- )  >R : POSTPONE UP@ R> POSTPONE LITERAL POSTPONE + POSTPONE ; ;
-1024 (USER) STATUS
-1016 (USER) LINK
-952 (USER) 'LSP
-680 (USER) MS-LEFT
-672 (USER) TASK-ERROR
88 (USER) TASK-XT
96 (USER) L0
104 (USER) 'LSTACK
-664 (USER) PINS
-656 (USER) BCUR
-648 (USER) ENDED
VARIABLE #USER   128 #USER !
: U! ( x task off -- )  + ! ;
FORTH-WORDLIST CURRENT !
112 (USER) BLK   // the block that is interpreted, 0: none
120 (USER) SCR   // the block of LIST
$3BF00C00 CONSTANT OPERATOR
: HIS ( task a -- a' )  UP@ - + ;   // the task's own of a user variable: CLOCK BASE HIS @
: USER ( "name" -- )  #USER @ 1016 > ABORT" the user area is full" #USER @ (USER) 8 #USER +! ;

// ================================================================ making tasks
SYSTEM-WORDLIST CURRENT !
: (HALTED) ( -- )  BEGIN STOP AGAIN ;
: BUILD ( task -- )   // asleep, its stacks empty, its variables as at the start; S0, R0, the buffers and the name stay
  >R 0 R@ -1024 U!
  R@ 32 - @ DUP R@ -1008 U! DUP 1+ R@ -976 U! 2047 - R@ -984 U!      // S0: PSP, PSPH, PSPL
  R@ 24 - @ DUP R@ -1000 U! DUP 1+ R@ -960 U! 1535 - R@ -968 U!      // R0: RSP, RSPH, RSPL, 64 cells for INTR and EXC below
  0 R@ -992 U! $1C00 R@ -928 U! 0 R@ -680 U! 0 R@ -672 U!            // FP, FST (TRUE FTRAPS), MS-LEFT, TASK-ERROR
  10 R@ -128 U! 0 R@ -120 U! 0 R@ -40 U! R@ 56 - @ R@ -104 U!        // BASE, STATE, HANDLER, HLD
  OPERATOR 8 - R@ 8 - 96 MOVE                                        // CURRENT, #ORDER, CONTEXT, 'KEY, 'EMIT
  R@ 104 + @ ?DUP IF FREE DROP THEN  R@ 952 - 24 0 FILL  R> 96 + 32 0 FILL ;   // no Lisp stack
: NEW-TASK ( bufs -- task )   // from the FORTH heap: the user area, the buffers, two stacks of 2 KB each; not yet in the ring
  DUP 6144 + DUP ALLOCATE ABORT" TASK: no room in the FORTH heap"
  DUP ROT 0 FILL 1024 + SWAP
  OVER 1024 + + 2040 + 2DUP SWAP -24 U! 2048 + OVER -32 U! ;
: ENTER ( task -- )  OPERATOR 1016 - @ OVER -1016 U! OPERATOR -1016 U! ;   // into the ring behind OPERATOR
: SMALL ( task -- )  DUP 1280 + 2DUP SWAP -56 U! OVER -48 U! BUILD ;   // HOLD and PAD
: UNNAMED ( xt -- task )   // what TASK makes, for a word xt that is there already
  512 NEW-TASK TUCK 88 U! DUP ENTER DUP SMALL ;
: (TASK) ( bufs "name" -- task )
  NEW-TASK  CREATE DUP , HERE 40 - OVER 88 U!  DUP ENTER
  DOES> ( -- task ) @ ;
: (UNHOOK) ( task a -- task )  2DUP @ = IF 0 SWAP ! ELSE DROP THEN ;
$3BF06800 CONSTANT EVENTS   EVENTS 2048 ERASE
: EVENT ( k -- a )  5 LSHIFT EVENTS + ;   // the record of interrupt k (devices.fs): its second cell is a task that waits for it
: LET-GO ( task -- task )   // it waits for no key, no room; it owns nothing
  IN-WAIT (UNHOOK) OUT-WAIT (UNHOOK) SCREEN (UNHOOK) SERIAL (UNHOOK) KEYS (UNHOOK) CARD (UNHOOK)
  'KEYBOARD (UNHOOK)  64 0 DO I EVENT CELL+ (UNHOOK) LOOP ;
FORTH-WORDLIST CURRENT !
: TASK ( "name" -- )   // HOLD and PAD have 256 bytes each
  512 (TASK) SMALL ;
: TERMINAL ( "name" -- )   // with TIB and WORD's buffer too: it can interpret
  3072 (TASK) DUP 1024 + OVER -72 U! DUP 2048 + OVER -64 U!
  DUP 3072 + 2DUP SWAP -56 U! OVER -48 U! BUILD ;
: ACTIVATE ( task -- )   // the rest of the definition becomes the task's code; the definition ends here for its caller
  R> SWAP DUP UP@ = ABORT" ACTIVATE: the running task"  LET-GO
  DUP 24 - @ 0 OVER ! ['] (HALTED) OVER 8 - ! ROT OVER 16 - ! 24 - OVER -1000 U!   // R0: 0, (HALTED), the code
  DUP 32 - @ 0 OVER ! 0 OVER 8 - ! 16 - OVER -1008 U!                              // S0: T, S
  0 OVER -992 U! 0 OVER -40 U! 0 OVER -680 U! 0 OVER -672 U!
  0 OVER -664 U! 0 OVER 112 U! WAKE ;   // no LOAD
: HALT ( task -- )  ACTIVATE (HALTED) ;
: KILL ( task -- )   // out of the ring, its memory back to the FORTH heap; its name names no task any more
  DUP OPERATOR = ABORT" KILL: OPERATOR"  DUP UP@ = ABORT" KILL: the running task"
  OPERATOR BEGIN DUP 1016 - @ 2 PICK <> WHILE
    1016 - @ DUP OPERATOR = ABORT" KILL: not a task" REPEAT
  OVER 1016 - @ SWAP 1016 - !  LET-GO
  DUP 104 + @ ?DUP IF FREE DROP THEN  1024 - FREE DROP ;
: GET ( facility -- )  BEGIN DUP @ DUP 0<> SWAP UP@ <> AND WHILE PAUSE REPEAT UP@ SWAP ! ;
: RELEASE ( facility -- )  DUP @ UP@ = IF 0 SWAP ! ELSE DROP THEN ;
: .NAME ( xt -- )  DUP 8 - SWAP 4 - C@ TUCK - SWAP TYPE ;
: .TASKS ( -- )   // the ring; * the running one
  OPERATOR BEGIN
    CR DUP UP@ = IF ." * " ELSE 2 SPACES THEN
    DUP 1024 - @ IF ." awake   " ELSE ." asleep  " THEN
    DUP 88 + @ ?DUP IF .NAME ELSE ." OPERATOR" THEN
    DUP 672 - @ ?DUP IF ."   stopped by error " . THEN
    1016 - @ DUP OPERATOR = UNTIL DROP ;

// ================================================================ time
COMPUTER-WORDLIST CURRENT !
: CPU-HZ ( -- u )  $70000004 W@ ;
: CYCLES ( -- u )  $70002040 @ ;   // the clock's ticks since reset
: MS ( n -- )   // the task sleeps for n milliseconds, the first a part of one; n <= 0: a PAUSE
  0 MAX DUP MS-LEFT ! 0= IF PAUSE EXIT THEN
  BEGIN 0 STATUS ! MS-LEFT @ WHILE PAUSE REPEAT 1 STATUS ! ;
FORTH-WORDLIST CURRENT !
