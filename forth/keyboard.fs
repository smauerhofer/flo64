// keyboard.fs: characters from the reports of the USB keyboard (../keyboard/keyboard.md), into the input queue (forth.md, "The screen and the
// keyboard, as they are built"). The interrupt only keeps the reports (forth.s); the task KEYBOARD does the rest.

SYSTEM-WORDLIST CURRENT !
: CHARS, ( a n -- )  0 DO COUNT C, LOOP DROP ;
// the characters of the USB codes 0 .. 56, without Shift, then with it; 0: none. The US layout; another one: other bytes here
CREATE KEYMAP
  0 C, 0 C, 0 C, 0 C, S" abcdefghijklmnopqrstuvwxyz1234567890" CHARS, 13 C, 27 C, 8 C, 9 C, 32 C, S" -=[]\#;'`,./" CHARS,
  0 C, 0 C, 0 C, 0 C, S" ABCDEFGHIJKLMNOPQRSTUVWXYZ!@#$%^&*()" CHARS, 13 C, 27 C, 8 C, 9 C, 32 C, S" _+{}|~:" CHARS, 34 C, S" ~<>?" CHARS,
// the codes $3A .. $52: what a terminal sends behind ESC, 4 bytes each; F1 .. F12
: KEYS, ( a n -- )  4 OVER - >R CHARS, R> 0 ?DO 0 C, LOOP ;
CREATE KEY-CODES
  S" OP" KEYS, S" OQ" KEYS, S" OR" KEYS, S" OS" KEYS, S" [15~" KEYS, S" [17~" KEYS, S" [18~" KEYS, S" [19~" KEYS,
  S" [20~" KEYS, S" [21~" KEYS, S" [23~" KEYS, S" [24~" KEYS,
  0 C, 0 C, 0 C, 0 C, 0 C, 0 C, 0 C, 0 C, 0 C, 0 C, 0 C, 0 C,                    // Print Screen, Scroll Lock, Pause
  S" [2~" KEYS, S" [H" KEYS, S" [5~" KEYS, S" [3~" KEYS, S" [F" KEYS, S" [6~" KEYS,   // Insert, Home, Page Up, Delete, End, Page Down
  S" [C" KEYS, S" [D" KEYS, S" [B" KEYS, S" [A" KEYS,                                // right, left, down, up
// the keypad, $54 .. $63: its characters; and $59 .. $63 without Num Lock: the code of the same key elsewhere
CREATE KEYPAD   S" /*-+" CHARS, 13 C, S" 1234567890." CHARS,
CREATE KEYPAD2  $4D C, $51 C, $4E C, $50 C, 0 C, $4F C, $4A C, $52 C, $4B C, $49 C, $4C C,
HERE 7 + -8 AND DP !

$70006000 CONSTANT KBD
VARIABLE LOCKS       // bit 0 Num Lock, 1 Caps Lock, 2 Scroll Lock, as the LEDs
VARIABLE LAST-KEYS   // the report before
VARIABLE HELD        // the key that repeats, 0: none
VARIABLE DUE         // when, in MILLIS

: SHIFTED? ( -- f )  LAST-KEYS @ $22 AND 0<> ;
: CTRL ( c -- c' )  LAST-KEYS @ $11 AND IF $1F AND THEN ;
: LOCKED? ( n -- f )  LOCKS @ AND 0<> ;
: LOCK ( n -- )  LOCKS @ XOR DUP LOCKS ! KBD $18 + W! ;
: PRESS-CODE ( u -- )   // $3A .. $52
  DUP $3A < IF DROP EXIT THEN
  $3A - 4 * KEY-CODES + DUP C@ 0= IF DROP EXIT THEN
  27 KEY-IN  4 0 DO COUNT ?DUP IF KEY-IN THEN LOOP DROP ;
: PRESS-CHAR ( u -- )   // 4 .. $38
  DUP KEYMAP + SHIFTED? IF 57 + THEN C@  ( u c )
  SWAP $1E < 2 LOCKED? AND IF $20 XOR THEN CTRL KEY-IN ;
: PRESS-PAD ( u -- )   // $54 .. $63
  DUP $59 < 1 LOCKED? SHIFTED? XOR OR IF $54 - KEYPAD + C@ KEY-IN ELSE $59 - KEYPAD2 + C@ PRESS-CODE THEN ;
: PRESS ( u -- )
  DUP $39 = IF DROP 2 LOCK EXIT THEN  DUP $47 = IF DROP 4 LOCK EXIT THEN  DUP $53 = IF DROP 1 LOCK EXIT THEN
  DUP $39 < IF PRESS-CHAR EXIT THEN  DUP $53 < IF PRESS-CODE EXIT THEN  DUP $64 < IF PRESS-PAD EXIT THEN
  $64 = IF SHIFTED? IF 124 ELSE 92 THEN CTRL KEY-IN THEN ;   // the key beside the left Shift: \ |

COMPUTER-WORDLIST CURRENT !
VARIABLE KEY-DELAY   500 KEY-DELAY !   // a key that is held down repeats after so many milliseconds, 0: never;
VARIABLE KEY-RATE     33 KEY-RATE !    // then every so many
SYSTEM-WORDLIST CURRENT !

: PRESSED? ( u x -- f )   // is key u down in report x?
  16 RSHIFT BEGIN DUP WHILE 2DUP 255 AND = IF 2DROP -1 EXIT THEN 8 RSHIFT REPEAT NIP ;
: LOCK-KEY? ( u -- f )  DUP $39 = OVER $47 = OR SWAP $53 = OR ;
: NEW-KEY ( u -- )
  DUP PRESS  DUP LOCK-KEY? KEY-DELAY @ 0= OR IF DROP EXIT THEN
  HELD ! KEY-DELAY @ MILLIS @ + DUE !  $10 KBD $10 + W! ;   // GONE is cleared: from here on it means this key
: REPORT ( x -- )
  DUP 16 RSHIFT 255 AND 1 = IF DROP EXIT THEN   // too many keys: the report does not say which
  HELD @ OVER PRESSED? 0= IF 0 HELD ! THEN
  LAST-KEYS @ OVER LAST-KEYS !  SWAP 16 RSHIFT  ( before keys )
  BEGIN DUP WHILE
    DUP 255 AND DUP 3 > IF DUP 3 PICK PRESSED? 0= IF DUP NEW-KEY THEN THEN DROP
    8 RSHIFT
  REPEAT 2DROP ;
: REPEATED ( -- )   // only while the input queue is empty, so that a slow program finds no pile of them
  KBD $10 + W@ $10 AND IF 0 HELD ! EXIT THEN   // GONE: the keyboard was pulled out with the key down
  IN-HEAD @ IN-TAIL @ = IF HELD @ PRESS THEN  KEY-RATE @ 1 MAX MILLIS @ + DUE ! ;
: NEXT-REPORT ( -- x -1 | 0 )   // asleep until there is one; 0: the held key's time has come
  BEGIN
    KB-TAIL @ DUP KB-HEAD @ <> IF DUP 8 * $3BF04000 + @ SWAP 1+ 63 AND KB-TAIL ! -1 EXIT THEN DROP
    HELD @ IF DUE @ MILLIS @ - 0 MAX DUP 0= IF EXIT THEN ELSE 0 THEN
    0 STATUS !  MS-LEFT !  KB-TAIL @ KB-HEAD @ = IF PAUSE THEN  1 STATUS !
  AGAIN ;
TASK KEYBOARD
: KEYBOARD-ON ( -- )   // also after it was stopped by an error
  KEYBOARD ACTIVATE  UP@ 'KEYBOARD !  BEGIN NEXT-REPORT IF REPORT ELSE REPEATED THEN AGAIN ;
KEYBOARD-ON
FORTH-WORDLIST CURRENT !
