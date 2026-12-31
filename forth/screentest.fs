// screentest.fs: the tests of the screen and the keyboard (forth.s, screen.fs, keyboard.fs), an image of its own. Behind it the bench types
// screentyped.txt, some of it at a USB keyboard, and looks at a whole picture.

VARIABLE N1   VARIABLE N2   TASK ONE
: CELL ( col row -- w )  ROW-ADDR SWAP 4 * + W@ ;
: AT$ ( col row n -- a n )   // n characters of the screen
  >R ROW-ADDR SWAP 4 * + R@ 0 DO DUP I 4 * + C@ PAD I + C! LOOP DROP PAD R> ;
: SAYS ( a n col row -- f )   // is this text there?
  2 PICK AT$ DROP -1 2SWAP 0 DO COUNT 3 PICK I + C@ = ROT AND SWAP LOOP DROP NIP ;
: BLANK? ( row -- f )  -1 COLUMNS 0 DO OVER I SWAP CELL COLOURS @ BL OR = AND LOOP NIP ;
: WIN ( -- top rows off )  $5C VIDEO@ DUP 255 AND OVER 8 RSHIFT 255 AND ROT 16 RSHIFT ;
: LINES ( n -- )  0 DO CR LOOP ;

// ---------------------------------------------------------------- after COLD
T{ COLUMNS ROWS 4 VIDEO@ $40 VIDEO@ $44 VIDEO@ $48 VIDEO@ $4C VIDEO@ $50 VIDEO@ -> 160 45 $103 3 $3C000000 640 $2D00A0 0 }T
T{ $54 VIDEO@ $58 VIDEO@ $60 VIDEO@ 255 AND $24 VIDEO@ $80 VIDEO@ $C0 VIDEO@ $100 VIDEO@ -> 0 $2D00500 30 2 $FF0A 0 0 }T
T{ COLOURS @ FRAMES @ TEXT-WINDOW@ -> $A6000800 0 0 45 }T   T{ CLS WIN COL @ ROW @ -> 0 45 0 0 0 }T
: ALL-BLANK? ( -- f )  -1 45 0 DO I BLANK? AND LOOP ;   T{ ALL-BLANK? -> -1 }T
// ---------------------------------------------------------------- characters
T{ 3 2 AT-XY S" abc" TYPE COL @ ROW @ 3 2 CELL 5 2 CELL 6 2 CELL -> 6 2 $A6000861 $A6000863 $A6000820 }T
T{ 8 EMIT 7 EMIT 9 EMIT 'x' EMIT S" abx" 3 2 SAYS COL @ -> -1 6 }T   T{ 13 EMIT COL @ 8 EMIT COL @ 10 EMIT COL @ ROW @ -> 0 0 0 3 }T
T{ 158 5 AT-XY S" wxyz" TYPE COL @ ROW @ S" wx" 158 5 SAYS S" yz" 0 6 SAYS -> 2 6 -1 -1 }T   T{ $1E9 EMIT 2 6 CELL -> $A60008E9 }T
T{ 500 500 AT-XY COL @ ROW @ -1 -1 AT-XY COL @ ROW @ 7 9 AT-XY COL @ ROW @ -> 159 44 159 44 7 9 }T
T{ 240 INK 32 PAPER BLINK 'c' EMIT -BLINK 'd' EMIT 7 9 CELL 8 9 CELL COLOURS @ -> $F0208863 $F0200864 $F0200800 }T
T{ BLINK 'T' 11 12 $1A6 $103 T! 'U' 45 0 1 1 T! 'U' 0 160 1 1 T! 'U' -1 0 1 1 T! -BLINK 12 11 CELL 0 44 CELL -> $A6038854 $A6000820 }T
T{ PAGE 0 0 CELL $A6 INK 0 PAPER COLOURS @ 15 BLINK-RATE $60 VIDEO@ 255 AND 30 BLINK-RATE -> $F0200820 $A6000800 15 }T
// ---------------------------------------------------------------- scrolling: the whole screen
T{ PAGE 1 0 AT-XY S" second" TYPE 0 44 AT-XY S" last" TYPE CR COL @ ROW @ WIN S" last" 0 43 SAYS 44 BLANK? 0 BLANK? -> 0 44 0 45 1 -1 -1 -1 }T
T{ $3C000000 W@ 0 44 ROW-ADDR 2DROP 0 ROW-ADDR 44 ROW-ADDR -> $A6000820 $3C000280 $3C000000 }T
T{ 43 LINES S" last" 0 0 SAYS WIN CR 0 BLANK? WIN CR WIN -> -1 0 45 44 -1 0 45 0 0 45 1 }T
T{ PAGE WIN 0 ROW-ADDR -> 0 45 0 $3C000000 }T
// ---------------------------------------------------------------- the text window
: MARKS  45 0 DO 0 I AT-XY I 'A' + EMIT LOOP ;
T{ MARKS 10 5 TEXT-WINDOW TEXT-WINDOW@ WIN COL @ ROW @ -> 10 5 10 5 0 0 10 }T   T{ S" J" 0 9 SAYS S" P" 0 15 SAYS 10 BLANK? 14 BLANK? -> -1 -1 -1 -1 }T
T{ S" one" TYPE CR S" two" TYPE CR S" three" TYPE CR S" four" TYPE CR S" five" TYPE CR S" six" TYPE WIN ROW @ -> 10 5 1 14 }T
T{ S" two" 0 10 SAYS S" six" 0 14 SAYS S" J" 0 9 SAYS S" P" 0 15 SAYS -> -1 -1 -1 -1 }T
T{ 0 44 AT-XY S" end" TYPE CR CR COL @ ROW @ S" end" 0 44 SAYS WIN -> 0 44 -1 10 5 1 }T   T{ 0 9 AT-XY CR ROW @ -> 10 }T
T{ CLS WIN COL @ ROW @ 9 BLANK? 44 BLANK? -> 10 5 0 0 10 -1 -1 }T
T{ 40 99 TEXT-WINDOW TEXT-WINDOW@ 99 0 TEXT-WINDOW TEXT-WINDOW@ 7 -1 TEXT-WINDOW TEXT-WINDOW@ -> 40 5 44 1 7 38 }T
T{ 44 1 TEXT-WINDOW S" a" TYPE CR S" b" TYPE WIN S" b" 0 44 SAYS -> 44 1 0 -1 }T
// ---------------------------------------------------------------- 80 columns
T{ BLINK 80-COLUMNS COLUMNS 4 VIDEO@ $40 VIDEO@ $48 VIDEO@ $4C VIDEO@ $58 VIDEO@ WIN COLOURS @ -> 80 $113 1 320 $2D0050 $1680280 0 45 0 $A6008000 }T
T{ -BLINK 79 1 AT-XY S" ab" TYPE COL @ ROW @ $3C00027C W@ $3C000280 W@ -> 1 2 $A6000061 $A6000062 }T
T{ 99 99 AT-XY COL @ ROW @ CR 43 ROW-ADDR 44 BLANK? 44 ROW-ADDR -> 79 44 $3C003700 -1 $3C000000 }T
T{ 60-ROWS COLUMNS ROWS 4 VIDEO@ $40 VIDEO@ $48 VIDEO@ $4C VIDEO@ $58 VIDEO@ WIN -> 80 60 $100 1 320 $3C0050 $1E00280 0 60 0 }T
T{ 99 99 AT-XY COL @ ROW @ CR 58 ROW-ADDR 59 BLANK? 59 ROW-ADDR -> 79 59 $3C0049C0 -1 $3C000000 }T
T{ 50 99 TEXT-WINDOW WIN 0 60 TEXT-WINDOW WIN 70 59 AT-XY S" 60 rows and more" TYPE COL @ ROW @ 79 58 CELL $FF AND 0 59 CELL $FF AND PAGE -> 50 10 0 0 60 0 6 59 'n' 'd' }T
T{ 160-COLUMNS COLUMNS ROWS 4 VIDEO@ $40 VIDEO@ COLOURS @ ROW @ 44 BLANK? -> 160 45 $103 3 $A6000800 0 -1 }T
// ---------------------------------------------------------------- the cursor, while KEY waits; another task prints meanwhile
: LOOKS  ONE ACTIVATE COL @ ROW @ CELL N1 ! 'x' EMIT COL @ ROW @ CELL N2 ! 'q' KEY-IN ;
T{ 4 4 AT-XY LOOKS KEY N1 @ N2 @ 4 4 CELL 5 4 CELL -> 'q' $A6004820 $A6004820 $A6000878 $A6000820 }T
: LOOKS2  ONE ACTIVATE PAGE 0 0 CELL N1 ! 9 9 AT-XY 0 0 CELL 9 9 CELL N2 ! 'r' KEY-IN N1 +! ;
T{ LOOKS2 KEY PAUSE N1 @ N2 @ 9 9 CELL -> 'r' $14C005040 $A6004820 $A6000820 }T
// (CR writes over nothing: the cell must stop flashing)
: LOOKS3  ONE ACTIVATE CR 's' KEY-IN ;   T{ 4 7 AT-XY LOOKS3 KEY 4 7 CELL 0 8 CELL ROW @ -> 's' $A6000820 $A6000820 8 }T
// the input queue: KEY-IN, KEY?, full
T{ KEY? 'a' KEY-IN 'b' KEY-IN KEY? KEY KEY KEY? -> 0 -1 'a' 'b' 0 }T
: FULL  4096 0 DO I KEY-IN LOOP IN-HEAD @ IN-TAIL @ - 4095 AND 0 4095 0 DO KEY I 255 AND = + LOOP ;   T{ FULL KEY? -> 4095 -4095 0 }T
// ---------------------------------------------------------------- fonts
T{ 0 FONT-ADDR 13 FONT-ADDR 17 FONT-ADDR -> $70110000 $70115000 $70111000 }T
: 14DROP 14 0 DO DROP LOOP ;   : BYTE ( a -- c )  DUP -4 AND W@ SWAP 3 AND 8 * RSHIFT 255 AND ;   : GLYPH ( c f n -- .. )  >R FONT-ADDR SWAP 16 * + R> 0 DO DUP I + BYTE SWAP LOOP DROP ;
T{ 'A' 0 8 GLYPH -> $30 $78 $CC $CC $FC $CC $CC 0 }T   T{ 'A' 8 6 GLYPH -> $30 $78 $CC $CC $FC $CC }T
: FILL-FONTS  256 BUFFER 4096 0 DO I DUP 8 RSHIFT XOR 255 AND OVER I + C! LOOP DROP UPDATE ;
S" FONTY" NEW-VOLUME   FILL-FONTS
T{ 1 5 FONT 2 5 8 GLYPH 2 13 6 GLYPH -> $18 $19 $1A $1B $1C $1D $1E $1F $18 $19 $1A $1B $1C $1D }T   T{ 255 13 16 GLYPH 14DROP -> $F7 $F6 }T
T{ 0 14 FONT 1 14 8 GLYPH 0 15 1 GLYPH -> 8 9 10 11 12 13 14 15 0 }T   T{ $01020304 7 FONT-ADDR W! 0 7 4 GLYPH -> 4 3 2 1 }T
// ---------------------------------------------------------------- the keyboard's task
T{ KB-HEAD @ KB-TAIL @ W-TOP @ W-ROWS @ -> 0 0 0 45 }T   T{ KEYBOARD 'KEYBOARD @ = KEYBOARD STATUS HIS @ KBD $14 + W@ KEY-DELAY @ KEY-RATE @ -> -1 0 5 500 33 }T
T{ 4 $0000070605000200 PRESSED? 5 $0000070605000200 PRESSED? 7 $0000070605000200 PRESSED? 2 $0000070605000200 PRESSED? -> 0 -1 -1 0 }T
T{ KEYBOARD HALT 'KEYBOARD @ KEYBOARD-ON PAUSE 'KEYBOARD @ KEYBOARD = -> 0 -1 }T
T{ ONE HALT PAUSE -> }T

: SYS SYSTEM-WORDLIST CONTEXT 16 + ! 3 #ORDER ! ;   // finds the words of SYSTEM too
CLS CR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR
