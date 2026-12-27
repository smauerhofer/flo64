// cardtest.fs: the tests of the card and the buffers (blocks.fs), an image of its own. The card's block 7000 fails four times;
// loaddemo.fb is at FORTH's block 1024. Behind the tests the bench types cardtyped.txt.

CREATE BUF1 512 ALLOT ALIGN   CREATE BUF2 512 ALLOT   VARIABLE N1   VARIABLE N2   CREATE NOTE 64 ALLOT
: FILLED ( a x -- )  64 0 DO 2DUP I + SWAP I CELLS + ! LOOP 2DROP ;
: SAME ( a1 a2 -- f )  64 0 DO OVER I CELLS + @ OVER I CELLS + @ <> IF 2DROP 0 UNLOOP EXIT THEN LOOP 2DROP -1 ;

// ---------------------------------------------------------------- the card
T{ SD-BLOCKS BLOCKS CARD @ -> 16384 2048 0 }T   T{ SD-CID 3 + C@ SD-CID 7 + C@ SD-CSD C@ -> 'F' '4' $40 }T
T{ BUF1 8 SD-READ BUF1 @ BUF1 8 + @ -> 0 $676D6934366F6C66 $10000 }T
T{ BUF1 $1122334455667788 FILLED BUF1 6000 SD-WRITE BUF2 6000 SD-READ BUF1 BUF2 SAME BUF1 @ -> 0 0 -1 $1122334455667788 }T
T{ BUF2 5999 SD-READ BUF2 @ BUF2 6001 SD-READ BUF2 504 + @ -> 0 0 0 0 }T
T{ BUF1 16384 SD-READ BUF1 16384 SD-WRITE BUF1 -1 SD-READ BUF1 16383 SD-READ -> -33 -34 -33 0 }T
T{ BUF1 7000 SD-READ BUF1 7000 SD-READ BUF1 7000 SD-READ -> -33 0 0 }T   // three tries, then one more bad one
: ODD BUF1 1+ 8 SD-READ ;   T{ ' ODD CATCH CARD @ BUF1 8 SD-READ -> -23 0 0 }T
T{ SD-INIT SD-SIZE @ SD-SHIFT @ -> 0 16384 0 }T   T{ 1000 NOW! NOW 2 MS NOW -> 1000 1000 }T   T{ MILLIS @ 5 LATE? MILLIS @ 6 - 5 LATE? -> 0 -1 }T
T{ 'x' 1 $FF SD-WAIT 1 0 SD-WAIT -> 'x' $FF $FF }T   T{ SD-UP? SD-UP -> -1 -1 }T
T{ CARD TAKE CARD TAKE CARD LET CARD @ UP@ = SWAP CARD LET CARD @ -> -1 0 }T
: NOTHING ;   T{ 5 ' NOTHING WITH-CARD CARD @ -> 5 0 }T

// ---------------------------------------------------------------- CRC, buffers
T{ S" 123456789" CRC32 0 0 CRC32 -> $CBF43926 0 }T   T{ CRC-TAB 4 + W@ -> $77073096 }T
T{ EMPTY-BUFFERS ' UPDATE CATCH DAMAGED? -> -35 0 }T   T{ 0 B-NEXT ! 100 BUFFER BUFS = 100 B-FIND 101 B-FIND BTAB @ -> -1 0 -1 100 }T
T{ BUF1 5 FILLED BUF1 100 BUFFER 512 7 * + 512 MOVE UPDATE FLUSH 100 B-FIND -> -1 }T
T{ BUF2 807 SD-READ BUF1 BUF2 SAME 100 BLOCK 3584 + BUF1 SAME -> 0 -1 -1 }T   T{ 100 BLOCK 100 BLOCK = 100 BLOCK 100 BUFFER = -> -1 -1 }T
T{ 2048 ' BLOCK CATCH NIP -1 ' BLOCK CATCH NIP CARD @ 2047 BLOCK @ -> -35 -35 0 0 }T
: MANY ( u n -- )  0 DO DUP I + BUFFER DROP LOOP DROP ;   // pushes the others out of their buffers
T{ 100 BLOCK 123 SWAP ! UPDATE 300 16 MANY 100 B-FIND 100 BLOCK @ -> -1 123 }T
T{ 7 100 BLOCK ! 300 16 MANY 100 BLOCK @ -> 123 }T   T{ 7 100 BLOCK ! UPDATE EMPTY-BUFFERS 100 BLOCK @ -> 123 }T
T{ 100 BLOCK 8 ERASE UPDATE SAVE-BUFFERS 100 B-FIND 0< BUF1 800 SD-READ BUF1 @ -> 0 0 0 }T   T{ 2 B-TAB BTAB - 2 B-DATA BUFS - -> 32 8192 }T
T{ BUFS 100 ' SD-READ B-MOVE BUFS 5000 ' SD-READ B-MOVE EMPTY-BUFFERS -> 0 -33 }T

// ---------------------------------------------------------------- other tasks run, and use the blocks too
TASK ONE   : COUNTS ONE ACTIVATE 0 N1 ! BEGIN 1 N1 +! PAUSE AGAIN ;
T{ COUNTS PAUSE 0 N1 ! BUF1 6000 SD-WRITE N1 @ 0> 0 N1 ! BUF1 6000 SD-READ N1 @ 0> -> 0 -1 0 -1 }T
: MARK ( x u n -- )  0 DO 2DUP I + BUFFER 4096 2 PICK FILL UPDATE DROP PAUSE LOOP 2DROP ;
: MARKED ( x u n -- f )  -1 SWAP 0 DO  OVER I + BLOCK DUP C@ 4 PICK = SWAP 4095 + C@ 4 PICK = AND AND PAUSE LOOP NIP NIP ;
: OTHER ONE ACTIVATE 0 N1 ! 'a' 200 9 MARK 'a' 200 9 MARKED N2 ! 1 N1 ! ;
: WAITS BEGIN PAUSE N1 @ UNTIL ;
T{ OTHER 'b' 220 9 MARK 'b' 220 9 MARKED WAITS N1 @ N2 @ CARD @ 'a' 200 9 MARKED -> -1 1 -1 0 -1 }T
: HOLDS ONE ACTIVATE CARD GET STOP ;   T{ HOLDS PAUSE CARD @ ONE = ONE HALT CARD @ -> -1 0 }T

// ---------------------------------------------------------------- for the start and the prompt (cardtyped.txt)
S" TESTCARD" NEW-VOLUME
: SYS SYSTEM-WORDLIST CONTEXT 16 + ! 3 #ORDER ! ;   // finds the words of SYSTEM too
: PUT ( a n line -- )  LINE SWAP MOVE UPDATE ;
512 NEW-SOURCE S" the system" TITLE   S" : SYSWORD .( sys ) ; SYSWORD" 0 PUT
600 NEW-SOURCE S" the start" TITLE   S" .( started ) FORTH-WORDLIST DROP" 0 PUT   S" 1 2 nosuch" 5 PUT   601 SHADOW
601 NEW-SOURCE S" about the start" TITLE   S" what it does" 2 PUT
717 NEW-SOURCE S" 1 0 /" 7 PUT   718 NEW-SOURCE S" 717 LOAD" 0 PUT
600 STARTUP

CR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR
