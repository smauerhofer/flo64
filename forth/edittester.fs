// edittester.fs: what the tests of the editor share (edittest.fs, pairtest.fs): words that press keys and look at the screen, a card with some blocks

: TRY ( a n -- ior )  ['] EVALUATE CATCH DUP IF NIP NIP THEN ;
: AT$ ( col row n -- a n )  >R ROW-ADDR SWAP 4 * + R@ 0 DO DUP I 4 * + C@ PAD I + C! LOOP DROP PAD R> ;   // n characters of the screen
: SAYS ( a n col row -- f )  2 PICK AT$ DROP -1 2SWAP 0 DO COUNT 3 PICK I + C@ = ROT AND SWAP LOOP DROP NIP ;   // is this text there?
: PAPER@ ( col row -- n )  ROW-ADDR SWAP 4 * + W@ 16 RSHIFT 255 AND ;
: KEYS-IN ( a n -- )  0 ?DO COUNT DUP '^' = IF DROP 27 THEN KEY-IN LOOP DROP ;   // ^: ESC

S" EDIT" NEW-VOLUME
: PUT ( a n l -- )  LINE SWAP MOVE UPDATE ;
1100 NEW-SOURCE S" the source" TITLE S" : TWO 2 ;" 0 PUT S" last line" 55 PUT 1102 CHAIN 1101 SHADOW
1101 NEW-SOURCE S" its shadow" TITLE S" gives 2" 0 PUT S" line one" 1 PUT   1102 NEW-SOURCE S" lonely" TITLE 1200 SHADOW   1200 NEW-SOURCE S" far doc" TITLE
1103 NEW-SOURCE   1104 NEW-SOURCE   1106 NEW-SOURCE 1106 SHADOW   1109 NEW-SOURCE FLUSH

ALSO SYSTEM ALSO EDITOR
: DRAWN ( -- )  ED-DRAW ED-CURSOR-XY AT-XY ;
: HIT ( x -- )  ED-KEY DRAWN ;   : F ( n -- )  $110 + HIT ;   : TYPED ( a n -- )  0 ?DO COUNT HIT LOOP DROP ;
: HITS ( x n -- )  0 ?DO DUP ED-KEY LOOP DROP -1 ED-ALL? ! DRAWN ;
: MSG? ( a n -- f )  80 43 SAYS ;   : NO-MSG? ( -- f )  43 ROW-ADDR 320 + W@ 255 AND BL = ;
: AT? ( -- row col )  ED-ROW @ ED-COL @ ;
: CARD-SAYS ( a n u l -- f )  SRC-LINE SWAP >R -1 R> 0 ?DO ( a1 a2 f ) 2 PICK I + C@ 2 PICK I + C@ = AND LOOP NIP NIP ;
: START ( view -- )  0 0 ED-SAY -1 ED-INSERT? !  0 ED-DONE? !  0 ED-ARMED? !  ED-VIEW !  1100 ED-OPEN ED-KEEP DRAWN ;
