// picture.fs: JPEG pictures through the picture decoder (picture.md). In the image as text; COLD compiles it behind devices.fs.
// The decoder: ../picture/jpeg.md. Its interrupt 27 is one of irq_event's in forth.s. SHOW photo.jpg is in the vocabulary FILE.

SYSTEM-WORDLIST CURRENT !
$70050000 CONSTANT JPEG-IO   // the registers, 32 bits each
$70051000 CONSTANT JPEG-IN   // the bytes
: JPEG@ ( off -- x )  JPEG-IO + W@ ;
: JPEG! ( x off -- )  JPEG-IO + W! ;
28 EVENT CELL+ CONSTANT J-OWNER   // the task that has the decoder; the record of an interrupt that no device has, so HALT and KILL clear it
VARIABLE J-FROM   VARIABLE J-AT   VARIABLE J-LEFT   // the word that gives the bytes, the next one's place in the file, how many are left
VARIABLE J-MEM   // JPEG-FROM: where the file is
CREATE J-PLACE 9 CELLS ALLOT   // JPEG-SHOW: the picture's surface

// ================================================================ the bytes
: J-PUT ( a n -- )   // into the decoder, which has room for them
  OVER 7 AND 0= IF
    2DUP -8 AND OVER + SWAP ?DO I @ JPEG-IN ! 8 +LOOP
    TUCK -8 AND + SWAP 7 AND
  THEN 0 ?DO COUNT JPEG-IN C! LOOP DROP ;
: J-CTRL ( reasons -- )  4 LSHIFT  J-LEFT @ 0= 8 AND OR  1 OR  0 JPEG! ;   // the interrupt's reasons: 1 IN, 2 HEAD, 4 DONE, 8 ERR; END
: J-SLEEP ( reasons -- )  27 EVENT EV-NONE  J-CTRL  27 IRQ-ON  27 EVENT EV-WAIT ;
: J-FEED ( reasons -- )   // up to 2 KB; if there is no room for them, or nothing is left, the task sleeps until one of the reasons comes, or room
  PAUSE  J-LEFT @ 2048 MIN  DUP 0= IF DROP J-SLEEP EXIT THEN
  DUP 8 JPEG@ U> IF DROP 1 OR J-SLEEP EXIT THEN  NIP
  J-AT @ J-FROM @ EXECUTE  OVER J-PUT  DUP J-AT +!  NEGATE J-LEFT +! ;
: J-QUIET ( -- )  0 0 JPEG!  BEGIN 4 JPEG@ 16 AND WHILE PAUSE REPEAT ;   // off, empty, and nothing is on its way to the memory
: (J-MEM) ( off -- a )  J-MEM @ + ;

COMPUTER-WORDLIST CURRENT !
// ================================================================ pictures one by one
: JPEG-OPEN ( xt n -- )   // the decoder is this task's. n bytes: xt ( off -- a ) gives those from off on, 2 KB or the last ones, good until a PAUSE
  J-OWNER GET  J-QUIET  J-LEFT ! J-FROM ! 0 J-AT !  1 0 JPEG! ;
: JPEG-FROM ( a n -- )  ['] (J-MEM) SWAP JPEG-OPEN J-MEM ! ;   // n bytes in the memory
: JPEG-CLOSE ( -- )  J-OWNER @ UP@ = IF 27 IRQ-OFF J-QUIET J-OWNER RELEASE THEN ;
SYSTEM-WORDLIST CURRENT !
: J-MINE ( -- )  J-OWNER @ UP@ <> ABORT" JPEG-OPEN comes first" ;
: J-FOUND ( -- )  J-MINE  4 JPEG@ 2 AND 0= ABORT" JPEG-NEXT comes first" ;
COMPUTER-WORDLIST CURRENT !
: JPEG-NEXT ( -- f )   // to the next picture: its size is known; false: there is none
  J-MINE BEGIN 4 JPEG@
    DUP 8 AND IF 8 4 JPEG!  $14 JPEG@ 4 RSHIFT 3 AND ?DUP IF 1 = IF -281 ELSE -282 THEN THROW THEN THEN
    DUP 2 AND IF DROP TRUE EXIT THEN
    $40 AND IF 4 JPEG@ 10 AND 0= IF FALSE EXIT THEN THEN
    J-LEFT @ IF 10 J-FEED ELSE 0 J-CTRL PAUSE THEN
  AGAIN ;
SYSTEM-WORDLIST CURRENT !
: J-LESS ( n shrink -- n' )  1 OVER LSHIFT 1- ROT + SWAP RSHIFT ;
COMPUTER-WORDLIST CURRENT !
: JPEG-SIZE ( shrink -- w h )   // of the picture JPEG-NEXT has found: 0 as it is, 1 half, 2 a quarter, 3 an eighth of its width and height
  0 3 LIMITED >R  $0C JPEG@ DUP $FFFF AND R@ J-LESS  SWAP 16 RSHIFT R> J-LESS ;
: JPEG-DRAW ( s shrink -- n )   // it, at the top left of surface s; n: so many of its blocks are damaged and left out
  J-FOUND  OVER S-FMT @ 0= ABORT" a JPEG needs 16 or 32 bits a pixel"
  DUP JPEG-SIZE 3 PICK SURFACE-SIZE  ( s k w h W H )
  ROT < -ROT > OR ABORT" the picture is larger than the surface"
  BLIT-WAIT  4 4 JPEG!  4 LSHIFT OVER S-FMT @ OR $28 JPEG!  DUP @ $20 JPEG!  S-STRIDE @ $24 JPEG!  1 $2C JPEG!
  BEGIN 4 JPEG@ 4 AND 0= WHILE 4 J-FEED REPEAT
  4 4 JPEG!  $18 JPEG@  $14 JPEG@ 3 AND IF 1 MAX THEN ;
: JPEG-SKIP ( -- )  J-FOUND  2 $2C JPEG! ;   // not this one

// ================================================================ a picture as large as it can be
SYSTEM-WORDLIST CURRENT !
: J-SHRINK ( w h -- shrink )   // how it fits into w x h; 4: not at all
  4 0 DO 2DUP I JPEG-SIZE ROT > -ROT < OR 0= IF 2DROP I UNLOOP EXIT THEN LOOP 2DROP 4 ;
: J-MIDDLE ( s w h -- x y )  ROT SURFACE-SIZE ROT - 2/ -ROT SWAP - 2/ SWAP ;   // where w x h pixels are in the middle of s
: J-PLACED ( s shrink -- s' )   // the middle of s, as large as the picture
  JPEG-SIZE 2DUP 2>R 2 PICK -ROT J-MIDDLE 2 PICK P-ADDR  ( s a )
  OVER S-STRIDE @ ROT S-FMT @ 2R> ROT J-PLACE SURFACE! J-PLACE ;
: J-SPARE ( fmt -- s )   // free video memory for an eighth of it
  >R 3 JPEG-SIZE 2DUP MAX 4095 > ABORT" the picture is too large"
  OVER R@ ROW-BYTES 2DUP * V-ALLOT SWAP 2SWAP R> J-PLACE SURFACE! J-PLACE ;
: J-FITTED ( w h W H -- w' h' )   // the largest size inside W x H with the sides of w x h
  2>R 2DUP 2R@ SWAP ROT * -ROT *   ( w h hW wH )
  2DUP > IF NIP SWAP / NIP 1 MAX 2R> NIP ELSE DROP NIP SWAP / 1 MAX 2R> DROP SWAP THEN ;
: J-SQUEEZE ( s -- n )   // an eighth is still too large: the blitter makes it fit
  DUP S-FMT @ J-SPARE 3 JPEG-DRAW SWAP >R  CLG
  J-PLACE 0 0 J-PLACE SURFACE-SIZE  2DUP R@ SURFACE-SIZE J-FITTED  2DUP R> -ROT J-MIDDLE 2SWAP G-STRETCH BLIT-WAIT ;
: J-RETURN ( a -- )   // the spare memory from a on, if nobody has taken more since
  J-PLACE @ J-PLACE S-STRIDE @ J-PLACE S-H @ * + V-HERE @ = IF V-HERE ! ELSE DROP THEN ;
COMPUTER-WORDLIST CURRENT !
: JPEG-SHOW ( -- n )   // the picture JPEG-NEXT has found, in the middle of the canvas, the rest empty; the largest of the four sizes that fits
  J-FOUND  TARGET DUP S-FMT @ 0= ABORT" a JPEG needs 16 or 32 bits a pixel"
  DUP SURFACE-SIZE J-SHRINK  DUP 4 < IF CLG TUCK J-PLACED SWAP JPEG-DRAW EXIT THEN
  DROP V-HERE @ >R ['] J-SQUEEZE CATCH R> J-RETURN THROW ;

FORTH-WORDLIST CURRENT !
