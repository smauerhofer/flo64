// edittest.fs: the tests of EKEY, LIST+ and the block editor (editor.fs), an image of its own; the editor goes on in pairtest.fs

// ---------------------------------------------------------------- EKEY
: EKEYS ( a n -- .. )  KEYS-IN BEGIN KEY? WHILE EKEY REPEAT ;
T{ S" a^[A^[B^[C^[D^[H^[F" EKEYS -> 'a' K-UP K-DOWN K-RIGHT K-LEFT K-HOME K-END }T
T{ S" ^[2~^[3~^[5~^[6~^OP^OS^[11~^[15~^[17~^[21~^[24~" EKEYS -> K-INSERT K-DELETE K-PRIOR K-NEXT K-F1 $114 K-F1 $115 $116 $11A $11C }T
T{ S" ^[1;5A^[3;2~^[99~^[Z^[E^xyz" EKEYS -> K-UP K-DELETE 0 0 0 'x' 'y' 'z' }T   T{ S" ^" EKEYS -> 27 }T

// ---------------------------------------------------------------- LIST+
PAGE 1100 LIST+
T{ S" 55 last line" 0 43 SAYS S"  | " 75 43 SAYS SCR @ COL @ ROW @ -> -1 -1 1100 0 44 }T
T{ S" 1106 LIST+" TRY S" 1109 LIST+" TRY S" 1107 LIST+" TRY S" 1110 LIST+" TRY S" 0 LIST+" TRY -> -264 -264 -259 -259 -259 }T

// ---------------------------------------------------------------- the editor, key by key
0 START
: }T ( .. -- )  WRONG @ >R }T WRONG @ R> <> IF -1 ED-ALL? ! DRAWN THEN ;   // the message moved the screen
// one block in two halves
T{ S"  BLOCK     1100  TITLE the source " 0 0 SAYS S"   NEXT    1102" 55 0 SAYS S"  0 |: TWO 2 ;" 0 2 SAYS S" 28 |" 80 2 SAYS S" 55 |last line" 80 29 SAYS -> -1 -1 -1 -1 -1 }T
T{ S" ....+....1" 4 1 SAYS S" 7..  " 73 1 SAYS S" ....+....1" 84 1 SAYS S"  INS    0:00  v   1  block forth   shadow    1101  2020-01-01 " 0 43 SAYS -> -1 -1 -1 -1 }T
T{ S" F1 Title  F2 Save " 0 44 SAYS NO-MSG? COL @ ROW @ 0 2 PAPER@ 4 1 PAPER@ 84 1 PAPER@ SCR @ -> -1 -1 4 2 $F4 $F4 0 1100 }T
T{ K-DOWN 28 HITS AT? COL @ ROW @ 0 2 PAPER@ 80 2 PAPER@ 4 1 PAPER@ 84 1 PAPER@ -> 28 0 84 2 0 $F4 0 $F4 }T
T{ K-DOWN 40 HITS K-END HIT AT? K-LEFT HIT AT? K-HOME HIT K-LEFT HIT AT? 9 HIT AT? K-RIGHT 70 HITS AT? 13 HIT AT? -> 55 9 55 8 55 0 55 8 55 71 55 0 }T
T{ K-UP 55 HITS ED-TITLE? @ K-UP HIT ED-TITLE? @ COL @ ROW @ K-END HIT COL @ K-DOWN HIT ED-TITLE? @ AT? -> 0 -1 23 0 33 0 0 0 }T
// characters
T{ S" ab" TYPED S"  0 |ab: TWO 2 ;" 0 2 SAYS S"  CHANGED " 70 0 SAYS AT? 8 HIT K-LEFT HIT K-DELETE HIT S" : TWO 2 ; " 4 2 SAYS -> -1 -1 0 2 -1 }T
T{ K-INSERT HIT S"  OVR" 0 43 SAYS S" X" TYPED S" X TWO 2 ;" 4 2 SAYS 127 HIT S"   TWO 2 ;" 4 2 SAYS S" :" TYPED K-INSERT HIT -> -1 -1 -1 }T
T{ K-DOWN HIT K-RIGHT 71 HITS S" pq" TYPED S" q" 75 3 SAYS ED-ROW @ ED-LINE 71 + C@ K-HOME HIT S" r" TYPED S" the line is full" MSG? K-LEFT HIT NO-MSG? -> 0 'p' -1 -1 }T
T{ 5 F S" the last line is not blank" MSG? 6 F S" last line" 84 28 SAYS 55 ED-LINE 72 ED-LAST 5 F S" last line" 84 29 SAYS 1 ED-LINE 72 ED-LAST -> -1 -1 0 -1 0 }T
T{ 7 HIT 200 HIT 3 HIT $1FF HIT 0 HIT S" ab" 4 3 SAYS AT? K-DELETE HIT -> 0 1 1 }T
// the title, type, language, the next block
T{ 1 F K-END HIT S" s!" TYPED 8 HIT S" the sources  " 23 0 SAYS K-HOME HIT K-DELETE HIT S" he sources " 23 0 SAYS S" t" TYPED 1 F ED-TITLE? @ -> -1 -1 0 }T
T{ 7 F S" part " 21 43 SAYS 7 F S" app   forth" 21 43 SAYS 7 F S" doc " 21 43 SAYS 7 F S" block" 21 43 SAYS 9 F S" scheme" 27 43 SAYS 9 F S" forth" 27 43 SAYS -> -1 -1 -1 -1 -1 -1 }T
T{ S" 77x" KEYS-IN 127 KEY-IN S" 6" KEYS-IN 13 KEY-IN 4 F ED-BUF 36 + W@ S"     76 " 63 0 SAYS 8 KEY-IN 27 KEY-IN 60 MS 4 F ED-BUF 36 + W@ 13 KEY-IN 4 F ED-BUF 36 + W@ -> 76 -1 76 76 }T
// restore, write, exit
T{ 12 F S" not written: F12 again to exit" MSG? ED-DONE? @ 3 F S" restored" MSG? ED-ANY? S" the source " 23 0 SAYS S"          " 70 0 SAYS -> -1 0 -1 0 -1 -1 }T
T{ K-HOME HIT S" 1" TYPED K-NEXT HIT S" changed: F2 writes, F3 restores" MSG? 2 F S" written" MSG? ED-ANY? S" v   2" 14 43 SAYS EMPTY-BUFFERS S" 1" 1100 1 CARD-SAYS -> -1 -1 0 -1 -1 }T
T{ 12 F ED-DONE? @ 0 ED-DONE? ! S" 2" TYPED 12 F K-LEFT HIT 12 F ED-DONE? @ 12 F ED-DONE? @ 0 ED-DONE? ! 3 F -> -1 0 -1 }T
// the shadow block: F10, alone
T{ 10 F S"  SHADOW    1101  TITLE its shadow" 0 0 SAYS S" gives 2" 4 2 SAYS S" source    1100" 35 43 SAYS SCR @ AT? 10 F S"  BLOCK" 0 0 SAYS SCR @ -> -1 -1 -1 1101 1 1 -1 1100 }T
ED-GIVE-BACK
// ---------------------------------------------------------------- EDIT: the screen comes back, BASE, too
T{ PAGE 80-COLUMNS 3 20 TEXT-WINDOW S" some text" TYPE 7 INK S" ^OP^[24~" KEYS-IN 1100 HEX EDIT BASE @ DECIMAL S" some text" 0 3 SAYS COL @ ROW @ TEXT-WINDOW@ COLUMNS COLOURS @
  -> 16 -1 9 3 3 20 80 $07000000 }T
160-COLUMNS $A6000800 COLOURS ! 0 45 TEXT-WINDOW
ONLY FORTH DEFINITIONS
CR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR
