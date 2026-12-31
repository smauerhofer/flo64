// pictest.fs: the tests of JPEG pictures (picture.fs, SHOW in source/file.fb), an image of its own. test.py makes the files on the card and
// build/picsums.fs: where they are, and the sums of the pixels that the decoder's model gives. Behind them the bench types pictyped.txt and keeps a picture.

: TRY ( a n -- ior )  ['] EVALUATE CATCH DUP IF NIP NIP THEN ;
ALSO SYSTEM
S" FILES" NEW-VOLUME  1024 60 SET-RANGE SYSTEM  1100 200 SET-RANGE SOURCE  1400 6 SET-RANGE DIR  1500 100 SET-RANGE DATA
1024 LOAD
ONLY ALSO SYSTEM ALSO FILE
: ADDED ( u n -- )  DUP 4095 + 12 RSHIFT SWAP -1 0 ADD-FILE ;   // "name"
A-AT A-LEN ADDED a.jpg   B-AT B-LEN ADDED b.JPEG   HURT-AT HURT-LEN ADDED hurt.jpg   CUT-AT CUT-LEN ADDED cut.jpg   LARGE-AT LARGE-LEN ADDED large.jpg
LAST-AT LAST-LEN ADDED last.jpg   PROG-AT PROG-LEN ADDED prog.jpg   NONE-AT NONE-LEN ADDED none.jpg   HEAD-AT HEAD-LEN ADDED head.jpg
A-AT 0 ADDED empty.jpg   A-AT A-LEN ADDED a.png
: SUMMED ( s -- x )   // all its pixels, line by line
  BLIT-WAIT 0  OVER S-H @ 0 ?DO
    0 I 3 PICK P-ADDR  2 PICK S-W @ 3 PICK S-FMT @ LSHIFT OVER + SWAP
    3 PICK S-FMT @ 1 = IF ?DO I H@ XOR $9E3779B97F4A7C15 * 2 +LOOP ELSE ?DO I W@ XOR $9E3779B97F4A7C15 * 4 +LOOP THEN
  LOOP NIP ;
: EMPTY ( w h bits -- s )  SURFACE CANVAS @ OVER CANVAS ! CLG CANVAS ! ;
: IN-MEMORY ( u n -- a n )  SWAP F-BLK ! DUP 8 + ALLOCATE THROW SWAP 2DUP 0 SWAP (READ) ;
VARIABLE A   VARIABLE B   VARIABLE C   VARIABLE N1   VARIABLE N2
// ---------------------------------------------------------------- a file in the memory
A-AT A-LEN IN-MEMORY DROP CONSTANT A-MEM
61 43 32 EMPTY A !   31 22 16 EMPTY B !
T{ S" JPEG-NEXT" TRY S" A @ 0 JPEG-DRAW" TRY S" JPEG-SKIP" TRY S" JPEG-SHOW" TRY J-OWNER @ JPEG-CLOSE -> -2 -2 -2 -2 0 }T
T{ A-MEM A-LEN JPEG-FROM J-OWNER @ UP@ = S" A @ 0 JPEG-DRAW" TRY JPEG-NEXT 0 JPEG-SIZE 1 JPEG-SIZE 3 JPEG-SIZE S" 4 JPEG-SIZE" TRY -> -1 -2 -1 61 43 31 22 8 6 -24 }T
T{ S" B @ 0 JPEG-DRAW" TRY S" 61 42 32 SURFACE 0 JPEG-DRAW" TRY S" 60 43 32 SURFACE 0 JPEG-DRAW" TRY S" 61 43 8 SURFACE 0 JPEG-DRAW" TRY -> -2 -2 -2 -2 }T
T{ A @ 0 JPEG-DRAW A @ SUMMED A0-SUM = JPEG-NEXT JPEG-NEXT JPEG-CLOSE J-OWNER @ JPEG-IO 4 + W@ -> 0 -1 0 0 0 0 }T
T{ A-MEM DUP 3 + A-LEN MOVE A-MEM 3 + A-LEN JPEG-FROM JPEG-NEXT B @ 1 JPEG-DRAW JPEG-CLOSE B @ SUMMED A1-SUM = -> -1 0 -1 }T   // at an odd address
// ---------------------------------------------------------------- from the card
: FILE-DRAW ( s shrink "name" -- n x )  2>R PARSE-NAME (OPEN) OPEN-JPEG JPEG-NEXT 0= ABORT" no picture" 2R@ JPEG-DRAW JPEG-CLOSE 2R> DROP SUMMED ;
T{ 150 101 32 EMPTY 0 FILE-DRAW b.jpeg -> 0 B0-SUM }T   T{ 38 26 32 EMPTY 2 FILE-DRAW b.jpeg -> 0 B2-SUM }T   T{ 19 13 16 EMPTY 3 FILE-DRAW b.jpeg -> 0 B3-SUM }T
T{ HURT0-BAD 1 > 120 80 32 EMPTY 0 FILE-DRAW hurt.jpg -> -1 HURT0-BAD HURT0-SUM }T   T{ 150 101 32 EMPTY 0 FILE-DRAW cut.jpg -> CUT0-BAD CUT0-SUM }T
T{ 27 EVENT @ 0> -> -1 }T   // the interrupt has come
// ---------------------------------------------------------------- several pictures in a file
97 33 32 EMPTY C !
: NEXT-IN ( s -- f )  JPEG-NEXT IF 0 JPEG-DRAW 0= ELSE DROP 0 THEN ;
T{ FILM-AT FILM-LEN IN-MEMORY JPEG-FROM A @ NEXT-IN JPEG-NEXT JPEG-SKIP C @ NEXT-IN C @ SUMMED GREY0-SUM = A @ CANVAS ! CLG A @ NEXT-IN A @ SUMMED A0-SUM = JPEG-NEXT JPEG-CLOSE -> -1 -1 -1 -1 -1 -1 0 }T
: MIX-BYTES ( off -- a )  4096 /MOD MIX-AT + BLOCK + ;
T{ ' MIX-BYTES MIX-LEN JPEG-OPEN S" JPEG-NEXT" TRY JPEG-NEXT 0 JPEG-SIZE JPEG-CLOSE -> -281 -1 61 43 }T
// ---------------------------------------------------------------- as large as it can be
T{ 19 13 10 30 J-FITTED 19 13 30 10 J-FITTED 500 375 640 360 J-FITTED 4000 1 10 10 J-FITTED -> 10 6 14 10 480 360 10 1 }T
B-AT B-LEN IN-MEMORY CONSTANT B#   CONSTANT B-MEM
: SHOWN ( s -- n )  CANVAS ! B-MEM B# JPEG-FROM JPEG-NEXT DROP JPEG-SHOW JPEG-CLOSE ;
160 110 32 SURFACE A !   T{ A @ SHOWN A @ 5 4 150 101 PART SUMMED B0-SUM = 4 4 P@ 5 3 P@ 155 104 P@ 154 105 P@ 5 4 P@ 24 RSHIFT -> 0 -1 0 0 0 0 255 }T
40 26 32 SURFACE A !   T{ A @ SHOWN A @ 1 0 38 26 PART SUMMED B2-SUM = 0 0 P@ 39 25 P@ -> 0 -1 0 0 }T
10 30 32 SURFACE A !   T{ V-HERE @ A @ SHOWN V-HERE @ ROT = A @ 0 12 10 6 PART SUMMED SMALL-SUM = 0 11 P@ 9 18 P@ -> 0 -1 -1 0 0 }T
T{ 100 100 8 SURFACE CANVAS ! B-MEM B# JPEG-FROM JPEG-NEXT S" JPEG-SHOW" TRY JPEG-CLOSE 0 CANVAS ! -> -1 -2 }T
// ---------------------------------------------------------------- SHOW
T{ SHOW a.jpg TARGET S-FMT @ TARGET 609 338 61 43 PART SUMMED A0-SUM = 608 338 P@ 609 381 P@ J-OWNER @ -> 2 -1 0 0 0 }T
T{ 8 G-MODE SHOW large.jpg TARGET S-FMT @ TARGET 265 337 750 45 PART SUMMED LARGE1-SUM = 640 360 P@ 0= -> 2 -1 0 }T
T{ S" SHOW prog.jpg" TRY S" SHOW none.jpg" TRY S" SHOW head.jpg" TRY S" SHOW empty.jpg" TRY S" SHOW a.png" TRY S" SHOW nix" TRY J-OWNER @ 640 360 P@ 0= -> -281 -273 -282 -273 -273 -266 0 0 }T
T{ S" SHOW hurt.jpg" TRY J-OWNER @ TARGET 580 320 120 80 PART SUMMED HURT0-SUM = 640 319 P@ -> -282 0 -1 0 }T
T{ 16 G-MODE SHOW a.jpg TARGET S-FMT @ 640 360 P@ 0= -> 1 0 }T
// ---------------------------------------------------------------- in a task, and one that is stopped in the middle
TASK ONE
: BESIDE ( -- )  0 N1 ! ONE ACTIVATE S" SHOW large.jpg" EVALUATE 1 N1 ! ;
: WAITED ( -- )  0 N2 ! BEGIN PAUSE 1 N2 +! N1 @ UNTIL ;
32 G-MODE   T{ BESIDE WAITED TARGET 265 337 750 45 PART SUMMED LARGE1-SUM = N2 @ 20 > ONE TASK-ERROR HIS @ -> -1 -1 0 }T
: AT-WORK ( -- )  BEGIN PAUSE J-OWNER @ ONE = JPEG-IO 4 + W@ 16 AND AND UNTIL ;
CLG   T{ BESIDE AT-WORK SHOW a.jpg N1 @ TARGET 609 338 61 43 PART SUMMED A0-SUM = -> 1 -1 }T   // waits for its turn
T{ BESIDE AT-WORK ONE HALT J-OWNER @ SHOW a.jpg N1 @ TARGET 609 338 61 43 PART SUMMED A0-SUM = 608 338 P@ -> 0 0 -1 0 }T

// ---------------------------------------------------------------- the picture that test.py looks at (piccheck)
0 G-MODE   40 5 T-WINDOW   T{ S" SHOW last.jpg" TRY -> 0 }T
CR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR
