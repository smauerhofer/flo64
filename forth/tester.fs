// tester.fs: T{ what is done -> what must be on the stack }T, for test.fs and test.py's random programs. Only in an image for the simulation

VARIABLE WRONG   VARIABLE TESTS   VARIABLE FROM   VARIABLE DEPTH0   VARIABLE COUNT1   VARIABLE BAD
CREATE RESULTS 64 CELLS ALLOT
: T{ ( -- )  >IN @ FROM !  DEPTH DEPTH0 ! ;
: -> ( .. -- )  DEPTH DEPTH0 @ - 0 MAX DUP COUNT1 !  0 ?DO RESULTS I CELLS + ! LOOP ;
: FAILS ( -- )  1 WRONG +!  CR ." WRONG: T{" SOURCE DROP FROM @ + >IN @ FROM @ - TYPE
  ."  it gives " COUNT1 @ BEGIN ?DUP WHILE 1- RESULTS OVER CELLS + @ . REPEAT ;
: }T ( .. -- )
  1 TESTS +!  DEPTH DEPTH0 @ - DUP COUNT1 @ <> BAD !
  0 MAX 0 ?DO RESULTS I CELLS + @ <> IF TRUE BAD ! THEN LOOP  BAD @ IF FAILS THEN ;
: CHECKED ( f -- )   // for the checks that test.py makes
  1 TESTS +! 0= IF 1 WRONG +! CR ." WRONG: " SOURCE DROP FROM @ + >IN @ FROM @ - TYPE THEN  >IN @ FROM ! ;
