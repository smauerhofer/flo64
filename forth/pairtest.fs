// pairtest.fs: more tests of the block editor (edittest.fs), an image of its own: two blocks side by side, other blocks, damaged ones. Behind them
// the bench types edittyped.txt.

1100 SCR ! S"  1" 1 PUT FLUSH
0 START  K-DOWN HIT K-RIGHT HIT
: }T ( .. -- )  WRONG @ >R }T WRONG @ R> <> IF -1 ED-ALL? ! DRAWN THEN ;   // the message moved the screen
// both blocks
T{ 8 F S"  BLOCK     1100" 0 0 SAYS S"  SHADOW    1101  TITLE its shadow" 80 0 SAYS S" gives 2" 84 2 SAYS S" 40 |" 0 42 SAYS S" F8 Alone" 69 44 SAYS COL @ ROW @ -> -1 -1 -1 -1 -1 5 3 }T
T{ 0 3 PAPER@ 80 3 PAPER@ 5 1 PAPER@ 85 1 PAPER@ 10 F COL @ ROW @ 5 1 PAPER@ 85 1 PAPER@ S" F10 Source" 88 44 SAYS -> $F4 $F4 $F4 0 85 3 0 $F4 -1 }T
T{ K-DOWN 39 HITS S"  0 |" 0 2 SAYS K-DOWN HIT S"  1 |" 0 2 SAYS S" 41 |" 80 42 SAYS ROW @ K-DOWN 14 HITS S" 55 |last line" 0 42 SAYS -> -1 -1 -1 42 -1 }T
T{ K-UP 40 HITS S" 15 |" 80 2 SAYS ROW @ K-UP 14 HITS S"  1 |" 80 2 SAYS -> -1 2 -1 }T
T{ S" Z" TYPED S" lZine one" 84 2 SAYS S"  CHANGED " 150 0 SAYS S"          " 70 0 SAYS 10 F S" Y" TYPED 2 F ED-ANY? EMPTY-BUFFERS S" lZine one" 1101 1 CARD-SAYS S"  1Y" 1100 1 CARD-SAYS -> -1 -1 -1 0 -1 -1 }T
T{ 10 F 1 F K-HOME HIT S" I" TYPED S" Its" 103 0 SAYS COL @ ROW @ 12 F S" not written" MSG? 3 F 1 F -> -1 104 0 -1 }T
// other blocks
T{ K-NEXT HIT ED-BLKS 2@ ED-SIDE @ S" far doc" 103 0 SAYS AT? K-PRIOR HIT ED-BLKS 2@ -> 1200 1102 1 -1 0 0 1101 1100 }T
T{ 1104 ED-GO DRAWN ED-BLKS 2@ S"  SHADOW    1105" 80 0 SAYS S"    NEW    " 149 0 SAYS 0 ED-GO-SIDE 10 F S" not a source block: F2 makes it one" MSG? 2 F S" written" MSG? 1105 SRC? 0<> 1105 DOC? -> 1105 1104 -1 -1 -1 -1 -1 -1 }T
T{ 1109 ED-GO DRAWN ED-BLKS 2@ S"  no shadow block" 80 0 SAYS 10 F S" no shadow block: F11 sets one" MSG? ED-SIDE @ -> 0 1109 -1 -1 0 }T
T{ 1200 ED-GO 1200 ED-GO 1110 ED-GO ED-BUF 40 + W@ 10 F ED-BUF 40 + W@ ED-BLK @ 1103 ED-GO ED-BLKS 2@ ED-SIDE @ -> 1111 0 1111 1103 1102 1 }T
T{ 1103 BLOCK DROP 0 ED-GO DRAWN S" no block before" MSG? 999999 ED-GO DRAWN S" this block cannot be edited" MSG? ED-BLKS 2@ ED-SIDE @ ED-S @ -> -1 -1 1103 1102 1 1 }T
T{ 1120 BUFFER DUP 4096 ERASE DIR-MAGIC SWAP W! UPDATE FLUSH 1120 ' ED-READ CATCH NIP 0 ' ED-READ CATCH NIP ED-BLK @ -> -265 -259 1103 }T
// another shadow block: F11
: ASKED ( a n -- )  KEYS-IN 13 KEY-IN 11 F ;
T{ 1100 ED-GO 0 ED-GO-SIDE S" 1200" ASKED ED-BLKS 2@ S" far doc" 103 0 SAYS S"  CHANGED " 70 0 SAYS S" 1100" ASKED S" this is the block itself" MSG? ED-BLKS CELL+ @ -> 1200 1100 -1 -1 -1 1200 }T
T{ 10 F S" q" TYPED 11 F S" the shadow block is changed" MSG? 3 F S" 0" ASKED ED-BLKS CELL+ @ ED-BUFS 40 + W@ 10 F 3 F ED-BLKS CELL+ @ ED-ANY? -> -1 1101 0 1101 0 }T
T{ S" 999999" ASKED S" the shadow block cannot be read" MSG? ED-BLKS CELL+ @ 3 F ED-BLKS CELL+ @ -> -1 0 1101 }T
// F3 on the source side never throws away what was typed on the other one
T{ S" 1200" ASKED 1 ED-GO-SIDE S" q" TYPED 0 ED-GO-SIDE 3 F ED-BLKS CELL+ @ ED-CHGS 2@ ED-BUFS 40 + W@ 1 ED-GO-SIDE 3 F 0 ED-GO-SIDE 3 F ED-BLKS CELL+ @ -> 1200 -1 0 1101 1101 }T
// a damaged block
CREATE SECT 512 ALLOT ALIGN
T{ SECT 1100 8 * SD-READ 1 SECT 96 + +! SECT 1100 8 * SD-WRITE EMPTY-BUFFERS 1100 ED-GO DRAWN S"  DAMAGED " 70 0 SAYS S" 1100 BLOCK SRC-CHECK DROP" TRY 2 F S"          " 70 0 SAYS S" 1100 BLOCK SRC-CHECK DROP" TRY -> 0 0 -1 -261 -1 0 }T
ED-GIVE-BACK
T{ S" 1120 EDIT" TRY S" 0 EDIT" TRY -> -265 -259 }T
ONLY FORTH DEFINITIONS
CR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR
