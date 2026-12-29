// inettest.fs: tests of inet.fs, an image of its own, behind the frames that test.py makes. As in nettest.fs the computer hears itself. The
// other one of the first connections is a row of such frames; later both ends are here, and every fifth segment is lost.

: TRY ( a n -- ior )  ['] EVALUATE CATCH DUP IF NIP NIP THEN ;
: BYTES ( a -- a' n )  DUP CELL+ SWAP @ ;
CREATE HERE1 20000 ALLOT   CREATE HERE2 20000 ALLOT   : FILLED ( -- )  20000 0 DO I 7 * I 8 RSHIFT + HERE1 I + C! LOOP ;   FILLED
: SAME? ( n -- f )  0 DO HERE1 I + C@ HERE2 I + C@ <> IF I . UNLOOP 0 EXIT THEN LOOP -1 ;
: IS? ( n a n' -- f )  2 PICK OVER = IF 0 DO HERE2 I + C@ OVER I + C@ <> IF 2DROP UNLOOP 0 EXIT THEN LOOP 2DROP -1 ELSE 2DROP DROP 0 THEN ;
: EQUAL? ( a b n -- f )  0 DO 2DUP I + C@ SWAP I + C@ <> IF 2DROP UNLOOP 0 EXIT THEN LOOP 2DROP -1 ;
ALSO SYSTEM
$021122334455 MY-MAC !   10 0 0 7 IP  255 255 255 0 IP  10 0 0 1 IP  MY-IP!
: ME ( -- ip )  MY-IP @ ;   : IT ( -- ip )  10 0 0 9 IP ;
PHY? DROP  $7100 0 PHY!  // what goes out comes back
NET-ON  $0A5B6C7D8E9F IT ARP-KEEP  $021122334455 ME ARP-KEEP
: ARRIVES ( frame -- )  BYTES ETH-SEND DROP 2 MS ;   // (the first one may be short)
TASK HELPER   CREATE FS 40 ALLOT
: SOON ( f1 .. f5 -- )   // these frames, one each 3 ms, while the program waits; 0: none
  5 0 DO FS 32 + I CELLS - ! LOOP  HELPER ACTIVATE  5 0 DO 3 MS  FS I CELLS + @ ?DUP IF ARRIVES THEN LOOP ;
40 NET-MS !


// ---------------------------------------------------------------- numbers
T{ 5 $FFFFFFFE - U32 5 $FFFFFFFE - S32 $FFFFFFFE 5 - S32 $1234567890 U32 -> 7 7 -7 $34567890 }T
T{ HERE1 1+ C2@ HERE1 1+ C4@ ANY32 ANY32 = ANY32 $FFFFFFFF U> -> $070E $070E151C 0 0 }T
T{ S" 192.168.1.20" HOST S" 1.2.3" HOST S" 1.2.3.256" HOST S" 1.2.3.4." HOST S" 1..2.3" HOST S" " HOST -> $C0A80114 -1 0 0 0 0 0 }T
T{ HEX S" 10.20.30.40" HOST BASE @ DECIMAL -> $0A141E28 -1 16 }T


// ---------------------------------------------------------------- names: the server is a task here
TASK SERVER   VARIABLE ANSWER   VARIABLE ASKS   VARIABLE SS   CREATE QU 600 ALLOT   VARIABLE QN
VARIABLE FALSE1   : C+! ( n a -- )  TUCK C@ + SWAP C! ;   // the first answer has a wrong number, and another address
: SAYS ( id ip port -- )  2>R  ANSWER @ BYTES HERE2 SWAP MOVE  FALSE1 @ HERE2 ANSWER @ @ 1- + C+!  HERE2 BH!  HERE2 ANSWER @ @ 2R> SS @ UDP-SEND DROP ;
: NAMES ( -- )  SERVER ACTIVATE  53 UDP-OPEN SS !  BEGIN QU 600 1000 SS @ UDP-RECEIVE IF
    QN !  1 ASKS +!  ANSWER @ IF 1 FALSE1 !  2DUP QU BH@ 1+ -ROT SAYS  0 FALSE1 !  2DUP QU BH@ -ROT SAYS THEN 2DROP THEN AGAIN ;
: ASKED? ( frame -- f )  BYTES QN @ OVER = IF 2 DO DUP I + C@ QU I + C@ <> IF DROP UNLOOP 0 EXIT THEN LOOP DROP -1 ELSE 2DROP 0 THEN ;
NAMES PAUSE  ME MY-DNS !
T{ DN-GOOD ANSWER ! S" www.example.org" HOST DN-ASKS ASKED? ASKS @ -> $5DB8D822 -1 -1 1 }T   // through another name
T{ DN-NONE ANSWER ! S" www.example.org" DNS DN-CUT ANSWER ! S" www.example.org" DNS DN-ODD ANSWER ! S" www.example.org" DNS ASKS @ -> 0 0 0 4 }T
T{ S" a..b" DNS HERE1 0 DNS HERE1 254 DNS S" .a" DNS HERE1 64 DNS ASKS @ -> 0 0 0 0 0 4 }T
T{ 10 NET-MS ! 0 ANSWER ! S" www.example.org" DNS ASKS @ 40 NET-MS ! 0 MY-DNS ! S" www.example.org" DNS ME MY-DNS ! -> 0 8 0 }T
SERVER HALT  SS @ UDP-CLOSE


// ---------------------------------------------------------------- the time
: TIMES ( -- )  SERVER ACTIVATE  123 UDP-OPEN SS !  BEGIN QU 600 1000 SS @ UDP-RECEIVE IF DROP 2>R
    QU C@ QN !  QU 40 + @ QU 24 + !  $24 QU C! 2 QU 1+ C!  3786825600 86400 + U32 QU 40 + BW!
    1 QU 31 + C+!  QU 48 2R@ SS @ UDP-SEND DROP   // not our number
    -1 QU 31 + C+!  ASKS @ QU 1+ C!  1 QU 43 + C+!  QU 48 2R> SS @ UDP-SEND DROP THEN AGAIN ;
TIMES PAUSE
T{ 3 ASKS ! 60 TIME-ZONE ! S" 10.0.0.7" NET-TIME NOW 90001 - 0 2 WITHIN QN @ RTC@ NIP -> -1 -1 $23 -1 }T
T{ 10 NET-MS ! 5000 NOW! 0 ASKS ! S" 10.0.0.7" NET-TIME NOW 5000 - 0 3 WITHIN S" 1.2.3" NET-TIME 40 NET-MS ! -> 0 -1 0 }T   // a server that does not know it itself
SERVER HALT  SS @ UDP-CLOSE


// ---------------------------------------------------------------- blocks from the PC
T{ TF-ASK TF-1 TF-1 TF-2 TF-3 SOON 900 NET-RECEIVE RECEIVED @ 900 BLOCK TF-DATA BYTES EQUAL? 900 BLOCK 1104 + @ 69 SOCKET -> 1104 -1 0 0 }T
T{ TF-ASK TF-1 TF-2 TF-BAD 0 SOON S" 900 NET-RECEIVE" TRY 69 SOCKET -> -263 0 }T
T{ 5 NET-MS ! TF-ASK TF-2 0 0 0 SOON S" 900 NET-RECEIVE" TRY 40 NET-MS ! -> -263 }T   // it goes away
S" net" NEW-VOLUME
T{ TF-ASK TF-P 0 0 0 SOON NET-INSTALL 1 BLOCK TF-PROG BYTES EQUAL? 1 BLOCK @ 69 SOCKET -> -1 $676D6934366F6C66 0 }T
T{ TF-ASK TF-1 TF-2 TF-3 0 SOON S" NET-INSTALL" TRY 1 BLOCK TF-PROG BYTES EQUAL? -> -263 -1 }T   // no program: what was there stays
T{ MY-IP @ 0 MY-IP ! S" 900 NET-RECEIVE" TRY SWAP MY-IP ! -> -2 }T
HELPER HALT


// ---------------------------------------------------------------- TCP: the other one calls us
VARIABLE C1
$FFFFFFF0 FIRST-SEQ !
: HEARS ( -- n )  HERE2 20000 5 C1 @ TCP-RECEIVE ;
T{ TC-NOPORT ARRIVES TC-NOACK ARRIVES TC-NORST ARRIVES 80 TCP-LISTEN C1 ! 0 C1 @ TCP-ACCEPT -> 0 }T
T{ TC-SYN ARRIVES 0 C1 @ TCP-ACCEPT TC-SYN ARRIVES TC-ACK ARRIVES 0 C1 @ TCP-ACCEPT C1 @ TCP-FROM C1 @ TCP-OPEN? T-MSS @ -> 0 -1 IT 4000 -1 1000 }T
T{ TC-BAD ARRIVES TC-LATE ARRIVES C1 @ TCP? TC-DATA ARRIVES TC-DATA ARRIVES C1 @ TCP? TC-OVER ARRIVES 1000 T-EDGE ! HEARS S" hello, you" IS? HEARS -> 0 5 -1 0 }T
T{ TC-GOT1 TC-GOT2 0 0 0 SOON HERE1 1500 C1 @ TCP-SEND -> -1 }T
T{ TC-FUTURE ARRIVES TC-SYN ARRIVES TC-RSTBAD ARRIVES C1 @ TCP-OPEN? HERE1 0 C1 @ TCP-SEND -> -1 -1 }T
T{ TC-FIN ARRIVES TC-FIN ARRIVES C1 @ TCP-OPEN? HEARS HERE2 C@ C1 @ TCP-OPEN? HEARS -> -1 1 '!' 0 0 }T
T{ TC-LAST 0 0 0 0 SOON C1 @ TCP-CLOSE CONNS @ TC-LAST ARRIVES -> 0 }T
// it asks and goes away; another one takes the place; it breaks off
T{ 80 TCP-LISTEN C1 ! TC-SYN ARRIVES TC-RST1 ARRIVES C1 @ @ TC-SYN ARRIVES TC-SYN2 ARRIVES C1 @ TCP-FROM TC-ACK ARRIVES 0 C1 @ TCP-ACCEPT TC-ACK2 ARRIVES 0 C1 @ TCP-ACCEPT
  -> 1 IT 4001 0 -1 }T
T{ .TCP TC-RST2 ARRIVES C1 @ TCP-OPEN? HERE1 5 C1 @ TCP-SEND 0 C1 @ TCP-ACCEPT C1 @ @ C1 @ TCP-CLOSE CONNS @ -> 0 0 0 1 0 }T

// ---------------------------------------------------------------- we call
T{ TC-ANSWER 0 0 0 0 SOON IT 7000 3000 (CONNECT) DUP C1 ! 0<> T-MSS @ -> -1 536 }T
T{ 4 NET-MS ! HERE1 5 C1 @ TCP-SEND C1 @ TCP-CLOSE 40 NET-MS ! CONNS @ -> 0 0 }T   // nobody hears us any more
T{ TC-WRONG TC-NO 0 0 0 SOON IT 7000 3000 (CONNECT) CONNS @ 4 NET-MS ! IT 7000 3000 (CONNECT) 10 0 0 55 IP 7000 TCP-CONNECT 40 NET-MS ! -> 0 0 0 0 }T
HELPER HALT  0 FIRST-SEQ !

// ---------------------------------------------------------------- both ends here; every fifth segment is lost
VARIABLE NTH   VARIABLE GOT   VARIABLE LAZY   VARIABLE SENT   VARIABLE BIG
: LOSSY ( -- )  1 NTH +!  NTH @ 5 MOD IF TCP-IN THEN ;
: ECHOES ( -- )   // takes all, late, and sends it back
  SERVER ACTIVATE  90 TCP-LISTEN SS !  1000 SS @ TCP-ACCEPT DROP  LAZY @ MS  0 GOT !
  BEGIN HERE2 GOT @ + BIG @ GOT @ - 0 MAX 5 SS @ TCP-RECEIVE GOT +!  GOT @ BIG @ = SS @ TCP-OPEN? 0= OR UNTIL
  HERE2 GOT @ SS @ TCP-SEND SENT !  SS @ TCP-CLOSE ;
: LAP ( n ms -- f n' f' f'' f''' )   // n bytes there and back
  LAZY ! BIG !  0 SENT !  HERE2 20000 ERASE  ECHOES PAUSE  ME 90 TCP-CONNECT C1 !  HERE1 BIG @ C1 @ TCP-SEND
  0 BEGIN PAD 200 300 C1 @ TCP-RECEIVE ?DUP WHILE  0 DO PAD I + C@ OVER HERE1 + C@ <> IF -1000000 + THEN 1+ LOOP REPEAT
  C1 @ TCP-OPEN?  C1 @ TCP-CLOSE  5 MS SENT @  BIG @ SAME? ;
: FREE? ( -- f )  8 0 DO CONNS I 192 * + @ IF 0 UNLOOP EXIT THEN LOOP -1 ;
200 NET-MS !   MILLIS @
T{ 20000 25 LAP FREE? -> -1 20000 0 -1 -1 -1 }T   // the 16 KB are full before it begins to read
60 NET-MS !   MILLIS @
T{ ' LOSSY 'TCP-IN ! 7000 0 LAP 50 MS FREE? NTH @ 20 > ' TCP-IN 'TCP-IN ! -> -1 7000 0 -1 -1 -1 -1 }T
40 NET-MS !   MILLIS @ OVER - . SWAP - . .( ms for the two transfers) CR
T{ ME 91 TCP-CONNECT -> 0 }T   // nobody listens
: CLOSE-ALL ( -- )  8 0 DO CONNS I 192 * + DUP @ IF TCP-CLOSE ELSE DROP THEN LOOP ;
: LISTENERS ( n -- )  0 DO 100 TCP-LISTEN DROP LOOP ;
T{ 8 LISTENERS S" 100 TCP-LISTEN" TRY 100 PORT-USED? 101 PORT-USED? CONNS 192 + TCP-CLOSE 1 LISTENERS -> -2 -1 0 }T
SERVER HALT  CLOSE-ALL
// the example of net.md, and a server for it
: LF ( -- )  13 PAD C! 10 PAD 1+ C! PAD 2 2 PICK TCP-SEND DROP ;
: PAGE ( a n -- )   // the name of the computer
  2DUP HOST 0= ABORT" no such name"  80 TCP-CONNECT DUP 0= ABORT" no answer"   ( a n c )
  S" GET / HTTP/1.0" 2 PICK TCP-SEND DROP LF  S" Host: " 2 PICK TCP-SEND DROP  -ROT 2 PICK TCP-SEND DROP LF LF
  BEGIN PAD 200 1000 3 PICK TCP-RECEIVE PAD SWAP TYPE  DUP TCP-OPEN? 0= UNTIL TCP-CLOSE ;
: WEB ( -- )  SERVER ACTIVATE  80 TCP-LISTEN SS !  1000 SS @ TCP-ACCEPT DROP  0 QN !
  BEGIN QU QN @ + 100 100 SS @ TCP-RECEIVE DUP QN +! 0= QN @ 34 = OR UNTIL  S" a page" SS @ TCP-SEND DROP  SS @ TCP-CLOSE ;
T{ WEB PAUSE S" 10.0.0.7" PAGE  20 MS QN @ QU S" GET / HTTP/1.0" EQUAL? QU 14 + C@ QU 15 + C@ QU 16 + S" Host: 10.0.0.7" EQUAL? QU 30 + C4@ FREE? -> 34 -1 13 10 -1 $0D0A0D0A -1 }T
SERVER HALT  NET-OFF

ONLY FORTH DEFINITIONS
CR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR
