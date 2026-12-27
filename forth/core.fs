// core.fs: the kernel's words that are written in FORTH. They are in the image as text; COLD compiles them.

// ---- numbers of two cells, and numbers in texts
: D. ( d -- )  TUCK DABS <# #S ROT SIGN #> TYPE SPACE ;
: UD. ( ud -- )  <# #S #> TYPE SPACE ;
: D.R ( d w -- )  >R TUCK DABS <# #S ROT SIGN #>  R> OVER - SPACES TYPE ;
: DIGIT? ( c -- n -1 | 0 )
  DUP '0' '9' 1+ WITHIN IF '0' -
  ELSE DUP 'a' 'z' 1+ WITHIN IF 32 - THEN
    DUP 'A' 'Z' 1+ WITHIN 0= IF DROP 0 EXIT THEN 55 -
  THEN
  DUP BASE @ U< IF -1 ELSE DROP 0 THEN ;
: >NUMBER ( ud a n -- ud' a' n' )
  BEGIN DUP WHILE
    OVER C@ DIGIT? 0= IF EXIT THEN
    >R 2SWAP BASE @ * SWAP BASE @ UM* ROT +  R> 0 D+ 2SWAP
    1 /STRING
  REPEAT ;

// ---- VALUE, DEFER
: VALUE ( x "name" -- )  CREATE , DOES> @ ;
: TO ( x "name" -- )
  ' >BODY STATE @ IF POSTPONE LITERAL POSTPONE ! ELSE ! THEN ; IMMEDIATE
: DEFER ( "name" -- )  CREATE ['] ABORT , DOES> @ EXECUTE ;
: IS ( xt "name" -- )
  ' >BODY STATE @ IF POSTPONE LITERAL POSTPONE ! ELSE ! THEN ; IMMEDIATE

// ---- CASE
: CASE ( -- 0 )  0 ; IMMEDIATE COMPILE-ONLY
: OF ( -- orig )  POSTPONE OVER POSTPONE = POSTPONE IF POSTPONE DROP ; IMMEDIATE COMPILE-ONLY
: ENDOF ( orig -- orig' )  POSTPONE ELSE ; IMMEDIATE COMPILE-ONLY
: ENDCASE ( 0 orig .. -- )
  POSTPONE DROP BEGIN ?DUP WHILE POSTPONE THEN REPEAT ; IMMEDIATE COMPILE-ONLY
