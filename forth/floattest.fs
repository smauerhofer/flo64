// floattest.fs: the tests of the floats and of PERF (float.fs, perf.fs), an image of its own. Behind them comes build/floatcheck.fs, which
// test.py makes: numbers read, printed and calculated with, and the exact results. (Another image has build/funccheck.fs, also by test.py: the functions.)

: TRY ( a n -- ior )  ['] EVALUATE CATCH DUP IF NIP NIP THEN ;
: SAME-TEXT ( a1 n1 a2 n2 -- f )  2 PICK OVER <> IF 2DROP 2DROP 0 EXIT THEN  DROP SWAP TRUE SWAP 0 ?DO ( a1 a2 f ) 2 PICK I + C@ 2 PICK I + C@ = AND LOOP NIP NIP ;
$7FFFFFFFFFFFFFFF CONSTANT MAX-N

// ---------------------------------------------------------------- as numbers in a program
T{ 1E 1.5E0 -2E 1E-3 0E -> $3FF0000000000000 $3FF8000000000000 $C000000000000000 $3F50624DD2F1A9FC 0 }T
: C1 ( -- r )  2.5E ;   T{ C1 1e1 F* F>S HEX 1E 1E0 DECIMAL -> 25 30 480 }T
T{ S" E" TRY S" 1E999" TRY S" 1E5X" TRY S" 1.5" TRY S" -E1" TRY S" 1.2.3E" TRY S" HEX 1.5E" TRY DECIMAL -> -13 -13 -13 -13 -13 -13 -13 }T
T{ S" 12.5" >FLOAT S"   " >FLOAT S" " >FLOAT S" 1E5 " >FLOAT S" ." >FLOAT S" -7" >FLOAT S"  1E" >FLOAT -> 12.5E -1 0 -1 0 -1 0 0 -7E -1 1E -1 }T
T{ S" 1.7976931348623159E308" >FLOAT S" -1E309" >FLOAT -> 0 0 }T
// ---------------------------------------------------------------- compare
T{ 1E 2E F< 2E 1E F< 1E 1E F< 2E 1E F> 1E 2E F> 1E 1E F= 1E 2E F= 0E -0E F= -> -1 0 0 -1 0 -1 0 -1 }T
T{ 1E 2E F<> 1E 1E F<> 1E 1E F<= 2E 1E F<= 1E 1E F>= 1E 2E F>= -1E F0< -0E F0< 1E F0< 0E F0= -0E F0= 1E F0= -> -1 0 -1 0 -1 0 -1 0 0 -1 -1 0 }T
T{ NAN NAN F= NAN 1E F< NAN 1E F> NAN 1E F<= NAN 1E F>= NAN NAN F<> NAN F0< NAN F0= -> 0 0 0 0 0 -1 0 0 }T
T{ 7 S>F -7 S>F F>S -7.9E F>S 7.9E F>S 1E FNEGATE -3E FABS -> 7E -7 -7 7 -1E 3E }T
T{ 1E100 FLOOR -1E100 FCEIL 4503599627370497E FROUND 2.5E FROUND 3.5E FROUND -2.5E FROUND INFINITY FTRUNC -> 1E100 -1E100 4503599627370497E 2E 4E -2E INFINITY }T
VARIABLE SF
T{ 134217729E 134217729E -18014398777917440E FMA -> 1E }T   T{ -1 SF ! 1.5E SF SF! SF @ SF SF@ -> $FFFFFFFF3FC00000 1.5E }T
// ---------------------------------------------------------------- errors: a THROW, or infinity and NaN
T{ FTRAPS? S" 1E 0E F/" TRY S" 0E 0E F/" TRY S" 1E300 1E300 F*" TRY S" -1E FSQRT" TRY S" 1E30 F>S" TRY S" 1E-300 1E-300 F*" TRY SWAP -> -1 -42 -46 -43 -46 -46 0 0 }T
T{ S" 0E FLN" TRY S" -1E FLN" TRY S" 1000E FEXP" TRY S" 2E FASIN" TRY S" 0E -1E F**" TRY S" -2E 0.5E F**" TRY S" INFINITY FSIN" TRY S" 10E 400E F**" TRY -> -42 -46 -43 -46 -42 -46 -46 -43 }T
FALSE FTRAPS FERRORS-CLEAR
T{ FTRAPS? FERRORS@ 1E 0E F/ FERRORS@ 0E 0E F/ FERRORS@ 1E300 1E300 F* FERRORS@ FERRORS-CLEAR FERRORS@ -> 0 0 INFINITY 8 NAN 24 INFINITY 29 0 }T
T{ 1E-300 1E-300 F* FERRORS@ 1E30 F>S -1E30 F>S NAN F>S FERRORS-CLEAR -> 0 3 MAX-N MAX-N NEGATE 1- 0 }T
T{ 0E FLN -1E FLN INFINITY FLN NAN FLN 1000E FEXP -1000E FEXP INFINITY FEXP INFINITY FNEGATE FEXP NAN FEXP -> INFINITY FNEGATE NAN INFINITY NAN INFINITY 0 INFINITY 0 NAN }T
T{ INFINITY FSINCOS NAN FSIN INFINITY FATAN 2E F* NAN FATAN NAN 1E FATAN2 1E NAN FATAN2 2E FACOS INFINITY FLOG 0E FLOG -> NAN NAN NAN PI NAN NAN NAN NAN INFINITY INFINITY FNEGATE }T
T{ 5E 0E F** NAN 0E F** 0E 3E F** 0E 2.5E F** 0E -3E F** INFINITY 2.5E F** INFINITY -2E F** -8E 0.3E F** NAN 2E F** 2E NAN F** 2E INFINITY F** 2E INFINITY FNEGATE F** -> 1E 1E 0 0 INFINITY INFINITY 0 NAN NAN NAN INFINITY 0 }T
T{ 0E 0E FATAN2 0E -1E FATAN2 -1E 0E FATAN2 1E 1E FATAN2 -1E -1E FATAN2 -> 0 PI PI -2E F/ PI 4E F/ PI -0.75E F* }T
TASK ONE   VARIABLE V1   VARIABLE V2
: OTHER  ONE ACTIVATE FTRAPS? V1 ! FALSE FTRAPS 1E 0E F/ V2 ! PAUSE FERRORS@ V1 +! ;   TRUE FTRAPS FERRORS-CLEAR
T{ OTHER PAUSE FTRAPS? FERRORS@ 1E 3E F/ DROP PAUSE FERRORS@ V1 @ V2 @ -> -1 0 1 7 INFINITY }T   // each task has its own flags
// ---------------------------------------------------------------- printing: what TYPE got is on the screen
: ON-SCREEN ( n -- a n )   // the last n characters
  COL @ OVER - 4 * ROW @ ROW-ADDR +  OVER 0 ?DO DUP I 4 * + C@ PAD I + C! LOOP DROP PAD SWAP ;
: SHOWS ( r xt a n -- f )   // xt prints r as this text
  2>R 0 ROW @ AT-XY EXECUTE 2R> COL @ OVER = >R DUP ON-SCREEN SAME-TEXT R> AND ;
: 'F. ['] F. ;   : 'FS. ['] FS. ;   : 8R 8 F.R ;   : 2R 2 F.R ;
T{ 0E 'F. S" 0. " SHOWS -0E 'F. S" -0. " SHOWS 0E 'FS. S" 0E0 " SHOWS INFINITY 'F. S" inf " SHOWS INFINITY FNEGATE 'FS. S" -inf " SHOWS NAN 'F. S" nan " SHOWS -> -1 -1 -1 -1 -1 -1 }T
T{ 1.25E ' 8R S"     1.25" SHOWS 1.25E ' 2R S" 1.25" SHOWS HEX $4024000000000000 'F. S" 10. " SHOWS BASE @ DECIMAL -> -1 -1 -1 16 }T
3 PRECISION !   T{ 3.14159E 'F. S" 3.14 " SHOWS 1E 3E F/ 'FS. S" 3.33E-1 " SHOWS 99999E 'F. S" 100000. " SHOWS 2E 'F. S" 2. " SHOWS -> -1 -1 -1 -1 }T   17 PRECISION !
// ---------------------------------------------------------------- PERF
: STATES ( -- n )  0 8 2 DO I PERF@ + LOOP ;   : WORK ( n -- n )  1+ 100 0 DO I DROP LOOP ;   : MEASURED ( -- n )  PERF-START 5 WORK PERF-STOP ;
T{ MEASURED 1 PERF@ 1 PERF@ = 1 PERF@ STATES - 11 PERF@ 500 1000 WITHIN -> 6 -1 0 -1 }T
T{ 5 ' WORK PERF 0 ROW @ 1- AT-XY S" INTRS" TYPE COL @ 0 ROW @ 1+ AT-XY 5 PERF-NAME DROP C@ 11 PERF-NAME DROP C@ 21 PERF-NAME DROP C@ -> 6 5 'X' 'I' 'I' }T

// ---------------------------------------------------------------- for floatcheck.fs
: IN ( x a n -- )  >FLOAT IF = ELSE DROP 0 THEN CHECKED ;
: OUT ( r a1 n1 a2 n2 -- )  2>R 2>R  DUP ['] POINT-FORM FTEXT 2R> SAME-TEXT  SWAP ['] E-FORM FTEXT 2R> SAME-TEXT  AND CHECKED ;
: SAME ( x y -- )  = CHECKED ;
: SF@! ( r -- r' )  SF SF! SF SF@ ;
CREATE LONG-TEXT 2000 ALLOT   VARIABLE LONG#
: +T ( "text" -- )  BL WORD COUNT DUP >R LONG-TEXT LONG# @ + SWAP MOVE R> LONG# +! ;
: TEXT ( -- )  0 LONG# ! ;
: LONG ( x -- )  LONG-TEXT LONG# @ IN ;
>IN @ FROM !
