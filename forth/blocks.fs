// blocks.fs: the card, the blocks, source blocks, the volume, INSTALL (forth.md, "The card and the blocks"). In the image as text;
// COLD compiles it behind tasks.fs. What is on the card is flo32's: its fields have 32 bits, so W@ and W! here.

// ================================================================ the card in SPI mode (../spi/spi.md)
SYSTEM-WORDLIST CURRENT !
: LATE? ( t ms -- f )  SWAP MILLIS @ SWAP - < ;   // more than ms milliseconds since MILLIS was t
: TAKE ( facility -- f )  DUP @ UP@ <> SWAP GET ;   // GET; f: it was not mine before
: LET ( f facility -- )  SWAP IF RELEASE ELSE DROP THEN ;
: WITH-CARD ( i*x xt -- j*x )  CARD TAKE >R CATCH R> CARD LET THROW ;   // for one task at a time, also when it THROWs

$70007000 CONSTANT SD
VARIABLE SD-SIZE    // the card's blocks of 512 bytes; 0: it is not started
VARIABLE SD-SHIFT   // 0: it counts blocks (SDHC), 9: bytes (SDSC)
: SD-IDLE ( -- )  BEGIN SD 16 + W@ 4 AND 0= UNTIL ;
: SD-FLUSH ( -- )  BEGIN SD 16 + W@ 4 AND SD W@ OR 0= UNTIL ;   // idle, and nothing received is left: a full FIFO stops the clock
: SD-CTRL! ( x -- )  SD-FLUSH SD 20 + W! SD-FLUSH ;   // 8: the chip select, $40: what comes in is not kept
: SD-FF ( n -- )  SD-IDLE SD 28 + W! ;   // READ: n bytes of $FF
: SD-IN ( -- c )  $FF SD W! BEGIN SD W@ ?DUP UNTIL 255 AND ;
: SD-CMD ( arg n crc -- r1 )   // command n; its answer R1, 255: none
  SD-FLUSH  $FF SD W!  SWAP 64 OR SD W!
  SWAP 4 0 DO DUP 24 RSHIFT SD W! 8 LSHIFT LOOP DROP  SD W!  SD-FLUSH
  16 0 DO SD-IN DUP 128 AND 0= IF UNLOOP EXIT THEN DROP LOOP 255 ;
: SD-WORD ( -- u )  0 4 0 DO 8 LSHIFT SD-IN OR LOOP ;
: SD-CLOSE ( -- )  $40 SD-CTRL! $FF SD W! 0 SD-CTRL! ;   // no chip select, and 8 clocks: the card lets go of its wire
: SD-SLOW ( -- )  SD-IDLE CPU-HZ 1- 800000 U/ SD 24 + W! ;   // 400 kHz at most
: SD-FAST ( -- )  SD-IDLE CPU-HZ 1- 50000000 U/ SD 24 + W! ;   // 25 MHz
: SD-WAIT ( ms c -- c' )   // the first byte that is not c; c: none within ms milliseconds
  MILLIS @ BEGIN  DUP 3 PICK LATE?  SD-IN DUP 4 PICK <> IF >R 2DROP 2DROP R> EXIT THEN
    DROP IF DROP NIP EXIT THEN PAUSE AGAIN ;
: SD-TOKEN ( -- f )  250 $FF SD-WAIT $FE = ;   // the start of a block that the card sends
: SD-SPI ( -- f )   // CMD0. After a reset in the middle of a block the card sends its rest first and hears nothing: twice, then
  SD-SLOW  2 0 DO
    $40 SD-CTRL! 10 SD-FF 8 SD-CTRL!
    10 0 DO 0 0 $95 SD-CMD 1 = IF UNLOOP UNLOOP -1 EXIT THEN LOOP
    $48 SD-CTRL! 600 SD-FF
  LOOP 0 ;
: SD-READY ( x -- f )   // ACMD41 until the card is ready, a second at most
  MILLIS @ BEGIN  DUP 1000 LATE?  0 55 1 SD-CMD DROP  2 PICK 41 1 SD-CMD 0= IF DROP 2DROP -1 EXIT THEN
    IF 2DROP 0 EXIT THEN PAUSE AGAIN ;
: SD-REGISTER ( a n -- f )   // command n: 16 bytes of the card to a
  0 SWAP 1 SD-CMD IF DROP 0 EXIT THEN  SD-TOKEN 0= IF DROP 0 EXIT THEN
  16 0 DO SD-IN OVER I + C! LOOP DROP  SD-IN SD-IN 2DROP -1 ;
COMPUTER-WORDLIST CURRENT !
CREATE SD-CSD ( -- a ) 16 ALLOT   // the card's registers, 16 bytes each
CREATE SD-CID ( -- a ) 16 ALLOT
SYSTEM-WORDLIST CURRENT !
: CSD@ ( i -- c )  SD-CSD + C@ ;
: SD-CAPACITY ( -- u )   // from the CSD: version 2 (SDHC, SDXC), or 1
  0 CSD@ 6 RSHIFT 1 = IF 7 CSD@ 63 AND 16 LSHIFT 8 CSD@ 8 LSHIFT OR 9 CSD@ OR 1+ 10 LSHIFT EXIT THEN
  6 CSD@ 3 AND 10 LSHIFT 7 CSD@ 2 LSHIFT OR 8 CSD@ 6 RSHIFT OR 1+
  9 CSD@ 3 AND 2* 10 CSD@ 7 RSHIFT + 5 CSD@ 15 AND + 7 - LSHIFT ;
: SD-START ( -- f )
  SD-SPI 0= IF 0 EXIT THEN
  $1AA 8 $87 SD-CMD  DUP 5 = IF DROP 0 ELSE   // 5: a card of version 1 does not know CMD8
    1 <> IF 0 EXIT THEN  SD-WORD $FFF AND $1AA <> IF 0 EXIT THEN  $40000000 THEN
  DUP SD-READY 0= IF DROP 0 EXIT THEN
  9 SD-SHIFT !
  IF 0 58 1 SD-CMD IF 0 EXIT THEN SD-WORD $40000000 AND IF 0 SD-SHIFT ! THEN THEN
  SD-SHIFT @ IF 512 16 1 SD-CMD IF 0 EXIT THEN THEN
  SD-FAST  SD-CSD 9 SD-REGISTER 0= IF 0 EXIT THEN  SD-CID 10 SD-REGISTER 0= IF 0 EXIT THEN
  SD-CAPACITY SD-SIZE ! -1 ;
: SD-UP ( -- f )  0 SD-SIZE ! SD-START SD-CLOSE ;   // starts the card
: SD-UP? ( -- f )  SD-SIZE @ IF -1 ELSE SD-UP THEN ;   // unless it is started
: SD-GET ( a lba -- f )   // a block of 512 bytes, 8 at a time
  SD-SHIFT @ LSHIFT 17 1 SD-CMD IF DROP 0 EXIT THEN  SD-TOKEN 0= IF DROP 0 EXIT THEN
  514 SD-FF  64 0 DO BEGIN SD 16 + W@ 16 AND UNTIL SD 8 + @ OVER ! CELL+ LOOP DROP  SD-FLUSH -1 ;
: SD-PUT ( a lba -- f )
  SD-SHIFT @ LSHIFT 24 1 SD-CMD IF DROP 0 EXIT THEN
  $48 SD-CTRL! $FF SD W! $FE SD W!
  64 0 DO DUP @ BEGIN SD 16 + W@ 16 RSHIFT 31 AND 9 < UNTIL SD 8 + ! CELL+ LOOP DROP
  SD-IDLE $FFFFFFFF SD H!  8 SD-CTRL!
  50 $FF SD-WAIT 31 AND 5 <> IF 0 EXIT THEN   // 5: it has the block
  1000 0 SD-WAIT 0<> ;   // 0 as long as it writes
: SD-DO ( a lba xt -- f )   // SD-GET or SD-PUT: three tries, the card started again between them
  3 0 DO
    SD-UP? 0= IF LEAVE THEN
    OVER SD-SIZE @ U>= IF LEAVE THEN
    8 SD-CTRL!  2 PICK 2 PICK 2 PICK EXECUTE SD-CLOSE IF 2DROP DROP -1 UNLOOP EXIT THEN
    0 SD-SIZE !
  LOOP 2DROP DROP 0 ;

COMPUTER-WORDLIST CURRENT !
: SD-INIT ( -- 0 | -33 )  ['] SD-UP WITH-CARD IF 0 ELSE -33 THEN ;   // starts the card again
: SD-READ ( a lba -- 0 | -33 )  ['] SD-GET ['] SD-DO WITH-CARD IF 0 ELSE -33 THEN ;   // 512 bytes; a: a multiple of 8
: SD-WRITE ( a lba -- 0 | -34 )  ['] SD-PUT ['] SD-DO WITH-CARD IF 0 ELSE -34 THEN ;
: SD-BLOCKS ( -- u )  ['] SD-UP? WITH-CARD DROP SD-SIZE @ ;   // the card's blocks of 512 bytes, 0: no card
: SD-INFO ( -- )
  SD-BLOCKS ?DUP 0= IF ." no card" CR EXIT THEN
  SD-SHIFT @ IF ." SDSC" ELSE ." SDHC/SDXC" THEN ."  card, " DUP 11 RSHIFT U. ." MB, " 3 RSHIFT U. ." blocks of 4 KB, "
  SD-CID 3 + 5 TYPE CR ;

// ---- the time: seconds since 2020-01-01 (since COLD, until somebody sets it)
SYSTEM-WORDLIST CURRENT !
VARIABLE TIME0
COMPUTER-WORDLIST CURRENT !
: NOW ( -- secs )  TIME0 @ MILLIS @ 1000 U/ + ;
: NOW! ( secs -- )  MILLIS @ 1000 U/ - TIME0 ! ;

// a date is counted in days since 2020-01-01; H. Hinnant's civil_from_days and days_from_civil, whose days begin 18262 earlier
: DAYS>DATE ( days -- day month year )
  737730 +  146097 /MOD 400 * SWAP                                          ( y0 doe )
  DUP DUP 1460 / - OVER 36524 / + OVER 146096 / - 365 /                     ( y0 doe yoe )
  ROT OVER + -ROT  DUP 365 * OVER 4 / + SWAP 100 / - -                      ( y doy )
  DUP 5 * 2 + 153 /  DUP 153 * 2 + 5 / ROT SWAP - 1+                        ( y mp day )
  SWAP DUP 10 < IF 3 + ELSE 9 - THEN  ROT OVER 3 < IF 1+ THEN ;
: DATE>DAYS ( day month year -- days )
  OVER 3 < IF 1- THEN  400 /MOD 146097 * >R
  SWAP DUP 2 > IF 3 - ELSE 9 + THEN 153 * 2 + 5 /  ROT + 1-                 ( yoe doy )
  SWAP DUP 365 * OVER 4 / + SWAP 100 / - +  R> + 737730 - ;
: .0R ( u w -- )  BASE @ >R DECIMAL  >R 0 <# R> 0 ?DO # LOOP #> TYPE  R> BASE ! ;   // w digits, with zeros in front
: .STAMP ( secs -- )   // yyyy-mm-dd hh:mm:ss
  86400 /MOD DAYS>DATE 4 .0R '-' EMIT 2 .0R '-' EMIT 2 .0R SPACE
  60 /MOD 60 /MOD 2 .0R ':' EMIT 2 .0R ':' EMIT 2 .0R ;

// ================================================================ the 16 buffers of 4 KB
// BTAB has 16 bytes for each: the block in it (-1: none), its state (bit 0: changed, bit 1: damaged, its CRC is wrong).
SYSTEM-WORDLIST CURRENT !
$3BF05800 CONSTANT BTAB
$3BF06000 CONSTANT CRC-TAB
$3BF10000 CONSTANT BUFS
$900DF00D CONSTANT SRC-MAGIC
$900DF11E CONSTANT DIR-MAGIC
$900DCA4D CONSTANT VOL-MAGIC
VARIABLE B-NEXT
: CRC-INIT ( -- )
  256 0 DO I 8 0 DO DUP 1 RSHIFT SWAP 1 AND IF $EDB88320 XOR THEN LOOP CRC-TAB I 4 * + W! LOOP ;
CRC-INIT   // for CRC32, in forth.s
: B-DATA ( i -- a )  12 LSHIFT BUFS + ;
: B-TAB ( i -- e )  16 * BTAB + ;
: STAMPED? ( a -- f )  W@ DUP SRC-MAGIC = SWAP DIR-MAGIC = OR ;   // a block with a version, a time and a CRC
: STAMP ( a -- )  NOW OVER 52 + W!  1 OVER 44 + DUP W@ ROT + SWAP W!  DUP 64 + 4032 CRC32 SWAP 48 + W! ;
: DAMAGED ( a -- f )   // version 0: FORTH has never written it, there is no CRC
  DUP STAMPED? 0= OVER 44 + W@ 0= OR IF DROP 0 EXIT THEN  DUP 64 + 4032 CRC32 SWAP 48 + W@ <> ;
: B-MOVE ( a u xt -- ior )   // SD-READ or SD-WRITE: the card's 8 blocks for block u
  SWAP 3 LSHIFT 8 0 DO  2 PICK I 9 LSHIFT + OVER I + 3 PICK EXECUTE ?DUP IF >R 2DROP DROP R> UNLOOP EXIT THEN LOOP 2DROP DROP 0 ;
: B-SAVE ( i -- )   // onto the card, if it was changed
  DUP B-TAB DUP @ 0< SWAP CELL+ @ 1 AND 0= OR IF DROP EXIT THEN
  0 OVER B-TAB CELL+ !  DUP B-DATA DUP STAMPED? IF DUP STAMP THEN
  OVER B-TAB @ ['] SD-WRITE B-MOVE ?DUP IF 1 ROT B-TAB CELL+ ! THROW THEN DROP ;
: PINNED ( -- x )   // the LOADs of all tasks, 4 bits for each buffer
  0 UP@ BEGIN DUP 664 - @ ROT OR SWAP 1016 - @ DUP UP@ = UNTIL DROP ;
: B-FREE ( -- i )   // the next buffer in turn that no LOAD reads
  PINNED 16 0 DO  B-NEXT @ DUP 1+ 15 AND B-NEXT !  2DUP 4 * RSHIFT 15 AND 0= IF NIP UNLOOP EXIT THEN DROP LOOP -275 THROW ;
: B-FIND ( u -- i | -1 )  16 0 DO I B-TAB @ OVER = IF DROP I UNLOOP EXIT THEN LOOP DROP -1 ;
: B-GET ( u f -- a )   // block u in a buffer; f: read, if it is not there
  >R SD-UP? 0= IF -33 THROW THEN  DUP SD-SIZE @ 3 RSHIFT U>= IF -35 THROW THEN
  DUP B-FIND DUP 0< IF DROP
    B-FREE DUP B-SAVE  -1 OVER B-TAB !  0 OVER B-TAB CELL+ !
    R@ IF 2DUP B-DATA SWAP ['] SD-READ B-MOVE THROW  DUP B-DATA DAMAGED 2 AND OVER B-TAB CELL+ ! THEN
    2DUP B-TAB !
  THEN RDROP NIP DUP B-TAB BCUR ! B-DATA ;
: B-SAVES ( -- )  16 0 DO I B-SAVE LOOP ;

FORTH-WORDLIST CURRENT !
// The address is good until the task's next PAUSE or BLOCK; UPDATE belongs to the task's last BLOCK or BUFFER.
: BLOCK ( u -- a )  -1 ['] B-GET WITH-CARD ;
: BUFFER ( u -- a )  0 ['] B-GET WITH-CARD ;
: UPDATE ( -- )  BCUR @ ?DUP 0= IF -35 THROW THEN 1 SWAP CELL+ ! ;
: SAVE-BUFFERS ( -- )  ['] B-SAVES WITH-CARD ;
: EMPTY-BUFFERS ( -- )  16 0 DO 0 -1 I B-TAB 2! LOOP  0 BCUR ! ;
: FLUSH ( -- )  SAVE-BUFFERS EMPTY-BUFFERS ;
: BLOCKS ( -- u )  SD-BLOCKS 3 RSHIFT ;
: DAMAGED? ( -- f )  BCUR @ DUP IF CELL+ @ 2 AND 0<> THEN ;   // the last BLOCK

// ================================================================ source blocks
// A header of 64 bytes: SRC-MAGIC, + 4 the title (32 characters), + 36 the next block, + 40 the shadow block, + 44 version, + 48 CRC,
// + 52 time, + 56 kind, + 57 format (1: Scheme), + 58 flags; then 56 lines of 72 characters.
SYSTEM-WORDLIST CURRENT !
: SRC-CHECK ( a -- a )  DUP W@ SRC-MAGIC <> IF -259 THROW THEN  DAMAGED? IF -261 THROW THEN ;
: PIN ( i -- )  2 LSHIFT PINS @ OVER RSHIFT 15 AND 15 = IF -275 THROW THEN 1 SWAP LSHIFT PINS +! ;   // one more LOAD of this task reads it
: CLEAN ( a n -- )  0 ?DO COUNT BL MAX EMIT LOOP DROP ;   // TYPE, control characters as spaces
: U.0 ( u -- )  0 <# #S #> TYPE ;
: SCR-BLOCK ( -- a )  SCR @ BLOCK SRC-CHECK ;
FORTH-WORDLIST CURRENT !
: LOAD ( u -- )   // interprets block u, then the one it CHAINs to
  PINS @ >R BEGIN
    >R R@ BLOCK SRC-CHECK  DUP 57 + C@ 1 = IF -278 THROW THEN
    BCUR @ BTAB - 4 RSHIFT PIN  0 ENDED !
    64 + 4032 R@ ['] (EVAL) CATCH
    R> R@ PINS !  SWAP ?DUP IF NIP THROW THEN
    ENDED @ 0 ENDED ! IF DROP 0 ELSE BLOCK 36 + W@ THEN
  DUP 0= UNTIL DROP RDROP ;
: THRU ( u1 u2 -- )  2DUP > IF 2DROP EXIT THEN  1+ SWAP DO I LOAD LOOP ;
: \S ( -- )  SOURCE >IN ! DROP ;   // the rest of the source is skipped
: ?\S ( f -- )  IF \S THEN ;
: \\S ( -- )  -1 ENDED ! \S ;   // and LOAD does not go on with the next block
: ?\\S ( f -- )  IF \\S THEN ;
: NEW-SOURCE ( u -- )  DUP SCR !  BUFFER DUP 64 ERASE  DUP 64 + 4032 BL FILL  SRC-MAGIC SWAP W!  UPDATE ;
: LINE ( n -- a )  DUP 55 U> IF -24 THROW THEN  72 * SCR-BLOCK 64 + + ;   // line n of block SCR
: LIST ( u -- )
  DUP SCR ! SCR-BLOCK  '[' EMIT SWAP U.0 ." ] "  DUP 4 + 32 CLEAN
  DUP 36 + W@ ?DUP IF ."  next " U.0 THEN  DUP 40 + W@ ?DUP IF ."  shadow " U.0 THEN  ."  version " DUP 44 + W@ U.0
  57 + C@ 1 = IF ."  scheme" THEN
  56 0 DO CR I 2 U.R SPACE I LINE 72 CLEAN LOOP CR ;
: TITLE ( a n -- )  SCR-BLOCK 4 + DUP 32 BL FILL SWAP 32 MIN MOVE UPDATE ;
: CHAIN ( u -- )  SCR-BLOCK 36 + W! UPDATE ;   // LOAD goes on with block u, 0: with none
: SHADOW ( u -- )  SCR-BLOCK 40 + W! UPDATE ;   // block u documents this one, 0: none
: DOC ( u -- )  BLOCK SRC-CHECK 40 + W@ ?DUP 0= IF -264 THROW THEN LIST ;
: INDEX ( u1 u2 -- )   // the titles of the source blocks
  BEGIN 2DUP <= WHILE
    OVER BLOCK DUP W@ SRC-MAGIC = IF CR 2 PICK 6 U.R SPACE 4 + 32 CLEAN ELSE DROP THEN  SWAP 1+ SWAP
  REPEAT 2DROP CR ;

// ---- a part of the source only if ..: [DEFINED] INVADERS [IF] INVADERS \\S [THEN]
SYSTEM-WORDLIST CURRENT !
: UPPER ( c -- c' )  DUP 'a' 'z' 1+ WITHIN IF 32 - THEN ;
: SAME-NAME? ( a1 n1 a2 n2 -- f )   // small and capital letters alike
  ROT OVER <> IF DROP 2DROP 0 EXIT THEN
  0 ?DO OVER I + C@ UPPER OVER I + C@ UPPER <> IF 2DROP 0 UNLOOP EXIT THEN LOOP 2DROP -1 ;
: (SKIP) ( -- )   // up to the [ELSE] or [THEN] that belongs to this [IF]
  1 BEGIN PARSE-NAME DUP WHILE
    2DUP S" [IF]" SAME-NAME? IF 2DROP 1+ ELSE
    2DUP S" [ELSE]" SAME-NAME? IF 2DROP DUP 1 = IF DROP EXIT THEN ELSE
    S" [THEN]" SAME-NAME? IF 1- DUP 0= IF DROP EXIT THEN THEN THEN THEN
  REPEAT 2DROP DROP ;
FORTH-WORDLIST CURRENT !
: [IF] ( f -- )  0= IF (SKIP) THEN ; IMMEDIATE
: [ELSE] ( -- )  (SKIP) ; IMMEDIATE
: [THEN] ( -- ) ; IMMEDIATE
: [DEFINED] ( "name" -- f )  BL WORD FIND NIP 0<> ; IMMEDIATE
: [UNDEFINED] ( "name" -- f )  BL WORD FIND NIP 0= ; IMMEDIATE

// ================================================================ the volume
// Block 0: VOL-MAGIC, + 4 version, + 8 startup block, + 12 the root directory, + 16 the name, + 64 the ranges, 16 bytes each: the name
// (8 capitals, spaces behind), the first block, how many. The first range with the name 0 is behind the last one.
SYSTEM-WORDLIST CURRENT !
: VOL ( -- a )  0 BLOCK DUP W@ VOL-MAGIC <> IF -262 THROW THEN ;
: PACK8 ( a n -- x )   // a range's name as a cell
  DUP 8 U> IF -19 THROW THEN  0 -ROT
  8 0 DO 7 I - 2DUP > IF 2 PICK + C@ UPPER ELSE DROP BL THEN >R ROT 8 LSHIFT R> OR -ROT LOOP 2DROP ;
: RANGE-FIND ( x -- e | 0 )  VOL 64 + BEGIN DUP @ WHILE 2DUP @ = IF NIP EXIT THEN 16 + REPEAT 2DROP 0 ;
: (RANGE) ( x -- e )  RANGE-FIND ?DUP 0= IF -260 THROW THEN ;
: RANGE! ( e first n x -- e' )  3 PICK ! 2 PICK 12 + W! OVER 8 + W! 16 + ;
FORTH-WORDLIST CURRENT !
: RANGE ( "name" -- first n )  PARSE-NAME PACK8 (RANGE) DUP 8 + W@ SWAP 12 + W@ ;
: SET-RANGE ( first n "name" -- )   // a new one, or another place for it
  PARSE-NAME DUP 0= IF -16 THROW THEN PACK8 >R
  R@ RANGE-FIND ?DUP 0= IF VOL 64 + BEGIN DUP @ WHILE 16 + REPEAT  DUP 4095 AND 4080 = IF -271 THROW THEN THEN
  -ROT R> RANGE! DROP UPDATE SAVE-BUFFERS ;
: STARTUP ( u -- )  VOL 8 + W! UPDATE SAVE-BUFFERS ;   // COLD LOADs block u; 0: none
: NEW-VOLUME ( a n -- )   // a new block 0 for a card named a n
  BLOCKS >R  0 BUFFER DUP 4096 ERASE  VOL-MAGIC OVER W! 2 OVER 4 + W!
  DUP >R 16 + SWAP 32 MIN MOVE R> 64 +
  1 255 S" BOOT" PACK8 RANGE!  256 256 S" FONTS" PACK8 RANGE!  512 512 S" SYSTEM" PACK8 RANGE!
  R> SWAP OVER 2097152 U>= IF 1048576 ELSE 65536 THEN   ( blocks e dir )   // from 8 GB on SOURCE has 4 GB
  2 PICK MIN  >R 1024 R@ 1024 - 0 MAX S" SOURCE" PACK8 RANGE!
  SWAP R@ - 0 MAX   ( e rest )   // DIR has 1/16 of it, in whole 4 MB
  DUP 4 RSHIFT 1023 + -1024 AND OVER MIN   ( e rest d )
  ROT R@ 2 PICK S" DIR" PACK8 RANGE!   ( rest d e )
  R> 2 PICK + 3 PICK 3 PICK - S" DATA" PACK8 RANGE!  2DROP DROP  UPDATE SAVE-BUFFERS ;
: VOLUME ( -- )
  VOL ." volume " DUP 16 + 32 CLEAN ."  startup " DUP 8 + W@ U.0
  64 + BEGIN DUP @ WHILE CR 2 SPACES DUP 8 CLEAN DUP 8 + W@ 11 U.R DUP 12 + W@ 11 U.R 16 + REPEAT DROP CR ;

// ================================================================ images over the serial port
// ../computer/send.py waits for "send the image". The header is that of ../computer/boot.md; what is no program has load = 0.
SYSTEM-WORDLIST CURRENT !
VARIABLE RX-AT
: RX-DRAIN ( -- )  MILLIS @ BEGIN KEY? IF KEY DROP DROP MILLIS @ THEN DUP 100 LATE? 0= WHILE PAUSE REPEAT DROP ;   // the rest of a bad one
: RX-BAD ( -- )  RX-DRAIN -263 THROW ;
: RX ( n -- )   // n bytes to RX-AT; half a second without one is an error
  0 ?DO
    KEY? 0= IF MILLIS @ BEGIN KEY? 0= WHILE PAUSE DUP 500 LATE? IF RX-BAD THEN REPEAT DROP THEN
    KEY RX-AT @ C! 1 RX-AT +!
  LOOP ;
: IMG-SUM ( a n -- x )  0 -ROT OVER + SWAP ?DO I @ XOR $9E3779B97F4A7C15 * 8 +LOOP ;
: RX-IMAGE ( -- a n )   // at HERE, n bytes with the header of 64
  HERE 95 + -32 AND DUP RX-AT !  ." send the image" CR
  KEY RX-AT @ C! 1 RX-AT +!  DUP C@ 'f' <> IF RX-BAD THEN  63 RX
  DUP @ $676D6934366F6C66 <> IF RX-BAD THEN
  0 OVER 64 OVER + SWAP DO I @ + 8 +LOOP IF RX-BAD THEN
  DUP 16 + @ DUP 0= OVER 7 AND OR OVER UNUSED 1024 - U> OR IF RX-BAD THEN
  DUP RX  2DUP SWAP 64 + SWAP IMG-SUM 2 PICK 32 + @ <> IF RX-BAD THEN
  ." received " DUP U. ." bytes" CR  64 + ;
: BLOCKS-PUT ( a n u -- )   // n bytes into the blocks u, u + 1 ..; the last one filled up with 0
  BEGIN OVER 0> WHILE
    DUP BUFFER DUP 4096 ERASE  3 PICK SWAP 3 PICK 4096 MIN MOVE UPDATE
    1+ ROT 4096 + ROT 4096 - ROT
  REPEAT 2DROP DROP SAVE-BUFFERS ;
FORTH-WORDLIST CURRENT !
VARIABLE RECEIVED   // the length of the last RECEIVE
SYSTEM-WORDLIST CURRENT !
: (RECEIVE) ( u a n -- )  64 /STRING DUP RECEIVED ! ROT BLOCKS-PUT ;
: BOOT-ROOM ( -- first blocks )  S" BOOT" PACK8 (RANGE) DUP 8 + W@ SWAP 12 + W@ ;
: (INSTALL) ( first blocks a n -- )
  OVER 8 + @ $10000 U< IF -263 THROW THEN  ROT 12 LSHIFT OVER U< IF -271 THROW THEN
  2 PICK BLOCKS-PUT ." installed from block " U. ." on: a reset boots it" CR ;
FORTH-WORDLIST CURRENT !
: RECEIVE ( u -- )  RX-IMAGE (RECEIVE) ;   // what the PC sends, without the header, into the blocks u, u + 1 ..
: INSTALL ( -- )  BOOT-ROOM RX-IMAGE (INSTALL) ;   // a program for the boot loader, with its header, into the range BOOT

// ================================================================ fonts
COMPUTER-WORDLIST CURRENT !
: FONT ( n f -- )   // the card's font n (range FONTS, 2 KB each: 8 bytes a character) into font f; for f < 8 also into f + 8, for 160 columns
  SWAP S" FONTS" PACK8 (RANGE) 8 + W@ OVER 2/ + BLOCK SWAP 1 AND 11 LSHIFT +  SWAP FONT-ADDR  ( from to )
  256 0 DO
    OVER I 8 * +  OVER I 16 * +  ( from to char glyph )
    OVER W@ OVER W!  OVER 4 + W@ OVER 4 + W!  $8000 + DUP $70120000 U< IF
      8 0 DO OVER I + C@ $101 *  2 PICK I 1+ + C@ $1010000 * +  OVER I 2* + W! 2 +LOOP THEN
    2DROP
  LOOP 2DROP ;

// ================================================================ the start
SYSTEM-WORDLIST CURRENT !
: AUTO ( u -- )  DUP U.0 CR ['] LOAD CATCH ?DUP IF .ERROR DROP ONLY FORTH DEFINITIONS THEN ;   // an error is shown, and the start goes on
: AUTOLOAD ( -- )   // the first block of the range SYSTEM, if it is a source block; then the startup block
  $70000008 W@ 2 AND IF ." S2: no startup block" CR EXIT THEN
  SD-BLOCKS 0= IF EXIT THEN  0 BLOCK W@ VOL-MAGIC <> IF EXIT THEN
  S" SYSTEM" PACK8 RANGE-FIND ?DUP IF 8 + W@ DUP BLOCK W@ SRC-MAGIC = IF ." system block " AUTO ELSE DROP THEN THEN
  VOL 8 + W@ ?DUP IF ." startup block " AUTO THEN ;
EMPTY-BUFFERS
' AUTOLOAD 'AUTOLOAD !
FORTH-WORDLIST CURRENT !
