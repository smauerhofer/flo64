// mouse.fs: the mouse and its pointer (mouse.md). In the image as text; COLD compiles it behind keyboard.fs. The keyboard's interrupt (forth.s)
// follows the mouse: it adds up its movements and puts sprite 0 there.

COMPUTER-WORDLIST CURRENT !
MOUSE-VARS  8 + CONSTANT MOUSE-X   // where it points to: the screen's pixels, from the top left
MOUSE-VARS 16 + CONSTANT MOUSE-Y
MOUSE-VARS 24 + CONSTANT MOUSE-BUTTONS   // which are down: 1 left, 2 right, 4 middle
MOUSE-VARS 32 + CONSTANT MOUSE-WHEEL   // the wheel's steps, added up: away from the hand is positive
SYSTEM-WORDLIST CURRENT !
MOUSE-VARS 40 + CONSTANT MOUSE-HOT   // the pixel of the pointer that is at MOUSE-X MOUSE-Y: x, y
MOUSE-VARS 56 + CONSTANT MOUSE-AT   // MOUSE-X MOUSE-Y when a button went down the last time
MOUSE-VARS 72 + CONSTANT MOUSE-CLICKS   // how often each of the three went down;
CREATE MOUSE-SEEN 24 ALLOT   // how often when MOUSE-CLICK? was asked
CREATE ARROW 9 CELLS ALLOT   $3C0E0000 64 16 16 2 ARROW SURFACE!   // a surface below the fonts, so V-EMPTY does not free it
VARIABLE MOUSE-IMAGE   ARROW MOUSE-IMAGE !   // the pointer's surface
CREATE ARROW-DOTS   // # black, + white
  S" #               " CHARS,  S" ##              " CHARS,  S" #+#             " CHARS,  S" #++#            " CHARS,
  S" #+++#           " CHARS,  S" #++++#          " CHARS,  S" #+++++#         " CHARS,  S" #++++++#        " CHARS,
  S" #+++++++#       " CHARS,  S" #++++++++#      " CHARS,  S" #+++++#####     " CHARS,  S" #++#++#         " CHARS,
  S" #+# #++#        " CHARS,  S" ##  #++#        " CHARS,  S" #    #++#       " CHARS,  S"      ##        " CHARS,
: DOT>ARGB ( c -- x )  DUP '#' = IF DROP $FF000000 ELSE '+' = $FFFFFFFF AND THEN ;
: ARROW! ( -- )  256 0 DO ARROW-DOTS I + C@ DOT>ARGB ARROW @ I 4 * + W! LOOP ;
ARROW!
: CELL-AT ( x y -- col row )   // the character at a pixel
  0 MAX COLUMNS 10 / / ROWS 1- MIN  SWAP 0 MAX 3 RSHIFT COLUMNS 1- MIN SWAP ;
: BUTTON# ( n -- n' )  0 MAX 2 MIN ;
: MOUSE-CTRL ( on off -- )  KBD $14 + DUP >R W@ SWAP INVERT AND OR R> W! ;

COMPUTER-WORDLIST CURRENT !
: MOUSE-XY! ( x y -- )  0 MAX COLUMNS 9 * 2/ 1- MIN MOUSE-Y !  0 MAX COLUMNS 8 * 1- MIN MOUSE-X !
  MOUSE-VARS @ 2 AND IF MOUSE-X @ MOUSE-HOT @ - MOUSE-Y @ MOUSE-HOT CELL+ @ - 0 SPRITE-XY THEN ;
: MOUSE@ ( -- x y buttons )  MOUSE-X @ MOUSE-Y @ MOUSE-BUTTONS @ ;
: MOUSE-CELL ( -- col row )  MOUSE-X @ MOUSE-Y @ CELL-AT ;   // the character that it points to
: MOUSE-BUTTON? ( n -- f )  MOUSE-BUTTONS @ SWAP BUTTON# RSHIFT 1 AND 0<> ;   // is it down now? 0 left, 1 right, 2 middle
: MOUSE-CLICK? ( n -- f )   // did it go down since this was asked the last time?
  BUTTON# CELLS  DUP MOUSE-CLICKS + @  SWAP MOUSE-SEEN +  2DUP @ <> >R ! R> ;
: CLICK-XY ( -- x y )  MOUSE-AT @ MOUSE-AT CELL+ @ ;   // where it was when a button went down the last time
: CLICK-CELL ( -- col row )  CLICK-XY CELL-AT ;
: MOUSE-POINTER ( s x y -- )   // surface s (graphics.md, "Sprites") is the pointer, its pixel x y points; shown, and the mouse is followed
  MOUSE-HOT CELL+ ! MOUSE-HOT !  DUP MOUSE-IMAGE !  0 0 ROT 0 SPRITE  3 MOUSE-VARS !  MOUSE-X @ MOUSE-Y @ MOUSE-XY!  2 0 MOUSE-CTRL ;
: MOUSE-ON ( -- )   // followed, an arrow in the middle of the screen
  0 MOUSE-VARS !  KBD 8 + @ DROP  0 MOUSE-BUTTONS ! 0 MOUSE-WHEEL !  MOUSE-CLICKS MOUSE-SEEN 24 MOVE
  COLUMNS 4 * COLUMNS 9 * 4 / MOUSE-XY!  ARROW 0 0 MOUSE-POINTER ;
: MOUSE-OFF ( -- )  0 2 MOUSE-CTRL  0 MOUSE-VARS !  0 SPRITE-OFF ;
: MOUSE-HIDE ( -- )  1 MOUSE-VARS !  2 0 MOUSE-CTRL  0 SPRITE-OFF ;   // still followed
: MOUSE-SHOW ( -- )  MOUSE-IMAGE @ MOUSE-HOT @ MOUSE-HOT CELL+ @ MOUSE-POINTER ;   // the pointer again, also after SPRITES-OFF
FORTH-WORDLIST CURRENT !
