// graphics.fs: pictures, the layers, sprites, the copper (graphics.md). In the image as text; COLD compiles it behind screen.fs.
// A surface is a picture in the video memory: a screen, tiles, a sprite's pattern. Pixels are drawn by the blitter (../display/blitter.md).

// ================================================================ the video memory
SYSTEM-WORDLIST CURRENT !
$3C0F0000 CONSTANT V-FONTS   // the blitter's copy of the fonts; the text is below, the two screens of 4 MB each above
$3C100000 CONSTANT V-SCREENS   $3C900000 CONSTANT V-FREE   $40000000 CONSTANT V-END
VARIABLE V-HERE   V-FREE V-HERE !
COMPUTER-WORDLIST CURRENT !
: V-ALLOT ( n -- a )   // n bytes of it, at a multiple of 32
  31 + -32 AND  V-END V-HERE @ - OVER U< ABORT" the video memory is full"  V-HERE @ SWAP V-HERE +! ;
: V-EMPTY ( -- )  V-FREE V-HERE ! ;   // all of it is free again, but the screens
: V-UNUSED ( -- u )  V-END V-HERE @ - ;

// ================================================================ surfaces: 9 cells
SYSTEM-WORDLIST CURRENT !
: S-STRIDE ( s -- a )  8 + ;   // (its address in the video memory is the first cell)
: S-W ( s -- a )  16 + ;   : S-H ( s -- a )  24 + ;
: S-FMT ( s -- a )  32 + ;   // 0 8 bits, 1 16 bits, 2 32 bits a pixel
: S-CLIP ( s -- a )  40 + ;   // x0 y0 x1 y1: only what is inside is drawn, x1 and y1 included
: UNCLIP ( s -- )  DUP S-CLIP >R 0 R@ ! 0 R@ 8 + ! DUP S-W @ 1- R@ 16 + ! S-H @ 1- R> 24 + ! ;
: BITS>FMT ( bits -- fmt )  DUP 8 = OVER 16 = OR OVER 32 = OR 0= ABORT" 8, 16 or 32 bits a pixel"  4 RSHIFT ;
: SURFACE! ( a stride w h fmt s -- )  >R R@ S-FMT ! R@ S-H ! R@ S-W ! R@ S-STRIDE ! R@ ! R> UNCLIP ;
: ROW-BYTES ( w fmt -- n )  LSHIFT 31 + -32 AND ;
CREATE SCREENS 18 CELLS ALLOT   // two screens
VARIABLE G-SHOWN   VARIABLE G-DRAWN   // the surface that is shown, 0: none; the one that is drawn when a task has not said which
COMPUTER-WORDLIST CURRENT !
: SURFACE ( w h bits -- s )   // a new one, its pixels 0 .. 4095 wide and high; the memory may hold anything
  BITS>FMT >R  2DUP 1 4096 WITHIN SWAP 1 4096 WITHIN AND 0= ABORT" a surface has 1 to 4095 pixels a side"
  OVER R@ ROW-BYTES 2DUP * V-ALLOT SWAP 2SWAP R>  ALIGN HERE DUP >R 9 CELLS ALLOT SURFACE! R> ;
: SURFACE-SIZE ( s -- w h )  DUP S-W @ SWAP S-H @ ;
: PART ( s x y w h -- s' )   // a part of a surface as one of its own, on the same pixels; for a sprite x must be a multiple of 32 bytes
  2>R  2 PICK S-STRIDE @ * SWAP 2 PICK S-FMT @ LSHIFT + OVER @ +  ( s a )
  SWAP DUP S-STRIDE @ SWAP S-FMT @ 2R> ROT  ALIGN HERE DUP >R 9 CELLS ALLOT SURFACE! R> ;
USER CANVAS   // the surface that this task draws on; 0: the screen
SYSTEM-WORDLIST CURRENT !
: TARGET ( -- s )  CANVAS @ ?DUP 0= IF G-DRAWN @ DUP 0= ABORT" no graphics: G-MODE" THEN ;
COMPUTER-WORDLIST CURRENT !
: CLIP ( x y w h -- )   // draw only inside this rectangle of the canvas
  TARGET DUP UNCLIP S-CLIP >R  2OVER ROT + 1- >R + 1- R>  ( x0 y0 x1 y1 )
  R@ 24 + @ MIN R@ 24 + !  R@ 16 + @ MIN R@ 16 + !  R@ 8 + @ MAX R@ 8 + !  R@ @ MAX R@ !
  R@ @ R@ 16 + @ > R@ 8 + @ R@ 24 + @ > OR IF 1 R@ ! 1 R@ 8 + ! 0 R@ 16 + ! 0 R@ 24 + ! THEN RDROP ;   // nothing is left
: NO-CLIP ( -- )  TARGET UNCLIP ;

// ================================================================ the blitter
// Nobody may PAUSE between a command's first register and its last: another task could draw. So wait for room first; then exception 14 never comes.
SYSTEM-WORDLIST CURRENT !
$7000F000 CONSTANT BLITTER
: BLIT! ( x off -- )  BLITTER + W! ;
: XY ( x y -- u )  16 LSHIFT SWAP $FFFF AND OR ;
: SIZE ( w h -- u )  0 MAX 4095 MIN SWAP 0 MAX 4095 MIN SWAP XY ;
: AIM ( x y -- )   // where the next command draws
  BEGIN BLITTER 4 + W@ $1F00 AND 0= WHILE PAUSE REPEAT
  TARGET >R  XY $28 BLIT!  R@ @ $20 BLIT!  R@ S-STRIDE @ $24 BLIT!
  R@ S-CLIP 2@ SWAP XY $60 BLIT!  R> S-CLIP 16 + 2@ SWAP XY $64 BLIT! ;
: DO-IT ( op -- )  TARGET S-FMT @ 4 LSHIFT OR $400 OR $70 BLIT! ;   // with CLIP
: ?ALPHA ( -- )  TARGET S-FMT @ 0= ABORT" no alpha with 8 bits a pixel" ;
: SAME-FORMAT ( s -- s )  DUP S-FMT @ TARGET S-FMT @ <> ABORT" the surfaces have different pixels" ;
: FROM-XY ( s sx sy -- )  XY $38 BLIT!  DUP @ $30 BLIT!  S-STRIDE @ $34 BLIT! ;
: COPY-OF ( s sx sy w h x y -- )  AIM SIZE $2C BLIT! FROM-XY ;
COMPUTER-WORDLIST CURRENT !
: BLIT-WAIT ( -- )  BEGIN BLITTER 4 + W@ 1 AND WHILE PAUSE REPEAT ;   // until all is drawn
: G-RECT ( x y w h colour -- )  >R 2SWAP AIM SIZE $2C BLIT! R> $40 BLIT! 0 DO-IT ;
: G-FRAME ( x y w h thick colour -- )  2>R 2SWAP AIM SIZE $2C BLIT! 2R> $40 BLIT! 1 MAX 255 MIN $54 BLIT! 8 DO-IT ;   // its lines inside
: P-LINE ( x0 y0 x1 y1 colour -- )  >R 2SWAP AIM XY $50 BLIT! R> $40 BLIT! 7 DO-IT ;   // with both ends
: G-SHADE ( x y w h argb -- )  ?ALPHA >R 2SWAP AIM SIZE $2C BLIT! R> $40 BLIT! 255 $4C BLIT! 4 DO-IT ;   // a see-through rectangle
: CLG ( -- )  0 0 TARGET SURFACE-SIZE 0 G-RECT ;   // all pixels 0: transparent
: G-COPY ( s sx sy w h x y -- )  6 PICK SAME-FORMAT DROP COPY-OF 1 DO-IT ;   // from a surface; it may be the canvas itself
: G-STAMP ( s sx sy w h x y -- )  6 PICK SAME-FORMAT DROP COPY-OF 0 $48 BLIT! 2 DO-IT ;   // but not the pixels 0
: G-BLEND ( s sx sy w h x y alpha -- )   // s with 32 bits a pixel, each with its alpha, times 0 .. 255
  ?ALPHA 7 PICK S-FMT @ 2 <> ABORT" G-BLEND: 32 bits a pixel"  >R COPY-OF R> 255 AND $4C BLIT! 3 DO-IT ;
: G-ROP ( s sx sy w h x y rop -- )  7 PICK SAME-FORMAT DROP  >R COPY-OF R> 15 AND 6 LSHIFT 5 OR DO-IT ;   // 6 XOR, 8 AND, 14 OR ..
: G-STRETCH ( s sx sy sw sh x y w h -- )  8 PICK SAME-FORMAT DROP   // sw x sh pixels become w x h, but not the pixels 0
  2SWAP AIM SIZE $2C BLIT! SIZE $3C BLIT! FROM-XY  0 $48 BLIT!  $1009 DO-IT ;

// ---- text
VARIABLE G-FONT   8 G-FONT !   // 0 .. 7 have 8 x 8 pixels a character, 8 .. 15 8 x 16
SYSTEM-WORDLIST CURRENT !
VARIABLE FONTS?   0 FONTS? !   // the copy is there
: ROWS-TWICE ( h -- w )  DUP 255 AND $101 * SWAP 8 RSHIFT 255 AND $1010000 * + ;   // two rows, each twice
COMPUTER-WORDLIST CURRENT !
: FONTS-COPY ( -- )   // after a change of a font. Fonts 8 .. 15 are 0 .. 7 with each row twice, as on the screen
  BLIT-WAIT 32768 0 DO
    $70110000 I + W@ DUP V-FONTS I + W!
    I 8 AND IF DROP ELSE  V-FONTS 32768 + I + I 4 AND +  OVER ROWS-TWICE OVER W!  SWAP 16 RSHIFT ROWS-TWICE SWAP 4 + W! THEN
  4 +LOOP  TRUE FONTS? ! ;
: G-TYPE ( a n x y colour -- )   // text, only its ink
  FONTS? @ 0= IF FONTS-COPY THEN  -ROT 2>R -ROT 2R> 2SWAP 0 ?DO  ( colour x y a )
    2 PICK 2 PICK AIM  DUP C@ 4 LSHIFT G-FONT @ 15 AND 12 LSHIFT + V-FONTS + $30 BLIT!  1 $34 BLIT!  0 $38 BLIT!
    8 G-FONT @ 8 AND 8 + SIZE $2C BLIT!  3 PICK $40 BLIT!  $806 DO-IT  1+ ROT 8 + -ROT
  LOOP 2DROP 2DROP ;

// ---- pixels
SYSTEM-WORDLIST CURRENT !
: P-ADDR ( x y s -- a )  >R R@ S-STRIDE @ * SWAP R@ S-FMT @ LSHIFT + R> @ + ;
ALSO ASSEMBLER
CODE (P!) ( x y colour s -- )
  R0 T MOVR, DROP, R1 T MOVR, DROP, R2 T MOVR, DROP, R3 T MOVR, DROP,
  R4 R0 40 LDR3, R3 R4 CMP2, GE IF, R4 R0 56 LDR3, R3 R4 CMP2, LE IF, R4 R0 48 LDR3, R2 R4 CMP2, GE IF, R4 R0 64 LDR3, R2 R4 CMP2, LE IF,   // in the clip
    R4 R0 8 LDR3, DUP, T R2 MOVR, DUP, T R4 MOVR, MUL, NIP, R5 T MOVR, DROP,   // y * stride
    R4 R0 32 LDR3, R3 R3 R4 LSL3, R5 R5 R3 ADD3, R3 R0 LDR, R5 R5 R3 ADD3,
    R4 1 CMPI2, LO IF, R1 R5 STRB, RET, THEN,  EQ IF, R1 R5 STRH, RET, THEN,  R1 R5 STRW,
  THEN, THEN, THEN, THEN, RET, END-CODE
PREVIOUS
: ON-IT? ( x y s -- f )  >R R@ S-H @ U< SWAP R> S-W @ U< AND ;
COMPUTER-WORDLIST CURRENT !
: P! ( x y colour -- )  TARGET BLIT-WAIT (P!) ;
: P@ ( x y -- colour )  TARGET >R 2DUP R@ ON-IT? 0= IF RDROP 2DROP 0 EXIT THEN   // outside: 0
  BLIT-WAIT R@ P-ADDR R> S-FMT @ DUP 0= IF DROP C@ ELSE 1 = IF H@ ELSE W@ THEN THEN ;
SYSTEM-WORDLIST CURRENT !
USER C-X   USER C-Y   USER C-COLOUR   // its middle; each task may draw one
: ROUND ( r xt -- )   // xt ( dx dy -- ) for an eighth of a circle, dx >= dy (Bresenham)
  >R 0 OVER 1 SWAP -  ( x y err )
  BEGIN 2 PICK 2 PICK >= WHILE
    2 PICK 2 PICK R@ EXECUTE  SWAP 1+ SWAP
    DUP 0> IF ROT 1- -ROT OVER 3 PICK - 2* + 1+ ELSE OVER 2* + 1+ THEN
  REPEAT RDROP 2DROP DROP ;
: 4P ( dx dy -- )  2DUP C-Y @ + SWAP C-X @ + SWAP C-COLOUR @ P!  2DUP C-Y @ + SWAP C-X @ SWAP - SWAP C-COLOUR @ P!
  2DUP C-Y @ SWAP - SWAP C-X @ + SWAP C-COLOUR @ P!  C-Y @ SWAP - SWAP C-X @ SWAP - SWAP C-COLOUR @ P! ;
: 8P ( dx dy -- )  2DUP 4P SWAP 4P ;
: 2H ( dx dy -- )  OVER 2* 1+ >R  2DUP C-Y @ + SWAP C-X @ SWAP - SWAP R@ 1 C-COLOUR @ G-RECT  C-Y @ SWAP - SWAP C-X @ SWAP - SWAP R> 1 C-COLOUR @ G-RECT ;
: 4H ( dx dy -- )  2DUP 2H SWAP 2H ;
: C-SET ( x y r colour -- r )  C-COLOUR ! ROT C-X ! SWAP C-Y ! ;
COMPUTER-WORDLIST CURRENT !
: G-CIRCLE ( x y r colour -- )  C-SET ['] 8P ROUND ;
: G-DISC ( x y r colour -- )  C-SET ['] 4H ROUND ;

// ================================================================ colours
$70100400 CONSTANT PALETTE   // 256 colours, 32 bits each: alpha, red, green, blue
: PAL@ ( n -- argb )  255 AND 4 * PALETTE + W@ ;
: PAL! ( rgb n -- )  255 AND 4 * PALETTE + SWAP $FF000000 OR SWAP W! ;   // solid
: ALPHA! ( a n -- )  255 AND 4 * PALETTE + >R 24 LSHIFT R@ W@ $FFFFFF AND OR R> W! ;   // 0 transparent .. 255 solid
SYSTEM-WORDLIST CURRENT !
CREATE HUES   $FFFFFF , $FF0000 , $FF5500 , $FFAA00 , $FFFF00 , $AAFF00 , $55FF00 , $00FF00 ,
  $00FF80 , $00FFFF , $00AAFF , $0055FF , $0000FF , $8000FF , $FF00FF , $FF0080 ,
: SHADE ( c v -- c' )  DUP 10 > IF 10 - OVER 255 SWAP - * 7 / + ELSE * 10 / THEN ;   // brighter than 10: with white
COMPUTER-WORDLIST CURRENT !
: START-COLOUR ( n -- argb )   // $VH: brightness V, hue H (0 grey). $00 .. $0F: black, from transparent to solid
  255 AND 16 /MOD SWAP  ( v h )  OVER 0= IF NIP 17 * 24 LSHIFT EXIT THEN
  DUP 0= IF DROP $111111 * $FF000000 OR EXIT THEN  CELLS HUES + @ SWAP $FF000000  ( c v x )
  24 0 DO 2 PICK I RSHIFT 255 AND 2 PICK SHADE I LSHIFT OR 8 +LOOP NIP NIP ;
: START-PALETTE ( -- )  256 0 DO I START-COLOUR PALETTE I 4 * + W! LOOP ;   // all colours as after a reset
SYSTEM-WORDLIST CURRENT !
: APART ( c1 c2 shift -- n )  TUCK RSHIFT 255 AND -ROT RSHIFT 255 AND - DUP * ;
: NEAREST ( argb -- n )   // the solid colour of the palette that is least different
  0 1 62 LSHIFT  256 0 DO  ( c n least )
    I PAL@ DUP 24 RSHIFT 255 = IF
      3 PICK 2DUP 0 APART >R 2DUP 8 APART >R 16 APART R> + R> +
      2DUP > IF NIP NIP I SWAP ELSE DROP THEN
    ELSE DROP THEN
  LOOP DROP NIP ;
COMPUTER-WORDLIST CURRENT !
: >COLOUR ( argb -- colour )   // as the canvas has its pixels. No solid colour becomes 0, which is transparent
  TARGET S-FMT @ DUP 2 = IF DROP EXIT THEN  0= IF NEAREST EXIT THEN
  DUP 3 RSHIFT 31 AND OVER 5 RSHIFT $7E0 AND OR SWAP 8 RSHIFT $F800 AND OR 1 MAX ;
: RGB ( r g b -- colour )  255 AND SWAP 255 AND 8 LSHIFT OR SWAP 255 AND 16 LSHIFT OR $FF000000 OR >COLOUR ;
: BACKDROP ( rgb -- )  $14 VIDEO! ;   // behind everything, where no text is

// ================================================================ the graphics layer
SYSTEM-WORDLIST CURRENT !
VARIABLE G-ALPHA   255 G-ALPHA !
: G-CTRL ( -- )  G-SHOWN @ DUP IF S-FMT @ 3 + 2* 1+ THEN G-ALPHA @ 8 LSHIFT OR $80 VIDEO! ;
: WRAP ( n m -- n' )  >R S>D R> FM/MOD DROP ;
: PICTURE ( -- w h )  COLUMNS 8 *  ROWS COLUMNS 160 = IF 16 ELSE 8 THEN * ;
: SCREEN! ( fmt a s -- )  >R OVER PICTURE DROP SWAP ROW-BYTES ROT PICTURE ROT R> SURFACE! ;
COMPUTER-WORDLIST CURRENT !
: G-VIEW ( x y w h -- )  XY $98 VIDEO! XY $94 VIDEO! ;   // where on the screen the graphics are
: G-SCROLL ( x y -- )   // the surface's pixel that is at the top left; it goes round
  G-SHOWN @ DUP 0= ABORT" no graphics: G-MODE" >R R@ S-H @ WRAP SWAP R> S-W @ WRAP SWAP XY $90 VIDEO! ;
: LAYER-ALPHA ( n -- )  255 AND G-ALPHA ! G-CTRL ;   // of the whole layer
: DISPLAY ( s -- )   // the layer shows this surface, from the next picture on; at least 64 x 32
  DUP SURFACE-SIZE 32 < SWAP 64 < OR ABORT" DISPLAY: at least 64 x 32 pixels"
  DUP G-SHOWN !  DUP @ $84 VIDEO!  DUP S-STRIDE @ $88 VIDEO!  SURFACE-SIZE XY $8C VIDEO!  0 0 G-SCROLL  0 $9C VIDEO!  G-CTRL ;
: G-MODE ( bits -- )   // two empty screens as large as the picture; drawn is on the first, which is shown. 0: no graphics
  BLIT-WAIT  0 G-SHOWN ! 0 G-DRAWN ! 0 CANVAS !  DUP 0= IF DROP G-CTRL EXIT THEN
  BITS>FMT  DUP V-SCREENS SCREENS SCREEN!  V-SCREENS $400000 + SCREENS 72 + SCREEN!
  SCREENS 72 + G-DRAWN ! CLG  SCREENS G-DRAWN ! CLG  0 0 PICTURE G-VIEW  255 G-ALPHA !  SCREENS DISPLAY ;
: FLIP ( -- )   // shows the screen that was drawn, from the next picture on, and waits for that; what follows is drawn on the other one
  TARGET DROP BLIT-WAIT  G-DRAWN @ DUP G-SHOWN ! @ $84 VIDEO!  VSYNC  SCREENS DUP G-DRAWN @ = IF 72 + THEN G-DRAWN ! ;

// ================================================================ what each character shows: its layer
// 0 the text alone, 2 the graphics over the text, 3 the ink over the graphics (../display/video.md, "Composition")
SYSTEM-WORDLIST CURRENT !
: RELAYER ( n w -- w' )  $FFFFCFFF AND SWAP 3 AND 12 LSHIFT OR ;
: LAYER-ROW ( n row -- )  ROW-ADDR COLUMNS 0 DO 2DUP W@ RELAYER OVER W! 4 + LOOP 2DROP ;
COMPUTER-WORDLIST CURRENT !
: LAYER ( n -- )  COLOURS @ RELAYER COLOURS ! ;   // of what is written from now on
: LAYER-XY ( n col row -- )  2DUP ROWS U< SWAP COLUMNS U< AND 0= IF 2DROP DROP EXIT THEN  ROW-ADDR SWAP 4 * + TUCK W@ RELAYER SWAP W! ;
: LAYER-ROWS ( n row rows -- )  OVER + ROWS MIN SWAP 0 MAX OVER MIN ?DO DUP I LAYER-ROW LOOP DROP ;
: LAYER-ALL ( n -- )  0 ROWS LAYER-ROWS ;
SYSTEM-WORDLIST CURRENT !
: GRAPHIC-ROW ( row -- )  ROW-ADDR COLOURS @ $FFFF0F00 AND $2020 OR COLUMNS 0 DO 2DUP SWAP W! SWAP 4 + SWAP LOOP 2DROP ;   // spaces
COMPUTER-WORDLIST CURRENT !
: GRAPHIC ( -- )  ROWS 0 DO I GRAPHIC-ROW LOOP ;   // the whole screen shows graphics, no text
: T-WINDOW ( top rows -- )   // these rows are for text (TEXT-WINDOW), all others show graphics
  TEXT-WINDOW  ROWS 0 DO I TEXT-WINDOW@ OVER + WITHIN 0= IF I GRAPHIC-ROW THEN LOOP ;

// ================================================================ sprites: 128, sprite 0 in front
$10 CONSTANT S-HFLIP   $20 CONSTANT S-VFLIP   $40 CONSTANT S-X2   $80 CONSTANT S-X4   $100 CONSTANT S-Y2   $200 CONSTANT S-Y4   // for SPRITE-SET
SYSTEM-WORDLIST CURRENT !
: SPR ( n -- a )  127 AND 4 LSHIFT $70100800 + ;   // x and y, the pattern's address, the look, the pattern's stride
: LOOK ( n -- a )  SPR 8 + ;
: S16 ( u -- n )  48 LSHIFT 48 ARSHIFT ;
VARIABLE S-CTRL
: S-CTRL! ( x -- )  DUP S-CTRL ! $C0 VIDEO! ;
CREATE G-HITS 32 ALLOT   // with another sprite, with the background: a bit each
: G-HIT ( n a -- f )  SWAP 127 AND 32 /MOD 4 * ROT + W@ SWAP RSHIFT 1 AND 0<> ;
COMPUTER-WORDLIST CURRENT !
: SPRITE-XY ( x y n -- )  >R XY R> SPR W! ;
: SPRITE-XY@ ( n -- x y )  SPR W@ DUP S16 SWAP 16 RSHIFT S16 ;
: SPRITE-SET ( x n -- )  LOOK TUCK W@ OR SWAP W! ;   : SPRITE-CLEAR ( x n -- )  LOOK >R INVERT R@ W@ AND R> W! ;   // bits of its look
: SPRITE-ON ( n -- )  1 SWAP SPRITE-SET ;   : SPRITE-OFF ( n -- )  1 SWAP SPRITE-CLEAR ;
: SPRITE-ALPHA ( a n -- )  >R 24 LSHIFT R@ LOOK W@ $FFFFFF AND OR R> LOOK W! ;   // 255 solid
: SPRITE-COLOURS ( c n -- )  >R 255 AND 16 LSHIFT R@ LOOK W@ $FF00FFFF AND OR R> LOOK W! ;   // added to the numbers of an 8-bit pattern's colours
: SPRITE-PATTERN ( s n -- )   // a surface of 16 x 16, 32 x 32 or 64 x 64 pixels, 8 or 32 bits each
  >R DUP SURFACE-SIZE OVER = SWAP DUP 16 = OVER 32 = OR SWAP 64 = OR AND 0= ABORT" a sprite has 16 x 16, 32 x 32 or 64 x 64 pixels"
  DUP S-FMT @ 1 = ABORT" a sprite has 8 or 32 bits a pixel"
  DUP @ R@ SPR 4 + W!  DUP S-STRIDE @ R@ SPR 12 + W!  DUP S-W @ 5 RSHIFT 2* SWAP S-FMT @ 4 * OR  R@ LOOK W@ -15 AND OR R> LOOK W! ;
: SPRITE ( x y s n -- )   // sprite n shows surface s at x y: on, not flipped, not enlarged, solid
  DUP >R $FF000000 R@ LOOK W! SPRITE-PATTERN R@ SPRITE-XY R> SPRITE-ON  S-CTRL @ 1 OR S-CTRL! ;
: SPRITES-OFF ( -- )  128 0 DO 0 I LOOK W! LOOP  0 S-CTRL! ;
: SPRITES-HOLD ( -- )  S-CTRL @ 8 OR S-CTRL! ;   // the screen keeps the sprites as they are
: SPRITES-SHOW ( -- )  S-CTRL @ -9 AND S-CTRL! ;   // all changes since then, from the next picture on
: SPRITES-OVER? ( -- f )  $C4 VIDEO@ 1 AND 0<> ;   // since the last time a line had more sprites than can be shown
: COLLISIONS ( -- )  4 0 DO I 4 * DUP $D0 + VIDEO@ OVER G-HITS + W!  DUP $E0 + VIDEO@ SWAP G-HITS 16 + + W! LOOP ;   // what met since the last time, for HIT? and HIT-BACK?
: HIT? ( n -- f )  G-HITS G-HIT ;   // sprite n and another one
: HIT-BACK? ( n -- f )  G-HITS 16 + G-HIT ;   // sprite n and a pixel of the graphics or a character's ink

// ================================================================ the copper: registers and colours that change at a line
SYSTEM-WORDLIST CURRENT !
VARIABLE COP-HALF   VARIABLE COP#   VARIABLE COP-WHEN   // the list's half that is written, 0 or 512; its next entry; in which picture the last list ended
-1 COP-WHEN !
: COP, ( lo hi -- )
  COP# @ 511 > ABORT" the copper's list is full"  COP# @ COP-HALF @ + 8 * $70102000 + >R R@ 4 + W! R> W!  1 COP# +! ;
COMPUTER-WORDLIST CURRENT !
: COPPER ( -- )   // begins a new list; the old one runs on until COP-END
  COP-WHEN @ FRAMES @ = IF VSYNC THEN  512 COP-HALF @ - COP-HALF !  0 COP# ! ;
: COP-WAIT ( line -- )  0 SWAP 4095 AND $40000000 OR COP, ;   // until line n of the output is over
: COP-MOVE ( x off -- )  $3FFC AND COP, ;   // x into a register of the video unit
: COP-COLOUR ( rgb n -- )  255 AND 4 * $400 + SWAP $FF000000 OR SWAP COP-MOVE ;   // colour n of the palette
: COP-END ( -- )  0 $C0000000 COP,  COP-HALF @ $104 VIDEO!  1 $100 VIDEO!  FRAMES @ COP-WHEN ! ;   // the list runs in each picture from the next one on
: COP-OFF ( -- )  0 $100 VIDEO! ;
FORTH-WORDLIST CURRENT !
