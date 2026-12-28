// editor.fs: keys, the block editor EDIT, LIST+ (editor.md), after flo32's. In the image as text; COLD compiles it behind blocks.fs.

// ================================================================ keys
// The keyboard and a terminal send a key without a character as ESC and some more: ESC [ A is Up, ESC O P F1, ESC [ 15 ~ F5.
$100 CONSTANT K-UP       $101 CONSTANT K-DOWN     $102 CONSTANT K-RIGHT    $103 CONSTANT K-LEFT     $104 CONSTANT K-HOME
$105 CONSTANT K-END      $106 CONSTANT K-INSERT   $107 CONSTANT K-DELETE   $108 CONSTANT K-PRIOR    $109 CONSTANT K-NEXT
$111 CONSTANT K-F1       // Fn is K-F1 n + 1-

SYSTEM-WORDLIST CURRENT !
CREATE ESC-NUMBERS   // ESC [ n ~, n = 0 .. 24
  0 , K-HOME , K-INSERT , K-DELETE , K-END , K-PRIOR , K-NEXT , K-HOME , K-END , 0 , 0 , $111 , $112 , $113 , $114 , $115 , 0 ,
  $116 , $117 , $118 , $119 , $11A , 0 , $11B , $11C ,
CREATE ESC-LETTERS   // ESC [ c and ESC O c, c = 'A' .. 'S'
  K-UP , K-DOWN , K-RIGHT , K-LEFT , 0 , K-END , 0 , K-HOME , 0 , 0 , 0 , 0 , 0 , 0 , 0 , $111 , $112 , $113 , $114 ,
: NUMERAL? ( c -- f )  '0' - 10 U< ;
: ESC-MORE? ( -- f )  MILLIS @ BEGIN KEY? IF DROP -1 EXIT THEN PAUSE DUP 50 LATE? UNTIL DROP 0 ;   // another byte within 50 ms
: ESC-LETTER ( c -- x )  'A' - DUP 19 U< IF CELLS ESC-LETTERS + @ ELSE DROP 0 THEN ;
: ESC-NUMBER ( -- n c )  0 BEGIN KEY DUP NUMERAL? WHILE '0' - SWAP 10 * + REPEAT ;   // and the character behind it
: ESC-CSI ( -- x )   // behind ESC [
  ESC-NUMBER DUP ';' = IF DROP ESC-NUMBER NIP THEN   // (with Shift or Ctrl: the same key)
  DUP '~' = IF DROP DUP 25 U< IF CELLS ESC-NUMBERS + @ ELSE DROP 0 THEN ELSE NIP ESC-LETTER THEN ;
FORTH-WORDLIST CURRENT !
: EKEY ( -- x )   // the next key: a character, or K-UP ..; 0: an unknown one
  KEY DUP 27 <> IF EXIT THEN  ESC-MORE? 0= IF EXIT THEN  DROP KEY
  DUP '[' = IF DROP ESC-CSI EXIT THEN  DUP 'O' = IF DROP KEY ESC-LETTER THEN ;

// ================================================================ a source block and its shadow block
SYSTEM-WORDLIST CURRENT !
: SRC? ( u -- a | 0 )  BLOCK DUP W@ SRC-MAGIC <> IF DROP 0 THEN ;
: DOC? ( u -- f )   // u is the shadow block of u - 1: odd, without a shadow block, behind a source block
  DUP 1 AND 0= IF DROP 0 EXIT THEN  DUP SRC? DUP IF 40 + W@ THEN IF DROP 0 EXIT THEN  1- SRC? 0<> ;
: PARTNER ( u shadow -- u' | 0 )   // block u's shadow block, if its header says shadow; 0 there: an even block has u + 1
  ?DUP 0= IF DUP 1+ OVER 1 AND 0= AND THEN  TUCK = IF DROP 0 THEN ;
: SRC-LINE ( u l -- a )  SWAP BLOCK SRC-CHECK SWAP 72 * + 64 + ;
: .HEAD ( u -- )  '[' EMIT DUP 7 U.R ." ] " BLOCK SRC-CHECK 4 + 32 CLEAN ;
FORTH-WORDLIST CURRENT !
: LIST+ ( u -- )   // a source block and its shadow block side by side; u is one of them
  DUP DOC? IF DUP 1- SWAP ELSE DUP DUP BLOCK SRC-CHECK 40 + W@ PARTNER THEN  ( source shadow )
  DUP 0= IF -264 THROW THEN  OVER SCR !
  OVER .HEAD 33 SPACES ."  | " DUP .HEAD
  56 0 DO CR I 2 U.R SPACE OVER I SRC-LINE 72 CLEAN ."  | " DUP I SRC-LINE 72 CLEAN LOOP CR 2DROP ;

// ================================================================ the editor
VOCABULARY EDITOR
ALSO EDITOR DEFINITIONS
// It works on copies of two blocks: side 0 is the source block, side 1 its shadow block. F2 writes them.
CREATE ED-BUFS 8192 ALLOT
CREATE ED-BLKS 0 , 0 ,    // the blocks; 0: there is none
CREATE ED-CHGS 0 , 0 ,    // changed, and not written
CREATE ED-KINDS 0 , 0 ,   // 1: it was no source block, 2: damaged
VARIABLE ED-SIDE   // where the cursor is
VARIABLE ED-S      // the side that the words below mean; the same, but while the other one is drawn or written
VARIABLE ED-VIEW   // 0: one block in two halves, 1: both blocks
VARIABLE ED-TOP    // with both: the first line that shows
VARIABLE ED-COL   VARIABLE ED-ROW   VARIABLE ED-TCOL   // the cursor in the text and in the title
VARIABLE ED-TITLE?    // the keys go to the title
VARIABLE ED-INSERT?   VARIABLE ED-DONE?   VARIABLE ED-ARMED?   // F12 was pressed with something not written
VARIABLE ED-ALL?   VARIABLE ED-OLDROW   // what must be drawn: all, or the cursor's line and the one before
CREATE ED-MSG 0 , 0 ,

: ED-BUF ( -- a )  ED-S @ 12 LSHIFT ED-BUFS + ;
: ED-BLK ( -- a )  ED-S @ CELLS ED-BLKS + ;
: ED-CHANGED? ( -- a )  ED-S @ CELLS ED-CHGS + ;
: ED-KIND ( -- a )  ED-S @ CELLS ED-KINDS + ;
: ED-ON ( side xt -- )  ED-S @ >R SWAP ED-S ! EXECUTE R> ED-S ! ;
: ED-OTHER ( xt -- )  1 ED-S @ - SWAP ED-ON ;
: ED-GO-SIDE ( side -- )  DUP ED-S ! ED-SIDE !  ED-BLK @ SCR !  -1 ED-ALL? ! ;
: ED-SAY ( a n -- )  ED-MSG 2! ;   // until the next key
: ED-CHANGE ( -- )  -1 ED-CHANGED? ! ;
: ED-LINE ( l -- a )  72 * ED-BUF 64 + + ;
: ED-TITLE ( -- a )  ED-BUF 4 + ;

: ED-NEW ( u -- )  ED-BUF 64 ERASE  SRC-MAGIC ED-BUF W!  ED-TITLE 32 BL FILL  0 ED-LINE 4032 BL FILL
  ED-S @ OVER 1 AND OR IF DROP ELSE 1+ ED-BUF 40 + W! THEN ;
: ED-READ ( u -- )   // block u onto this side; an error changes nothing
  DUP 0= IF -259 THROW THEN  DUP BLOCK  DUP W@ DIR-MAGIC = IF -265 THROW THEN
  DUP W@ SRC-MAGIC = IF ED-BUF 4096 MOVE DAMAGED? 2 AND ELSE DROP DUP ED-NEW 1 THEN ED-KIND !
  ED-BLK ! 0 ED-CHANGED? ! ;
: ED-NONE ( -- )  0 ED-NEW 0 ED-BLK ! 0 ED-CHANGED? ! 0 ED-KIND ! ;
: ED-READ1 ( u -- )   // the shadow block, 0: none
  1 ED-S !  DUP 0= IF DROP ED-NONE EXIT THEN  ['] ED-READ CATCH IF DROP ED-NONE S" the shadow block cannot be read" ED-SAY THEN ;
: ED-PARTNER ( -- u | 0 )  ED-BLKS @ ED-BUFS 40 + W@ PARTNER ;
: ED-NOTE ( -- )  ED-KIND @ 1 = IF S" not a source block: F2 makes it one" ED-SAY THEN ;
: ED-OPEN ( u -- )   // u and its shadow block, or its source block; the cursor on u
  DUP DOC? DUP >R IF DUP 1- ELSE DUP THEN  0 ED-S ! ED-READ   ( u )
  R@ 0= IF DROP ED-PARTNER THEN ED-READ1  R> ED-BLK @ 0<> AND 1 AND ED-GO-SIDE
  0 ED-COL ! 0 ED-ROW ! 0 ED-TCOL ! 0 ED-TITLE? ! 0 ED-TOP !  ED-NOTE ;

: (ED-WRITE) ( -- )   // onto the card, and back with the new version
  ED-BLK @ BUFFER ED-BUF SWAP 4096 MOVE UPDATE FLUSH
  ED-BLK @ BLOCK DAMAGED? IF -34 THROW THEN  ED-BUF 4096 MOVE  0 ED-CHANGED? ! 0 ED-KIND ! ;
: ED-WRITE ( -- f )  ['] (ED-WRITE) CATCH 0= ;
: ED-SAVE ( -- )   // F2: this block, and the other one if it is changed
  ED-WRITE  1 ED-S @ - CELLS ED-CHGS + @ IF ['] ED-WRITE ED-OTHER AND THEN
  IF S" written" ELSE S" card error: not written" THEN ED-SAY  -1 ED-ALL? ! ;
: ED-ANY? ( -- f )  ED-CHGS 2@ OR ;
: ED-FOLLOW ( -- )   // side 1 shows the block that side 0's header says
  ED-PARTNER DUP ED-BLKS CELL+ @ = ED-CHGS CELL+ @ OR IF DROP EXIT THEN
  ED-READ1  ED-SIDE @ ED-BLK @ 0<> AND 1 AND ED-GO-SIDE ;
: ED-RESTORE ( -- )   // F3: this block as it is on the card
  ED-BLK @ ['] ED-READ CATCH IF DROP S" card error" ED-SAY EXIT THEN
  S" restored" ED-SAY  -1 ED-ALL? !  ED-S @ 0= IF ED-FOLLOW THEN ;
: ED-GO ( u -- )   // Page Up, Page Down: other blocks, the cursor on the same side
  ED-ANY? IF DROP S" changed: F2 writes, F3 restores" ED-SAY EXIT THEN
  DUP 1 < IF DROP S" no block before" ED-SAY EXIT THEN
  ED-SIDE @ >R ['] ED-OPEN CATCH IF DROP R> ED-GO-SIDE S" this block cannot be edited" ED-SAY EXIT THEN
  R> ED-BLKS CELL+ @ 0<> AND ED-GO-SIDE ;
: ED-FLIP ( -- )   // F10
  ED-BLKS CELL+ @ IF 1 ED-SIDE @ - ED-GO-SIDE ED-NOTE ELSE S" no shadow block: F11 sets one" ED-SAY THEN ;

// ================================================================ drawing: into the text memory, not to the serial port
VARIABLE ED-ATTR   VARIABLE ED-X   VARIABLE ED-A   // the colours; the column and the cell that come next
: ED-INK ( ink paper "name" -- )  CREATE 16 LSHIFT SWAP 24 LSHIFT OR $800 OR ,  DOES> @ ED-ATTR ! ;
$A6 0 ED-INK ED-NORMAL    0 $FB ED-INK ED-HEAD     0 $FF ED-INK ED-ALERT     $FC 0 ED-INK ED-RULE     $F2 0 ED-INK ED-NUM    0 $F4 ED-INK ED-MARK
$DB 0 ED-INK ED-FRAME     $F9 $30 ED-INK ED-STAT   $F4 $30 ED-INK ED-BRIGHT  $A6 $30 ED-INK ED-INPUT  $FF 0 ED-INK ED-KEYNUM  0 $FC ED-INK ED-KEYNAME
: ED-AT ( col row -- )  ROW-ADDR OVER 4 * + ED-A ! ED-X ! ;
: ED-EMIT ( c -- )  255 AND BL MAX ED-ATTR @ OR  ED-X @ 160 < IF ED-A @ W! 4 ED-A +! ELSE DROP THEN  1 ED-X +! ;
CODE ED-CELLS ( a n colours cell -- )   // n characters into the cells from there on
  R1 T MOVR, DROP, R2 T MOVR, DROP, R0 T MOVR, DROP, R3 T MOVR, DROP,
  BEGIN, R0 0 CMPI2, GT WHILE,
    R4 R3 LDRB, R4 BL CMPI2, LO IF, R4 BL MOVI2, THEN,  R4 R2 OR2, R4 R1 STRW,  R3 INCR, R1 4 ADDI2, R0 DECR,
  REPEAT, RET, END-CODE
: ED-TYPE ( a n -- )  160 ED-X @ - MIN 0 MAX  DUP ED-X +!  SWAP OVER ED-ATTR @ ED-A @ ED-CELLS  4 * ED-A +! ;
CREATE ED-BLANKS 160 ALLOT   ED-BLANKS 160 BL FILL
: ED-TO ( col -- )  ED-BLANKS SWAP ED-X @ - 0 MAX ED-TYPE ;   // spaces up to a column
: ED-.R ( u w -- )  >R 0 <# #S #> R> OVER - ED-X @ + ED-TO ED-TYPE ;
: ED-.0R ( u w -- )  >R 0 <# R> 0 ?DO # LOOP #> ED-TYPE ;
: ED-STAMP ( secs -- )
  86400 /MOD DAYS>DATE 4 ED-.0R '-' ED-EMIT 2 ED-.0R '-' ED-EMIT 2 ED-.0R BL ED-EMIT  60 / 60 /MOD 2 ED-.0R ':' ED-EMIT 2 ED-.0R ;

// row 0: the block, its title, the next block. row 1: a ruler. rows 2 .. 42: the text. row 43: the status. row 44: the function keys
8 7 + 8 + CONSTANT ED-TITLE-AT
: ED-LEFT ( -- col )  ED-S @ ED-VIEW @ * 80 * ;   // where this side begins
: ED-HEADER ( -- )
  ED-LEFT 0 ED-AT ED-HEAD
  ED-BLK @ 0= IF S"  no shadow block" ED-TYPE ED-LEFT 80 + ED-TO EXIT THEN
  ED-S @ IF S"  SHADOW " ELSE S"  BLOCK  " THEN ED-TYPE ED-BLK @ 7 ED-.R S"   TITLE " ED-TYPE
  ED-NORMAL ED-TITLE 32 ED-TYPE ED-HEAD S"   NEXT " ED-TYPE ED-BUF 36 + W@ 7 ED-.R BL ED-EMIT
  ED-CHANGED? @ ED-KIND @ OR IF ED-ALERT
    ED-CHANGED? @ IF S"  CHANGED " ELSE ED-KIND @ 1 = IF S"   NEW    " ELSE S"  DAMAGED " THEN THEN ED-TYPE ED-HEAD THEN
  ED-LEFT 80 + ED-TO ;
CREATE ED-DIGITS 72 ALLOT   // ....+....1 ..
:NONAME 72 0 DO I 1+ DUP 10 MOD 0= IF 10 / '0' + ELSE 5 MOD IF '.' ELSE '+' THEN THEN ED-DIGITS I + C! LOOP ; EXECUTE
: ED-RULER ( col f -- )   // f: the cursor is below it
  SWAP DUP 1 ED-AT ED-RULE DUP 4 + ED-TO ED-DIGITS 72 ED-TYPE DUP 80 + ED-TO
  SWAP ED-TITLE? @ 0= AND IF 4 + ED-COL @ + 1 ED-AT ED-MARK ED-DIGITS ED-COL @ + 1 ED-TYPE ELSE DROP THEN ;
: ED-PLACE ( l -- col row -1 | 0 )   // where line l of this side is
  ED-VIEW @ IF ED-TOP @ - DUP 41 U< IF ED-LEFT SWAP 2 + -1 ELSE DROP 0 THEN ELSE 28 /MOD 80 * SWAP 2 + -1 THEN ;
: ED-DRAW-LINE ( l -- )
  DUP ED-PLACE 0= IF DROP EXIT THEN  OVER >R ED-AT
  DUP ED-ROW @ = ED-TITLE? @ 0= AND IF ED-MARK ELSE ED-NUM THEN DUP 2 ED-.R
  ED-FRAME S"  |" ED-TYPE ED-NORMAL ED-LINE 72 ED-TYPE ED-FRAME '|' ED-EMIT R> 80 + ED-TO ;
: ED-LINES ( l -- )  DUP ED-DRAW-LINE ED-VIEW @ IF ['] ED-DRAW-LINE ED-OTHER ELSE DROP THEN ;   // on the sides that show
: ED-TYPE-NAME ( n -- a n )
  DUP 0= IF DROP S" block" EXIT THEN  DUP 1 = IF DROP S" part " EXIT THEN  DUP 2 = IF DROP S" app  " EXIT THEN  4 = IF S" doc  " ELSE S" ?    " THEN ;
: ED-LANG-NAME ( n -- a n )  DUP 0= IF DROP S" forth " EXIT THEN  1 = IF S" scheme" ELSE S" ?     " THEN ;
: ED-STATUS ( -- )
  0 43 ED-AT ED-STAT ED-INSERT? @ IF S"  INS" ELSE S"  OVR" THEN ED-TYPE
  ED-ROW @ 5 ED-.R ':' ED-EMIT ED-COL @ 2 ED-.0R  S"   v" ED-TYPE ED-BUF 44 + W@ 4 ED-.R
  S"   " ED-TYPE ED-BUF 56 + C@ ED-TYPE-NAME ED-TYPE BL ED-EMIT ED-BUF 57 + C@ ED-LANG-NAME ED-TYPE
  ED-S @ IF S"   source " ED-TYPE ED-BLKS @ ELSE S"   shadow " ED-TYPE ED-BLKS CELL+ @ THEN 7 ED-.R
  S"   " ED-TYPE ED-BUF 44 + W@ IF ED-BUF 52 + W@ ED-STAMP ELSE S" never written" ED-TYPE THEN
  80 ED-TO ED-BRIGHT ED-MSG 2@ ED-TYPE 160 ED-TO ;
CREATE ED-KEY-COLS 13 CELLS ALLOT   // where they begin, for the mouse
: ED-FKEY ( a n u -- )  ED-X @ OVER 1- CELLS ED-KEY-COLS + !  ED-KEYNUM 'F' ED-EMIT 0 ED-.R ED-KEYNAME BL ED-EMIT ED-TYPE BL ED-EMIT ED-RULE BL ED-EMIT ;
: ED-FKEYS ( -- )
  0 44 ED-AT S" Title" 1 ED-FKEY S" Save" 2 ED-FKEY S" Restore" 3 ED-FKEY S" Next" 4 ED-FKEY S" +Line" 5 ED-FKEY S" -Line" 6 ED-FKEY
  S" Type" 7 ED-FKEY ED-VIEW @ IF S" Alone" ELSE S" Both" THEN 8 ED-FKEY S" Lang" 9 ED-FKEY
  ED-S @ IF S" Source" ELSE S" Shadow" THEN 10 ED-FKEY S" Set" 11 ED-FKEY S" Exit" 12 ED-FKEY  ED-X @ ED-KEY-COLS 96 + !  ED-KEYNUM S" PgUp PgDn" ED-TYPE  160 ED-TO ;
: ED-SCROLL ( -- )   // the cursor's line must show
  ED-VIEW @ 0= IF EXIT THEN  ED-TOP @ ED-ROW @ 2DUP MIN SWAP 40 - MAX  DUP ED-TOP @ <> IF -1 ED-ALL? ! THEN ED-TOP ! DROP ;
: ED-BLANK-ROWS ( -- )  43 30 DO 0 I ED-AT ED-NORMAL 160 ED-TO LOOP ;
: ED-DRAW ( -- )
  ED-SCROLL ED-HEADER
  ED-VIEW @ IF ['] ED-HEADER ED-OTHER  0 ED-S @ 0= ED-RULER  80 ED-S @ 0<> ED-RULER
  ELSE 80 0 ED-AT ED-HEAD 160 ED-TO  0 ED-ROW @ 28 < ED-RULER  80 ED-ROW @ 27 > ED-RULER THEN
  ED-ALL? @ IF
    ED-VIEW @ 0= IF ED-BLANK-ROWS THEN  56 0 DO I ED-LINES LOOP  ED-FKEYS  0 ED-ALL? !
  ELSE ED-OLDROW @ ED-LINES ED-ROW @ ED-LINES THEN
  ED-ROW @ ED-OLDROW !  ED-STATUS ;
: ED-CURSOR-XY ( -- col row )
  ED-TITLE? @ IF ED-LEFT ED-TITLE-AT + ED-TCOL @ + 0 ELSE ED-ROW @ ED-PLACE DROP SWAP 4 + ED-COL @ + SWAP THEN ;

// ================================================================ editing
: ED-LAST ( a n -- u )  BEGIN DUP WHILE 2DUP 1- + C@ BL > IF NIP EXIT THEN 1- REPEAT NIP ;   // behind the last character that is no space
: ED-HERE ( -- a )  ED-ROW @ ED-LINE ED-COL @ + ;
: ED-COL! ( n -- )  0 MAX 71 MIN ED-COL ! ;
: ED-TCOL! ( n -- )  0 MAX 31 MIN ED-TCOL ! ;
: ED-PUT ( c -- )
  ED-INSERT? @ IF
    ED-ROW @ ED-LINE 71 + C@ BL <> IF DROP S" the line is full" ED-SAY EXIT THEN  ED-HERE DUP 1+ 71 ED-COL @ - MOVE THEN
  ED-HERE C!  ED-COL @ 1+ ED-COL!  ED-CHANGE ;
: ED-DEL ( -- )  ED-HERE DUP 1+ SWAP 71 ED-COL @ - MOVE  BL ED-ROW @ ED-LINE 71 + C!  ED-CHANGE ;
: ED-BS ( -- )  ED-COL @ 0= IF EXIT THEN  -1 ED-COL +!  ED-INSERT? @ IF ED-DEL ELSE BL ED-HERE C! ED-CHANGE THEN ;
: ED-INS-LINE ( -- )   // F5
  55 ED-LINE 72 ED-LAST IF S" the last line is not blank" ED-SAY EXIT THEN
  ED-ROW @ ED-LINE DUP 72 + 55 ED-ROW @ - 72 * MOVE  ED-ROW @ ED-LINE 72 BL FILL  ED-CHANGE -1 ED-ALL? ! ;
: ED-DEL-LINE ( -- )   // F6
  ED-ROW @ ED-LINE DUP 72 + SWAP 55 ED-ROW @ - 72 * MOVE  55 ED-LINE 72 BL FILL  ED-CHANGE -1 ED-ALL? ! ;
: ED-ASK ( a n u0 -- u -1 | 0 )   // a number, typed in the status row; it begins as u0, and the first digit replaces that
  -1 2SWAP   ( u fresh a n )
  BEGIN
    80 43 ED-AT ED-BRIGHT 2DUP ED-TYPE ED-INPUT 3 PICK 0 ED-.R  ED-X @ 160 ED-TO 43 AT-XY  EKEY
    DUP 13 = IF DROP 2DROP DROP -1 EXIT THEN
    DUP 27 = IF DROP 2DROP 2DROP 0 EXIT THEN
    DUP 8 = OVER 127 = OR IF DROP 2SWAP DROP 10 / 0 2SWAP ELSE
    DUP NUMERAL? IF '0' - >R 2SWAP IF DROP 0 THEN DUP 100000000 < IF 10 * R> + ELSE RDROP THEN 0 2SWAP ELSE DROP THEN THEN
  AGAIN ;
: ED-ASK ( a n u0 -- u -1 | 0 )  ED-ASK 0 MOUSE-CLICK? DROP ;   // (what was clicked meanwhile does not count)
: ED-NEXT ( -- )   // F4
  S" next block (0: none): " ED-BUF 36 + W@ ED-ASK IF DUP ED-BUF 36 + W@ <> IF ED-BUF 36 + W! ED-CHANGE ELSE DROP THEN THEN ;
: ED-SHADOW ( -- )   // F11: the source block's shadow block, from both sides
  ED-CHGS CELL+ @ IF S" the shadow block is changed: write or restore it first" ED-SAY EXIT THEN
  S" shadow block (0: none): " ED-PARTNER ED-ASK 0= IF EXIT THEN
  DUP ED-BLKS @ = IF DROP S" this is the block itself" ED-SAY EXIT THEN
  DUP ED-BUFS 40 + W@ = IF DROP ELSE ED-BUFS 40 + W! -1 ED-CHGS ! THEN  ED-FOLLOW ;
: ED-NEXT-TYPE ( -- )  ED-BUF 56 + DUP C@ 1+ DUP 3 = IF 1+ THEN DUP 4 > IF DROP 0 THEN SWAP C!  ED-CHANGE ;   // F7: 0, 1, 2, 4; 3 is a directory's
: ED-NEXT-LANG ( -- )  ED-BUF 57 + DUP C@ 0= 1 AND SWAP C!  ED-CHANGE ;   // F9
: ED-EXIT ( -- )   // F12
  ED-ANY? ED-ARMED? @ 0= AND IF -1 ED-ARMED? ! S" not written: F12 again to exit" ED-SAY ELSE -1 ED-DONE? ! THEN ;
: ED-TO-TITLE ( -- )  ED-TITLE? @ 0= ED-TITLE? ! ;   // F1, and back
: ED-UP ( -- )  ED-ROW @ IF -1 ED-ROW +! ELSE ED-TO-TITLE THEN ;
: ED-DOWN ( -- )  ED-ROW @ 1+ 55 MIN ED-ROW ! ;
: ED-T-DEL ( -- )  ED-TITLE ED-TCOL @ + DUP 1+ SWAP 31 ED-TCOL @ - MOVE  BL ED-TITLE 31 + C!  ED-CHANGE ;
: ED-T-BS ( -- )  ED-TCOL @ IF -1 ED-TCOL +! ED-T-DEL THEN ;

: DO: ( x "name" -- )  , ' , ;   // a line of a table: a key and what it does
: ED-BOTH ( -- )  ED-VIEW @ 0= 1 AND ED-VIEW !  -1 ED-ALL? ! ;   // F8, and back
: ED-PRIOR ( -- )  ED-BLKS @ 2 - ED-GO ;   : ED-AFTER ( -- )  ED-BLKS @ 2 + ED-GO ;   // Page Up, Page Down
: ED-OVER ( -- )  ED-INSERT? @ 0= ED-INSERT? ! ;
CREATE ED-KEYS
  $111 DO: ED-TO-TITLE   $112 DO: ED-SAVE       $113 DO: ED-RESTORE   $114 DO: ED-NEXT   $115 DO: ED-INS-LINE   $116 DO: ED-DEL-LINE
  $117 DO: ED-NEXT-TYPE  $119 DO: ED-NEXT-LANG  $11A DO: ED-FLIP      $11B DO: ED-SHADOW   $11C DO: ED-EXIT
  $118 DO: ED-BOTH   K-PRIOR DO: ED-PRIOR   K-NEXT DO: ED-AFTER   K-INSERT DO: ED-OVER   0 ,
: ED-LEFTWARD ( -- )  ED-COL @ 1- ED-COL! ;   : ED-RIGHTWARD ( -- )  ED-COL @ 1+ ED-COL! ;   : ED-START ( -- )  0 ED-COL ! ;
: ED-END ( -- )  ED-ROW @ ED-LINE 72 ED-LAST ED-COL! ;   : ED-ENTER ( -- )  ED-START ED-DOWN ;   : ED-TAB ( -- )  ED-COL @ 8 + -8 AND ED-COL! ;
CREATE ED-TEXT-KEYS
  K-UP DO: ED-UP   K-DOWN DO: ED-DOWN   K-LEFT DO: ED-LEFTWARD   K-RIGHT DO: ED-RIGHTWARD   K-HOME DO: ED-START   K-END DO: ED-END
  K-DELETE DO: ED-DEL   8 DO: ED-BS   127 DO: ED-BS   13 DO: ED-ENTER   9 DO: ED-TAB   0 ,
: ED-T-LEFT ( -- )  ED-TCOL @ 1- ED-TCOL! ;   : ED-T-RIGHT ( -- )  ED-TCOL @ 1+ ED-TCOL! ;   : ED-T-START ( -- )  0 ED-TCOL ! ;
: ED-T-END ( -- )  ED-TITLE 32 ED-LAST ED-TCOL! ;
CREATE ED-TITLE-KEYS
  K-LEFT DO: ED-T-LEFT   K-RIGHT DO: ED-T-RIGHT   K-HOME DO: ED-T-START   K-END DO: ED-T-END   K-DOWN DO: ED-TO-TITLE   13 DO: ED-TO-TITLE
  K-DELETE DO: ED-T-DEL   8 DO: ED-T-BS   127 DO: ED-T-BS   0 ,
: ED-DO? ( x table -- x 0 | -1 )
  BEGIN DUP @ WHILE 2DUP @ = IF NIP CELL+ @ EXECUTE -1 EXIT THEN 2 CELLS + REPEAT DROP 0 ;
: ED-KEY ( x -- )
  0 0 ED-SAY  DUP $11C <> IF 0 ED-ARMED? ! THEN
  ED-KEYS ED-DO? IF EXIT THEN
  ED-TITLE? @ IF ED-TITLE-KEYS ELSE ED-TEXT-KEYS THEN ED-DO? IF EXIT THEN
  DUP 32 127 WITHIN OVER 160 256 WITHIN OR 0= IF DROP EXIT THEN
  ED-TITLE? @ IF ED-TITLE ED-TCOL @ + C! ED-T-RIGHT ED-CHANGE ELSE ED-PUT THEN ;

// ================================================================ the mouse: a click of the left button puts the cursor there, or is a key of the
// last row; the wheel moves the cursor by 3 lines
VARIABLE ED-WHEEL   // MOUSE-WHEEL as it was seen
: ED-CLICK-SIDE ( col -- f )   // to the side at this column; 0: there is none
  ED-VIEW @ 0= IF DROP -1 EXIT THEN
  80 / DUP CELLS ED-BLKS + @ 0= IF DROP 0 EXIT THEN  DUP ED-S @ <> IF ED-GO-SIDE ELSE DROP THEN -1 ;
: ED-CLICK-TITLE ( col -- )
  ED-VIEW @ 0= OVER 79 > AND IF DROP EXIT THEN  DUP ED-CLICK-SIDE 0= IF DROP EXIT THEN
  ED-LEFT - ED-TITLE-AT - ED-TCOL!  -1 ED-TITLE? ! ;
: ED-CLICK-TEXT ( col row -- )
  2 -  OVER ED-CLICK-SIDE 0= IF 2DROP EXIT THEN
  ED-VIEW @ IF ED-TOP @ + ELSE DUP 27 > IF 2DROP EXIT THEN OVER 80 / 28 * + THEN  ED-ROW !
  80 MOD 4 - ED-COL!  0 ED-TITLE? ! ;
: ED-CLICK-KEY ( col -- )
  DUP ED-KEY-COLS 96 + @ - DUP 0< 0= IF
    NIP DUP 5 < IF DROP K-PRIOR ELSE 9 < IF K-NEXT ELSE EXIT THEN THEN ED-KEY EXIT THEN DROP
  0 12 0 DO OVER I CELLS ED-KEY-COLS + @ < 0= IF DROP I THEN LOOP NIP K-F1 + ED-KEY ;
: ED-CLICK ( col row -- )
  DUP 44 = IF DROP ED-CLICK-KEY EXIT THEN  0 0 ED-SAY 0 ED-ARMED? !
  DUP 0= IF DROP ED-CLICK-TITLE EXIT THEN  DUP 2 43 WITHIN IF ED-CLICK-TEXT ELSE 2DROP THEN ;
: ED-ROLL ( n -- )  -3 * ED-ROW @ + 0 MAX 55 MIN ED-ROW !  0 ED-TITLE? !  0 0 ED-SAY ;   // the wheel, n steps
: ED-EVENT ( -- )   // the next key, click or step of the wheel
  BEGIN
    KEY? IF EKEY ED-KEY EXIT THEN
    0 MOUSE-CLICK? IF CLICK-CELL ED-CLICK EXIT THEN
    MOUSE-WHEEL @ DUP ED-WHEEL @ - ?DUP IF SWAP ED-WHEEL ! ED-ROLL EXIT THEN DROP
    PAUSE
  AGAIN ;
CREATE ED-MOUSE-WAS 7 CELLS ALLOT   // MOUSE-VARS, MOUSE-HOT, S-CTRL, sprite 0, MOUSE-IMAGE
: ED-MOUSE-ON ( -- )   // an arrow where the mouse was; if it was not followed, in the middle
  MOUSE-VARS @ ED-MOUSE-WAS !  MOUSE-HOT ED-MOUSE-WAS CELL+ 16 MOVE  S-CTRL @ ED-MOUSE-WAS 24 + !  MOUSE-IMAGE @ ED-MOUSE-WAS 48 + !
  4 0 DO I 4 * 0 SPR + W@ I 4 * ED-MOUSE-WAS 32 + + W! LOOP
  MOUSE-VARS @ IF ARROW 0 0 MOUSE-POINTER ELSE MOUSE-ON THEN  0 MOUSE-CLICK? DROP  MOUSE-WHEEL @ ED-WHEEL ! ;
: ED-MOUSE-OFF ( -- )   // all of it as it was
  ED-MOUSE-WAS @ DUP IF MOUSE-VARS ! ELSE DROP MOUSE-OFF THEN  ED-MOUSE-WAS CELL+ MOUSE-HOT 16 MOVE
  4 0 DO I 4 * ED-MOUSE-WAS 32 + + W@ I 4 * 0 SPR + W! LOOP  ED-MOUSE-WAS 24 + @ S-CTRL!  ED-MOUSE-WAS 48 + @ MOUSE-IMAGE ! ;

// ================================================================ the screen, as it was before
CREATE ED-SCREEN 28800 ALLOT
CREATE ED-WAS 7 CELLS ALLOT   // the text window, the cursor, the columns, the colours, the rows
: ED-SCREEN-ROW ( i -- a1 a2 n )  DUP ROW-ADDR SWAP COLUMNS 4 * TUCK * ED-SCREEN + SWAP ;
: ED-KEEP ( -- )
  TEXT-WINDOW@ ED-WAS 2!  COL @ ROW @ ED-WAS 16 + 2!  COLUMNS ED-WAS 32 + !  ROWS ED-WAS 48 + !  COLOURS @ ED-WAS 40 + !
  ROWS 0 DO I ED-SCREEN-ROW MOVE LOOP  160-COLUMNS $A6000800 COLOURS ! 0 ROWS TEXT-WINDOW  ED-MOUSE-ON ;
: ED-GIVE-BACK ( -- )
  ED-MOUSE-OFF
  ED-WAS 32 + @ 80 = IF ED-WAS 48 + @ 60 = IF 60-ROWS ELSE 80-COLUMNS THEN THEN  ED-WAS 40 + @ COLOURS !  ED-WAS 2@ TEXT-WINDOW
  ROWS 0 DO I ED-SCREEN-ROW >R SWAP R> MOVE LOOP  ED-WAS 16 + 2@ AT-XY ;
: ED-STEP ( -- )  ED-DRAW ED-CURSOR-XY AT-XY ED-EVENT ;
: ED-LOOP ( -- )  0 ED-DONE? ! 0 ED-ARMED? ! -1 ED-INSERT? !  BEGIN ED-STEP ED-DONE? @ UNTIL ;

FORTH-WORDLIST SET-CURRENT
: EDIT ( u -- )   // block u and its shadow block, on the whole screen (editor.md)
  0 0 ED-SAY ED-OPEN  BASE @ >R DECIMAL  ED-KEEP ['] ED-LOOP CATCH ED-GIVE-BACK  R> BASE ! THROW ;
PREVIOUS
