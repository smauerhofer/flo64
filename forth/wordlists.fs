// wordlists.fs: word lists, vocabularies and the search order (forth.md, "The word lists, as they are built"), after flo32's. In the image as
// text; COLD compiles it behind tasks.fs.
// A word list (wid) is 32 cells, the newest word of each of its threads. The search order is CONTEXT, 8 cells, of which #ORDER count, CONTEXT @ is
// searched first; after them always ROOT, where the words are that change the order. New words go into CURRENT. All three are the task's own.

: GET-CURRENT ( -- wid )  CURRENT @ ;
: SET-CURRENT ( wid -- )  CURRENT ! ;
: WORDLIST ( -- wid )  ALIGN HERE  32 0 DO 0 , LOOP ;   // a new one, empty

SYSTEM-WORDLIST SET-CURRENT
VARIABLE VOC-LINK   // the newest vocabulary's word list, 0: none; behind its 32 cells the one before
: (VOC) ( wid -- )  CONTEXT !  #ORDER @ 0= IF 1 #ORDER ! THEN ;
FORTH-WORDLIST SET-CURRENT
: SYSTEM ( -- )  SYSTEM-WORDLIST (VOC) ;   // in place of the first one of the search order, as each vocabulary
: COMPUTER ( -- )  COMPUTER-WORDLIST (VOC) ;
: VOCABULARY ( "name" -- )  CREATE WORDLIST VOC-LINK @ , VOC-LINK !  DOES> (VOC) ;

ROOT-WORDLIST SET-CURRENT
: FORTH ( -- )  FORTH-WORDLIST (VOC) ;
: GET-ORDER ( -- widn .. wid1 n )   // wid1 is searched first
  #ORDER @ 0 ?DO #ORDER @ I - 1- CELLS CONTEXT + @ LOOP #ORDER @ ;
: SET-ORDER ( widn .. wid1 n -- )   // n = -1: FORTH, then COMPUTER
  DUP -1 = IF DROP COMPUTER-WORDLIST FORTH-WORDLIST 2 THEN
  DUP 8 U> IF -49 THROW THEN
  DUP #ORDER !  0 ?DO I CELLS CONTEXT + ! LOOP ;
: ONLY ( -- )  -1 SET-ORDER ;
: ALSO ( -- )  #ORDER @ 0= IF -50 THROW THEN  GET-ORDER OVER SWAP 1+ SET-ORDER ;   // the first one twice
: PREVIOUS ( -- )  #ORDER @ 2 < IF -50 THROW THEN  GET-ORDER NIP 1- SET-ORDER ;   // the first one out
: DEFINITIONS ( -- )  CONTEXT @ SET-CURRENT ;   // new words go into the first one

FORTH-WORDLIST SET-CURRENT
: .VOC ( wid -- )   // its name; one without a name: its address
  DUP FORTH-WORDLIST = IF DROP ." FORTH " EXIT THEN
  DUP COMPUTER-WORDLIST = IF DROP ." COMPUTER " EXIT THEN
  DUP SYSTEM-WORDLIST = IF DROP ." SYSTEM " EXIT THEN
  DUP ROOT-WORDLIST = IF DROP ." ROOT " EXIT THEN
  VOC-LINK @ BEGIN DUP WHILE 2DUP = IF DROP 32 - .NAME SPACE EXIT THEN 32 CELLS + @ REPEAT DROP U. ;
ROOT-WORDLIST SET-CURRENT
: ORDER ( -- )   // what is searched, the first one on the left, and where new words go
  ." search: " #ORDER @ 0 ?DO I CELLS CONTEXT + @ .VOC LOOP ." (ROOT)" CR ." definitions: " GET-CURRENT .VOC ;
FORTH-WORDLIST SET-CURRENT
