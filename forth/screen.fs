// screen.fs: the words of the text screen that need no speed (forth.md, "The screen and the keyboard, as they are built"); the
// cursor, the characters, scrolling, PAGE, CLS and AT-XY are in forth.s. In the image as text; COLD compiles it behind tasks.fs.

SYSTEM-WORDLIST CURRENT !
$70100000 CONSTANT VIDEO   // the video unit's registers, 32 bits each (../display/video.md)
: VIDEO@ ( off -- x )  VIDEO + W@ ;
: VIDEO! ( x off -- )  VIDEO + W! ;

COMPUTER-WORDLIST CURRENT !
: TEXT-WINDOW ( top rows -- )   // the rows that scroll, then PAGE; the other rows keep their text
  SWAP ROWS 1- UMIN SWAP OVER ROWS SWAP - UMIN 1 MAX  W-ROWS ! W-TOP !  PAGE ;
: TEXT-WINDOW@ ( -- top rows )  W-TOP @ W-ROWS @ ;
: T! ( c row col ink paper -- )   // a character anywhere on the screen, with the font and the flags of COLOURS; outside: nothing
  255 AND 16 LSHIFT SWAP 255 AND 24 LSHIFT OR >R
  2DUP COLUMNS U< SWAP ROWS U< AND 0= IF RDROP 2DROP DROP EXIT THEN
  4 * SWAP ROW-ADDR +  SWAP 255 AND R> OR COLOURS @ $FF00 AND OR  SWAP W! ;
: INK ( n -- )  255 AND 24 LSHIFT COLOURS @ $FFFFFF AND OR COLOURS ! ;   // colours of the palette, for what is written from now on
: PAPER ( n -- )  255 AND 16 LSHIFT COLOURS @ $FF00FFFF AND OR COLOURS ! ;
: BLINK ( -- )  COLOURS @ $8000 OR COLOURS ! ;   // what is written from now on blinks
: -BLINK ( -- )  COLOURS @ $FFFF7FFF AND COLOURS ! ;
: BLINK-RATE ( n -- )  255 AND $60 VIDEO! ;   // shown for n pictures, then hidden for n; 0: always shown
: VSYNC ( -- )  FRAMES @ BEGIN PAUSE DUP FRAMES @ <> UNTIL DROP ;   // until the next picture begins; the others run
: FONT-ADDR ( f -- a )  7 AND 12 LSHIFT $70110000 + ;   // font f in the font RAM: 16 bytes a character; 32 bits an access. 8 .. 15 are 0 .. 7, each row twice

FORTH-WORDLIST CURRENT !
