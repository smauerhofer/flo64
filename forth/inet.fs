// inet.fs: names (DNS), the time (NTP), files from the PC (TFTP) and TCP, on top of net.fs (net.md). In the image as text; COLD compiles it
// behind net.fs.

COMPUTER-WORDLIST CURRENT !
VARIABLE NET-MS   1000 NET-MS !   // how long a question waits for its answer; most are asked four times
VARIABLE TIME-ZONE   // minutes before the world's time: 60 in Zurich, 120 in summer
SYSTEM-WORDLIST CURRENT !
: U32 ( u -- u )  $FFFFFFFF AND ;
: S32 ( u -- n )  32 LSHIFT 32 ARSHIFT ;   // the difference of two numbers of 32 bits that wrap
: C2@ ( a -- u )  DUP C@ 8 LSHIFT SWAP 1+ C@ OR ;   // as BH@ and BW@, at any address
: C4@ ( a -- u )  DUP C2@ 16 LSHIFT SWAP 2 + C2@ OR ;
: ANY32 ( -- u )  CYCLES $9E3779B97F4A7C15 * 32 RSHIFT ;   // not to be guessed easily

// ================================================================ DNS: which IP address has a name? The message is in DH, as DHCP's
VARIABLE DN-AT   // where the length of the label goes
: DN-LABEL ( -- f )  DH-END @ DN-AT @ - 1- DUP DN-AT @ C!  1 64 WITHIN ;   // it is complete
: DN-OPEN ( -- )  DH-END @ DN-AT ! 0 DH, ;
: DN-NAME ( a n -- f )   // 0: a label is empty or too long
  DN-OPEN  -1 -ROT  OVER + SWAP ?DO I C@ DUP '.' = IF DROP DN-LABEL AND DN-OPEN ELSE DH, THEN LOOP  DN-LABEL AND  0 DH, ;
: DN-ASK ( a n -- f )   // the question
  DH 600 ERASE  ANY32 $FFFF AND DUP DH-ID ! DH BH!  $100 DH 2 + BH!  1 DH 4 + BH!
  DH 12 + DH-END !  DN-NAME  0 DH, 1 DH, 0 DH, 1 DH, ;
: DN-SKIP ( a -- a' )   // behind a name
  BEGIN DUP DH DH-LEN @ + U< WHILE
    DUP C@ DUP 0= IF DROP 1+ EXIT THEN  DUP 191 > IF DROP 2 + EXIT THEN  1+ +
  REPEAT ;
: DN-FOUND ( -- ip -1 | 0 )   // the first address among the answers
  DH 3 + C@ 15 AND IF 0 EXIT THEN
  DH 12 + DN-SKIP 4 +  DH 6 + BH@ 0 ?DO
    DN-SKIP  DUP 10 +  DUP DH DH-LEN @ + U> IF 2DROP 0 UNLOOP EXIT THEN   ( a data )
    OVER C2@ 1 = 2 PICK 8 + C2@ 4 = AND OVER 4 + DH DH-LEN @ + U> 0= AND IF NIP C4@ -1 UNLOOP EXIT THEN
    SWAP 8 + C2@ +
  LOOP DROP 0 ;
: DN-WAIT ( s -- f )   // an answer to our question, from whom we asked
  MILLIS @ BEGIN DUP NET-MS @ LATE? 0= WHILE
    DH 600 20 4 PICK UDP-RECEIVE IF
      DH-LEN !  53 = SWAP MY-DNS @ = AND  DH-LEN @ 11 > AND  DH BH@ DH-ID @ = AND  DH 2 + C@ 127 > AND IF 2DROP -1 EXIT THEN THEN
  REPEAT 2DROP 0 ;
: (DNS) ( a n s -- ip -1 | 0 )
  4 0 DO
    2 PICK 2 PICK DN-ASK 0= IF 2DROP DROP 0 UNLOOP EXIT THEN
    DH DH-END @ OVER - MY-DNS @ 53 4 PICK UDP-SEND DROP
    DUP DN-WAIT IF 2DROP DROP DN-FOUND UNLOOP EXIT THEN
  LOOP 2DROP DROP 0 ;
: (DOTTED) ( a n -- ip -1 | 0 )
  0 -ROT  4 0 DO   ( ip a n )
    DUP >R 0 0 2SWAP >NUMBER  DUP R> =   ( ip u hi a n f )
    4 PICK 255 > OR 3 PICK OR IF 2DROP 2DROP DROP 0 UNLOOP EXIT THEN
    ROT DROP ROT >R ROT 8 LSHIFT R> OR -ROT
    I 3 < IF DUP IF OVER C@ '.' = ELSE 0 THEN 0= IF 2DROP DROP 0 UNLOOP EXIT THEN 1 /STRING THEN
  LOOP NIP IF DROP 0 ELSE -1 THEN ;
COMPUTER-WORDLIST CURRENT !
: DNS ( a n -- ip -1 | 0 )   // asks MY-DNS; 0: there is no such name, or no answer
  MY-DNS @ 0= OVER 1 254 WITHIN 0= OR IF 2DROP 0 EXIT THEN
  0 UDP-OPEN DUP >R (DNS) R> UDP-CLOSE ;
: HOST ( a n -- ip -1 | 0 )   // a name, or an address as 192.168.1.20
  2DUP BASE @ >R DECIMAL (DOTTED) R> BASE ! IF NIP NIP -1 ELSE DNS THEN ;

// ================================================================ NTP: the time
SYSTEM-WORDLIST CURRENT !
VARIABLE NT-IP
: NT-WAIT ( s -- f )
  MILLIS @ BEGIN DUP NET-MS @ LATE? 0= WHILE
    DH 600 20 4 PICK UDP-RECEIVE IF
      47 > SWAP 123 = AND SWAP NT-IP @ = AND  DH C@ 7 AND 4 = AND  DH C@ 192 < AND  DH 1+ C@ 1 16 WITHIN AND  DH 24 + @ DH-ID @ = AND
      IF 2DROP -1 EXIT THEN THEN
  REPEAT 2DROP 0 ;
: (NTP) ( s -- f )
  4 0 DO
    DH 48 ERASE  $23 DH C!  CYCLES DUP DH-ID ! DH 40 + !   // it sends our number back
    DH 48 NT-IP @ 123 4 PICK UDP-SEND DROP
    DUP NT-WAIT IF DROP  DH 40 + BW@ 3786825600 - U32  TIME-ZONE @ 60 * +  SET-NOW  -1 UNLOOP EXIT THEN
  LOOP DROP 0 ;
COMPUTER-WORDLIST CURRENT !
: NET-TIME ( a n -- f )   // NOW and the clock module from this server: S" pool.ntp.org" NET-TIME
  HOST 0= IF 0 EXIT THEN  NT-IP !  0 UDP-OPEN DUP >R (NTP) R> UDP-CLOSE ;

// ================================================================ TFTP: the PC sends an image (netsend.py), as over the serial port
SYSTEM-WORDLIST CURRENT !
CREATE TFB 520 ALLOT
VARIABLE TF-IP
VARIABLE TF-PORT
VARIABLE TF-N   // the last block that has come
VARIABLE TF-LEN
: TF-ACK ( s -- )  >R 4 TFB BH! TF-N @ TFB 2 + BH!  TFB 4 TF-IP @ TF-PORT @ R> UDP-SEND DROP ;
: TF-NO ( a n s -- )   // an error, with its text
  >R  5 TFB BH! 0 TFB 2 + BH!  TUCK TFB 4 + SWAP MOVE  0 OVER TFB 4 + + C!  TFB SWAP 5 +  TF-IP @ TF-PORT @ R> UDP-SEND DROP ;
: TF-ASKED ( s -- )   // somebody wants to send; a key ends the waiting
  BEGIN
    KEY? IF KEY DROP -28 THROW THEN
    TFB 516 100 3 PICK UDP-RECEIVE IF 3 > TFB BH@ 2 = AND IF TF-PORT ! TF-IP ! DROP 0 TF-N ! EXIT THEN 2DROP THEN
  AGAIN ;
: TF-NEXT? ( ip port n -- f )   // is it the next block, from the same program?
  DUP TF-LEN ! 3 >  SWAP TF-PORT @ = AND  SWAP TF-IP @ = AND  TFB BH@ 3 = AND  TFB 2 + BH@ TF-N @ 1+ $FFFF AND = AND ;
: TF-BLOCK ( s -- n )   // each time the last one is confirmed again; n bytes at TFB + 4
  20 0 DO
    DUP TF-ACK  TFB 516 NET-MS @ 3 PICK UDP-RECEIVE IF TF-NEXT? IF DROP TFB 2 + BH@ TF-N !  TF-LEN @ 4 - UNLOOP EXIT THEN THEN
  LOOP -263 THROW ;
: IMG-OK? ( a n -- f )   // n bytes, a whole image with its header?
  DUP 72 < IF 2DROP 0 EXIT THEN
  OVER @ $676D6934366F6C66 <>  2 PICK 16 + @ 64 + 2 PICK <> OR  OVER 7 AND OR IF 2DROP 0 EXIT THEN
  0 2 PICK 64 OVER + SWAP DO I @ + 8 +LOOP IF 2DROP 0 EXIT THEN
  OVER 32 + @ -ROT 64 /STRING IMG-SUM = ;
: TF-IMAGE ( s -- a n )
  DUP TF-ASKED  HERE 95 + -32 AND DUP RX-AT !   ( s a )
  BEGIN OVER TF-BLOCK   ( s a n )
    RX-AT @ OVER + HERE - UNUSED 1024 - U> IF DROP S" too long" 3 PICK TF-NO -263 THROW THEN
    TFB 4 + RX-AT @ 2 PICK MOVE  DUP RX-AT +!  512 < UNTIL
  RX-AT @ OVER -   ( s a n )
  2DUP IMG-OK? 0= IF S" bad image" 4 PICK TF-NO -263 THROW THEN
  2 PICK TF-ACK  TFB 516 NET-MS @ 2/ 5 PICK UDP-RECEIVE IF 2DROP DROP 2 PICK TF-ACK THEN   // it did not hear that
  ROT DROP ;
: NET-IMAGE ( -- a n )   // as RX-IMAGE
  MY-IP @ 0= ABORT" no address yet: NET-ON, DHCP"  69 UDP-OPEN  ." send it to " MY-IP @ .IP ."  (a key: stop)" CR
  DUP >R ['] TF-IMAGE CATCH  R> UDP-CLOSE  THROW  ." received " DUP 64 - U. ." bytes" CR ;
FORTH-WORDLIST CURRENT !
: NET-RECEIVE ( u -- )  NET-IMAGE (RECEIVE) ;   // as RECEIVE, over the network
: NET-INSTALL ( -- )  BOOT-ROOM NET-IMAGE (INSTALL) ;   // as INSTALL

// ================================================================ TCP: a connection is a stream of bytes both ways, complete and in order
SYSTEM-WORDLIST CURRENT !
CREATE CONNS 1536 ALLOT   CONNS 1536 ERASE   // 8 of 192 bytes
CREATE NO-CONN 192 ALLOT   // for an answer to somebody without a connection
USER TC   // the connection that this task works at
: TC: ( off "name" -- )  CREATE , DOES> ( -- a ) @ TC @ + ;
0 TC: T-STATE   // 0 free, 1 listens, 2 asks, 3 has been asked, 4 open, 5 broken off
8 TC: T-PORT   // ours
16 TC: T-IP   // the other one's
24 TC: T-RPORT
32 TC: T-MAC
40 TC: T-UNA   // all that we sent before this number has arrived
48 TC: T-NXT   // the next new byte's number
56 TC: T-WND   // so many the other one takes
64 TC: T-RCV   // the number of the next byte that must come
72 TC: T-RING   // 16 KB for what came
80 TC: T-IN   // so many went in, and out
88 TC: T-OUT
96 TC: T-END   // the other one sends no more
104 TC: T-MSS   // the longest piece it takes
112 TC: T-EDGE   // the room that we told it last
120 TC: T-S0   // TCP-SEND: the first byte's number, where the bytes are, how many, how many are sent, how many have arrived,
128 TC: T-A   // how long we wait, since when, and since when nothing has arrived
136 TC: T-N
144 TC: T-O
152 TC: T-GOOD
160 TC: T-WAIT
168 TC: T-SINCE
176 TC: T-MOVED
184 TC: T-PIECES   // so many may be under way: 1 after a silence, then one more each time that something has arrived, up to 4
VARIABLE FIRST-SEQ   // 0: any number (the tests want a certain one)
: TCP-ROOM ( -- n )  16384 T-IN @ T-OUT @ - - ;

// ---- a segment goes out. Bits: 1 FIN, 2 SYN, 4 RST, 8 PSH, 16 ACK
: TCP-OUT ( a n seq bits -- )   // behind TX-READY
  DUP 2 AND IF 24 ELSE 20 THEN  DUP >R 10 LSHIFT OR TXB 48 + BH!  TXB 40 + BW!   ( a n )
  T-PORT @ TXB 36 + BH!  T-RPORT @ TXB 38 + BH!  T-RCV @ TXB 44 + BW!  TCP-ROOM DUP T-EDGE ! TXB 50 + BH!  0 TXB 52 + W!
  R@ 24 = IF $20405B4 TXB 56 + BW! THEN   // our longest piece: 1460
  SWAP TXB 36 + R@ + 2 PICK MOVE  R> +   ( n )
  MY-IP @ TXB 28 + BW!  T-IP @ TXB 32 + BW!
  TXB 36 + OVER TXB OVER 6 PSEUDO SUM16 FOLD INVERT TXB 52 + H!
  >R T-MAC @ T-IP @ 6 R> IP-OUT ;
: BITS-OUT ( seq bits -- )  TX-READY IF 0 0 2SWAP TCP-OUT ELSE 2DROP THEN ;   // no data
: ACK-OUT ( -- )  T-NXT @ 16 BITS-OUT ;
: SYN-OUT ( -- )  T-UNA @ T-STATE @ 2 = IF 2 ELSE 18 THEN BITS-OUT ;

// ---- a segment comes: at IP-DATA, IP-LEN bytes
: SEG-SEQ ( -- u )  IP-DATA @ 4 + BW@ ;
: SEG-ACK ( -- u )  IP-DATA @ 8 + BW@ ;
: SEG-WND ( -- u )  IP-DATA @ 14 + BH@ ;
: SEG? ( bit -- f )  IP-DATA @ 13 + C@ AND 0<> ;
: SEG-HEAD ( -- n )  IP-DATA @ 12 + C@ 4 RSHIFT 2 LSHIFT ;
: SEG-N ( -- n )  IP-LEN @ SEG-HEAD - ;
: ADDRESSES ( -- )  RXB 8 + MAC@ T-MAC !  RXB 28 + BW@ T-IP !  IP-DATA @ BH@ T-RPORT !  IP-DATA @ 2 + BH@ T-PORT ! ;
: REFUSE ( -- )   // RST: there is no such connection
  4 SEG? IF EXIT THEN  TX-READY 0= IF EXIT THEN
  TC @  NO-CONN TC ! NO-CONN 192 ERASE  ADDRESSES
  16 SEG? IF SEG-ACK 4 ELSE  SEG-SEQ SEG-N + 2 SEG? - 1 SEG? - U32 T-RCV !  0 20 THEN BITS-OUT  TC ! ;
: MSS-IN ( -- )   // the options
  536 T-MSS !  IP-DATA @ DUP SEG-HEAD + SWAP 20 + BEGIN 2DUP > WHILE   ( end a )
    DUP C@ DUP 0= IF DROP 2DROP EXIT THEN  1 = IF 1+ ELSE
      DUP C@ 2 = IF DUP 2 + C2@ 64 MAX 1460 MIN T-MSS ! THEN  DUP 1+ C@ 2 MAX + THEN
  REPEAT 2DROP ;
: SEQ-NEW ( -- )  FIRST-SEQ @ ?DUP 0= IF ANY32 THEN DUP T-UNA ! 1+ U32 T-NXT ! ;
: SYN-IN ( -- )   // the other one's first number, longest piece and room
  SEG-SEQ 1+ U32 T-RCV !  SEG-WND T-WND !  MSS-IN  0 T-IN ! 0 T-OUT ! 0 T-END ! ;
: CONN ( i -- )  192 * CONNS + TC ! ;
: LISTENS? ( state -- f )   // one in this state for the port that is asked for
  8 0 DO I CONN DUP T-STATE @ = T-PORT @ IP-DATA @ 2 + BH@ = AND IF DROP -1 UNLOOP EXIT THEN LOOP DROP 0 ;
: TCP-FIND ( -- f )   // whose is it? TC
  8 0 DO I CONN
    T-STATE @ 2 5 WITHIN  T-PORT @ IP-DATA @ 2 + BH@ = AND  T-RPORT @ IP-DATA @ BH@ = AND  T-IP @ RXB 28 + BW@ = AND IF -1 UNLOOP EXIT THEN LOOP
  IP-DATA @ 13 + C@ 22 AND 2 <> IF 0 EXIT THEN
  1 LISTENS? DUP 0= IF DROP 3 LISTENS? DUP IF 1 T-STATE ! THEN THEN ;   // one who asked, but never went on, gives way
: >RING ( a n -- )
  T-IN @ 16383 AND  OVER T-IN +!  16384 OVER - 2 PICK MIN >R  T-RING @ +   ( a n to )
  2 PICK SWAP R@ MOVE  R> /STRING T-RING @ SWAP MOVE ;
: RING> ( a n -- )
  T-OUT @ 16383 AND  OVER T-OUT +!  16384 OVER - 2 PICK MIN >R  T-RING @ +   ( a n from )
  2 PICK R@ MOVE  R> /STRING T-RING @ -ROT MOVE ;
: OPEN-IN ( -- )   // the answer to our SYN
  16 SEG? 0= IF EXIT THEN  SEG-ACK T-NXT @ <> IF REFUSE EXIT THEN
  4 SEG? IF 5 T-STATE ! EXIT THEN  2 SEG? IF SYN-IN SEG-ACK T-UNA ! 4 T-STATE ! ACK-OUT THEN ;
: ACK-IN ( -- f )   // what has arrived over there; 0: it speaks of something else
  SEG-ACK T-UNA @ - S32   ( d )
  T-NXT @ T-UNA @ - S32 OVER <  T-STATE @ 3 = 2 PICK 1 <> AND  OR IF DROP T-STATE @ 3 = IF REFUSE ELSE ACK-OUT THEN 0 EXIT THEN
  4 T-STATE !  0< 0= IF SEG-ACK T-UNA ! SEG-WND T-WND ! THEN -1 ;
: DATA-IN ( -- )
  T-RCV @ SEG-SEQ - S32   ( old )   // so many bytes of it we have already
  DUP 0<  OVER SEG-N > OR  T-END @ OR IF DROP SEG-N 0<> 1 SEG? OR T-RCV @ SEG-SEQ <> OR IF ACK-OUT THEN EXIT THEN
  SEG-N OVER - TCP-ROOM MIN   ( old n )
  IP-DATA @ SEG-HEAD + 2 PICK + OVER >RING  DUP T-RCV @ + U32 T-RCV !
  OVER + SEG-N =  1 SEG? AND IF -1 T-END ! T-RCV @ 1+ U32 T-RCV ! THEN
  0<> SEG-N 0<> OR 1 SEG? OR IF ACK-OUT THEN ;
: TCP-IN ( -- )
  IP-LEN @ 20 <  RXB 32 + BW@ MY-IP @ <> OR IF EXIT THEN  SEG-HEAD 20 IP-LEN @ 1+ WITHIN 0= IF EXIT THEN
  IP-DATA @ IP-LEN @ RXB OVER 6 PSEUDO SUM16 FOLD $FFFF <> IF EXIT THEN
  TCP-FIND 0= IF REFUSE EXIT THEN
  T-STATE @ 1 = IF ADDRESSES SYN-IN SEQ-NEW 3 T-STATE ! SYN-OUT EXIT THEN
  T-STATE @ 2 = IF OPEN-IN EXIT THEN
  4 SEG? IF SEG-SEQ T-RCV @ = IF T-STATE @ 3 = IF 1 ELSE 5 THEN T-STATE ! ELSE ACK-OUT THEN EXIT THEN
  2 SEG? IF T-STATE @ 3 = IF SYN-OUT ELSE ACK-OUT THEN EXIT THEN   // it did not hear our answer
  16 SEG? IF ACK-IN IF DATA-IN THEN THEN ;
' TCP-IN 'TCP-IN !

// ---- the words for programs
: TCP-NEW ( -- )   // a free one, broken off as yet
  8 0 DO I CONN T-STATE @ 0= IF TC @ 192 ERASE  16384 ALLOCATE THROW T-RING !  5 T-STATE !  UNLOOP EXIT THEN LOOP
  -1 ABORT" TCP: 8 connections are open already" ;
: TCP-DROP ( -- )  0 T-STATE !  T-RING @ FREE THROW ;
: PORT-USED? ( port -- f )  8 0 DO DUP CONNS I 192 * + DUP @ 0<> SWAP 8 + @ ROT = AND IF DROP -1 UNLOOP EXIT THEN LOOP DROP 0 ;
: (CONNECT) ( ip port ours -- c | 0 )
  TCP-NEW  T-PORT ! T-RPORT ! DUP T-IP !  IP>MAC 0= IF TCP-DROP 0 EXIT THEN  T-MAC !
  SEQ-NEW 2 T-STATE !  4 0 DO
    SYN-OUT  MILLIS @ BEGIN 1 MS  DUP NET-MS @ I LSHIFT LATE? T-STATE @ 2 <> OR UNTIL DROP
    T-STATE @ 2 <> IF LEAVE THEN
  LOOP  T-STATE @ 4 = IF TC @ ELSE TCP-DROP 0 THEN ;
COMPUTER-WORDLIST CURRENT !
: TCP-CONNECT ( ip port -- c | 0 )   // 0: nobody answers, or it refuses
  BEGIN ANY32 16383 AND 49152 + DUP PORT-USED? WHILE DROP REPEAT (CONNECT) ;
: TCP-LISTEN ( port -- c )  TCP-NEW T-PORT ! 1 T-STATE ! TC @ ;   // for one that calls us at this port
: TCP-ACCEPT ( ms c -- f )   // has one called? waits so long
  TC !  MILLIS @ BEGIN T-STATE @ 4 <> WHILE
    T-STATE @ 5 = IF 1 T-STATE ! THEN   // it is gone again
    2DUP SWAP LATE? IF 2DROP 0 EXIT THEN  1 MS REPEAT 2DROP -1 ;
: TCP-FROM ( c -- ip port )  TC ! T-IP @ T-RPORT @ ;
: TCP? ( c -- n )  TC ! T-IN @ T-OUT @ - ;   // so many bytes have come
: TCP-OPEN? ( c -- f )  TCP? 0<>  T-STATE @ 4 = T-END @ 0= AND  OR ;   // can there be more to receive?
: TCP-RECEIVE ( a n ms c -- n' )   // what has come, n bytes at most; 0: nothing within ms milliseconds, or it is over
  TC !  MILLIS @ BEGIN TC @ TCP? 0= WHILE
    TC @ TCP-OPEN? 0= >R 2DUP SWAP LATE? R> OR IF 2DROP 2DROP 0 EXIT THEN  1 MS REPEAT 2DROP
  0 MAX TC @ TCP? MIN TUCK RING>
  T-EDGE @ 2920 < TCP-ROOM 8191 > AND T-STATE @ 4 = AND IF ACK-OUT THEN ;   // there is room again
SYSTEM-WORDLIST CURRENT !
: PIECE ( end -- end' )   // sends the next bytes, up to the byte end
  TX-READY 0= IF DROP T-O @ EXIT THEN
  T-A @ T-O @ +  OVER T-O @ - T-MSS @ MIN  DUP >R  T-S0 @ T-O @ + U32 24 TCP-OUT  R> T-O +!
  T-S0 @ T-O @ + U32 DUP T-NXT @ - S32 0> IF T-NXT ! ELSE DROP THEN ;
COMPUTER-WORDLIST CURRENT !
: TCP-SEND ( a n c -- f )   // all n bytes; it comes back when they have arrived. 0: the connection is broken
  TC !  0 MAX T-N ! T-A !  T-UNA @ T-S0 !  0 T-O ! 0 T-GOOD !  NET-MS @ 4 / T-WAIT !  MILLIS @ DUP T-SINCE ! T-MOVED !  4 T-PIECES !
  BEGIN
    T-STATE @ 4 <> IF 0 EXIT THEN
    T-UNA @ T-S0 @ - S32  DUP T-GOOD @ <> IF DUP T-GOOD !  T-PIECES @ 1+ 4 MIN T-PIECES !  NET-MS @ 4 / T-WAIT !  MILLIS @ DUP T-SINCE ! T-MOVED ! THEN
    DUP T-N @ < 0= IF DROP -1 EXIT THEN  T-O @ MAX T-O !
    T-WND @
    T-SINCE @ T-WAIT @ LATE? IF   // no answer: once more from there on, at least one byte, and the next time wait longer
      T-MOVED @ NET-MS @ 30 * LATE? IF DROP 0 EXIT THEN
      1 MAX  1 T-PIECES !  T-GOOD @ T-O !  T-WAIT @ 2* NET-MS @ 4 * MIN T-WAIT !  MILLIS @ T-SINCE ! THEN
    T-MSS @ T-PIECES @ * MIN  T-GOOD @ +  T-N @ MIN  BEGIN DUP T-O @ > WHILE PIECE REPEAT DROP
    1 MS
  AGAIN ;
SYSTEM-WORDLIST CURRENT !
: TCP-DONE? ( -- f )  T-IN @ T-OUT !  T-UNA @ T-NXT @ =  T-END @ AND  T-STATE @ 4 <> OR ;   // both have said that they send no more
COMPUTER-WORDLIST CURRENT !
: TCP-CLOSE ( c -- )   // we send no more, and what still comes is thrown away
  TC !  T-STATE @ 4 = IF
    T-NXT @ DUP T-S0 !  1+ U32 T-NXT !
    4 0 DO  T-UNA @ T-NXT @ <> IF T-S0 @ 17 BITS-OUT THEN
      MILLIS @ BEGIN 1 MS TCP-DONE? OVER NET-MS @ 4 / I LSHIFT LATE? OR UNTIL DROP  TCP-DONE? IF LEAVE THEN LOOP
    TCP-DONE? 0= IF T-NXT @ 20 BITS-OUT THEN
  ELSE T-STATE @ 3 = IF T-NXT @ 20 BITS-OUT THEN THEN  TCP-DROP ;
: .TCP ( -- )   // the connections
  8 0 DO I CONN T-STATE @ IF
    CR T-PORT @ 6 .R SPACE  T-STATE @ 1- 12 * S" listens     asks        is asked    open        broken off  " DROP + 12 TYPE
    T-STATE @ 1 > IF T-IP @ .IP SPACE T-RPORT @ . THEN THEN LOOP CR ;
FORTH-WORDLIST CURRENT !
