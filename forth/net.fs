// net.fs: Ethernet and the internet protocols ARP, IP, ICMP (ping), UDP, DHCP (net.md). In the image as text; COLD compiles it behind
// devices.fs. The task NETWORK takes the frames that come and answers what can be answered. A frame lies in memory as in the windows of
// ../net/net.md: from offset 2 on, so the IP header is at 16, and UDP's at 36.

// ================================================================ bytes in the order of the net, the highest first
SYSTEM-WORDLIST CURRENT !
: SWAB ( u -- u' )  DUP 8 RSHIFT 255 AND SWAP 255 AND 8 LSHIFT OR ;
: BH@ ( a -- u )  H@ SWAB ;
: BH! ( u a -- )  SWAP SWAB SWAP H! ;
: BW@ ( a -- u )  DUP BH@ 16 LSHIFT SWAP 2 + BH@ OR ;
: BW! ( u a -- )  OVER 16 RSHIFT OVER BH! 2 + BH! ;
: MAC@ ( a -- mac )  DUP BH@ 32 LSHIFT SWAP 2 + BW@ OR ;   // the 48 bits of an address of the hardware
: MAC! ( mac a -- )  OVER 32 RSHIFT OVER BH! 2 + BW! ;
: SUM16 ( a n sum -- sum' )   // the internet checksum's sum; a even, and a multiple of 4 is best
  >R OVER 2 AND 0= IF
    OVER 4 AND OVER 3 > AND IF OVER W@ R> + >R 4 /STRING THEN
    BEGIN DUP 7 > WHILE OVER @ DUP $FFFFFFFF AND SWAP 32 RSHIFT + R> + >R 8 /STRING REPEAT
    DUP 3 > OVER 8 < AND IF OVER W@ R> + >R 4 /STRING THEN THEN
  BEGIN DUP 1 > WHILE OVER H@ R> + >R 2 - SWAP 2 + SWAP REPEAT  IF C@ ELSE DROP 0 THEN R> + ;
: FOLD ( sum -- u )  BEGIN DUP 16 RSHIFT ?DUP WHILE SWAP $FFFF AND + REPEAT ;   // to 16 bits; $FFFF: a sum with its checksum is right

// ================================================================ the hardware
$7000E000 CONSTANT ETH
CREATE TXB 2048 ALLOT   // the frame that goes out next: from TX-READY to ETH-GO there is no PAUSE, so tasks do not mix theirs
CREATE RXB 2048 ALLOT   // the frame that came: NETWORK's
VARIABLE RX-LEN   // its length from the destination on
VARIABLE PHY#   // the chip's address on MDIO, 0 or 1
VARIABLE NET-TASK
$FFFFFFFFFFFF CONSTANT TO-ALL
COMPUTER-WORDLIST CURRENT !
VARIABLE MY-MAC   // the address of our hardware; 0: NET-ON makes one from the card's number
VARIABLE MY-IP   // 0: none yet
VARIABLE MY-MASK
VARIABLE MY-GATEWAY
VARIABLE MY-DNS   // who knows the names (inet.fs)
: NETWORK ( -- task )  NET-TASK @ ;
SYSTEM-WORDLIST CURRENT !
: ETH-CLOCK? ( -- f )  ETH 4 + W@ 16 AND 0<> ;   // the module is there
: MDIO ( x -- x' )  PHY# @ 21 LSHIFT OR  ETH 28 + W!  BEGIN ETH 28 + W@ DUP 31 RSHIFT WHILE DROP PAUSE REPEAT $FFFF AND ;
: PHY@ ( reg -- x )  16 LSHIFT MDIO ;
: PHY! ( x reg -- )  16 LSHIFT OR $4000000 OR MDIO DROP ;
: PHY? ( -- f )  2 0 DO I PHY# ! 2 PHY@ 7 = IF UNLOOP -1 EXIT THEN LOOP 0 ;
: TX-READY ( -- f )   // a send buffer is free; 0: none within 100 ms, or no module
  MILLIS @ BEGIN
    ETH 4 + W@ 18 AND 18 = IF DROP -1 EXIT THEN  DUP 100 LATE? IF DROP 0 EXIT THEN  PAUSE AGAIN ;
: ETH-GO ( n -- )   // the n bytes at TXB + 2
  DUP 9 + 3 RSHIFT 0 DO I 3 LSHIFT DUP TXB + @ SWAP $70021000 + ! LOOP  ETH 24 + W! ;
: ETH-TAKE ( -- n )   // the next frame into RXB, its length; 0: there is none
  ETH 8 + W@ 2047 AND DUP IF
    DUP 9 + 3 RSHIFT 0 DO I 3 LSHIFT DUP $70020000 + @ SWAP RXB + ! LOOP  0 ETH 12 + W! THEN ;
: ETH-HEAD ( mac type -- )  TXB 14 + BH!  TXB 2 + MAC!  MY-MAC @ TXB 8 + MAC! ;
COMPUTER-WORDLIST CURRENT !
: LINK? ( -- f )  1 PHY@ DROP 1 PHY@ 4 AND 0<> ;   // is the cable in, and somebody at its other end? (the register keeps a loss)
: ETH-SEND ( a n -- f )   // a whole frame as it is, from the destination's address on, without the checksum at its end
  14 1514 LIMITED  TX-READY 0= IF 2DROP 0 EXIT THEN  TUCK TXB 2 + SWAP MOVE ETH-GO -1 ;

// ================================================================ ARP: which hardware has an IP address
SYSTEM-WORDLIST CURRENT !
CREATE ARPS 256 ALLOT   // 16 times IP address, hardware's address
VARIABLE ARP-NEXT
: ARP-FIND ( ip -- e | 0 )  ARPS 256 OVER + SWAP DO DUP I @ = IF DROP I UNLOOP EXIT THEN 16 +LOOP DROP 0 ;
: ARP-KEEP ( mac ip -- )
  DUP 0= IF 2DROP EXIT THEN
  DUP ARP-FIND ?DUP 0= IF ARP-NEXT @ DUP 1+ 15 AND ARP-NEXT ! 4 LSHIFT ARPS + THEN  TUCK ! CELL+ ! ;
: ARP-OUT ( mac ip op -- )   // op 1: who has ip? (mac 0) 2: an answer to mac, ip
  TXB 22 + BH!  TXB 40 + BW!  DUP TXB 34 + MAC!  ?DUP 0= IF TO-ALL THEN $806 ETH-HEAD
  $10800 TXB 16 + BW!  $604 TXB 20 + BH!  MY-MAC @ TXB 24 + MAC!  MY-IP @ TXB 30 + BW!  42 ETH-GO ;
: ARP-IN ( -- )
  RX-LEN @ 42 < RXB 16 + BW@ $10800 <> OR RXB 20 + BH@ $604 <> OR IF EXIT THEN
  RXB 40 + BW@ MY-IP @ <> IF EXIT THEN
  RXB 24 + MAC@ RXB 30 + BW@ ARP-KEEP
  RXB 22 + BH@ 1 = MY-IP @ 0<> AND IF TX-READY IF RXB 24 + MAC@ RXB 30 + BW@ 2 ARP-OUT THEN THEN ;
: ARP ( ip -- mac -1 | 0 )   // asks four times, a second in all
  4 0 DO
    TX-READY IF 0 OVER 1 ARP-OUT THEN
    MILLIS @ BEGIN OVER ARP-FIND ?DUP IF NIP NIP CELL+ @ -1 UNLOOP EXIT THEN  1 MS  DUP 250 LATE? UNTIL DROP
  LOOP DROP 0 ;
: TO-ALL? ( ip -- f )  DUP $FFFFFFFF =  SWAP MY-IP @ MY-MASK @ TUCK AND SWAP $FFFFFFFF XOR OR = MY-MASK @ 0<> AND OR ;   // everybody, or everybody in our net
: IP>MAC ( ip -- mac -1 | 0 )   // where a packet to ip goes: to itself, or to the gateway
  DUP TO-ALL? IF DROP TO-ALL -1 EXIT THEN
  MY-IP @ 0= IF DROP 0 EXIT THEN
  DUP MY-IP @ XOR MY-MASK @ AND IF DROP MY-GATEWAY @ DUP 0= IF EXIT THEN THEN
  DUP ARP-FIND ?DUP IF NIP CELL+ @ -1 ELSE ARP THEN ;

// ================================================================ IP and ICMP
VARIABLE IP-ID
VARIABLE IP-DATA   // what is behind the IP header of the packet in RXB, and how long it is
VARIABLE IP-LEN
VARIABLE PING-SEQ
VARIABLE PING-SEEN   // the last answer's number, and when it came
VARIABLE PING-TIME
: IP-OUT ( mac ip proto n -- )   // the n bytes at TXB + 36
  DUP 20 + TXB 18 + BH!  SWAP $4000 OR TXB 24 + BH!   // 64: so many routers at most
  $4500 TXB 16 + BH!  1 IP-ID +!  IP-ID @ TXB 20 + BH!  $4000 TXB 22 + BH!  0 TXB 26 + H!
  MY-IP @ TXB 28 + BW!  SWAP TXB 32 + BW!  TXB 16 + 20 0 SUM16 FOLD INVERT TXB 26 + H!
  SWAP $800 ETH-HEAD  34 + ETH-GO ;
: ICMP-OUT ( mac ip n -- )  0 TXB 38 + H!  TXB 36 + OVER 0 SUM16 FOLD INVERT TXB 38 + H!  1 SWAP IP-OUT ;
: ICMP-IN ( -- )
  IP-LEN @ 8 < IF EXIT THEN  IP-DATA @ IP-LEN @ 0 SUM16 FOLD $FFFF <> IF EXIT THEN
  IP-DATA @ C@ 0= IF   // an answer: ours?
    IP-DATA @ 4 + BH@ $F064 = IF IP-DATA @ 6 + BH@ PING-SEEN ! CYCLES PING-TIME ! THEN EXIT THEN
  IP-DATA @ C@ 8 =  RXB 32 + BW@ MY-IP @ =  AND IF TX-READY IF
    IP-DATA @ TXB 36 + IP-LEN @ MOVE  0 TXB 36 + H!  RXB 8 + MAC@ RXB 28 + BW@ IP-LEN @ ICMP-OUT THEN THEN ;

// ================================================================ UDP: a socket is a port of ours, with a queue of 8 datagrams
// +0 the port, 0: free, +8 the queue, +16 how many came, +24 how many were taken, +32 how many were lost
// a datagram: +0 its length, +8 and +16 from which IP address and port, +24 the bytes; 1536 bytes
CREATE SOCKETS 512 ALLOT   SOCKETS 512 ERASE   // 8 of 64 bytes
: SOCKET ( port -- s | 0 )  8 0 DO SOCKETS I 6 LSHIFT + 2DUP @ = IF NIP UNLOOP EXIT THEN DROP LOOP DROP 0 ;
: DATAGRAM ( s k -- a )  7 AND 1536 * SWAP 8 + @ + ;
: PSEUDO ( b n proto -- sum )   // of the addresses in the frame b, the protocol and the length n
  8 LSHIFT SWAP SWAB + SWAP 28 + 8 ROT SUM16 ;
: UDP-IN ( -- )
  IP-LEN @ 8 < IF EXIT THEN  IP-DATA @ 4 + BH@ DUP 8 IP-LEN @ 1+ WITHIN 0= IF DROP EXIT THEN   ( n )
  IP-DATA @ 6 + H@ IF IP-DATA @ OVER RXB OVER 17 PSEUDO SUM16 FOLD $FFFF <> IF DROP EXIT THEN THEN
  8 -  IP-DATA @ 2 + BH@ DUP 0= IF 2DROP EXIT THEN  SOCKET DUP 0= IF 2DROP EXIT THEN   ( n s )
  DUP 16 + @ OVER 24 + @ - 7 > IF 1 SWAP 32 + +! DROP EXIT THEN
  DUP >R DUP 16 + @ DATAGRAM  2DUP !  RXB 28 + BW@ OVER 8 + !  IP-DATA @ BH@ OVER 16 + !
  24 + SWAP IP-DATA @ 8 + -ROT MOVE  1 R> 16 + +! ;
VARIABLE 'TCP-IN   0 'TCP-IN !   // inet.fs
: IP-IN ( -- )
  RX-LEN @ 34 < RXB 16 + C@ 4 RSHIFT 4 <> OR IF EXIT THEN
  RXB 16 + C@ 15 AND 2 LSHIFT  RXB 18 + BH@   ( header's length, packet's )
  OVER 20 < 2 PICK 2 PICK > OR OVER RX-LEN @ 14 - > OR IF 2DROP EXIT THEN
  RXB 16 + 2 PICK 0 SUM16 FOLD $FFFF <>  RXB 22 + BH@ $3FFF AND OR IF 2DROP EXIT THEN   // damaged, or a fragment
  OVER - IP-LEN !  RXB 16 + + IP-DATA !
  RXB 32 + BW@ DUP MY-IP @ = SWAP TO-ALL? OR MY-IP @ 0= OR 0= IF EXIT THEN
  RXB 25 + C@ DUP 1 = IF DROP ICMP-IN ELSE DUP 17 = IF DROP UDP-IN ELSE 6 = IF 'TCP-IN @ ?DUP IF EXECUTE THEN THEN THEN THEN ;
: FRAME-IN ( -- )  RX-LEN @ 1514 > IF EXIT THEN  RXB 14 + BH@ DUP $806 = IF DROP ARP-IN ELSE $800 = IF IP-IN THEN THEN ;
: SERVES ( -- )  NETWORK ACTIVATE
  BEGIN  BEGIN ETH-TAKE DUP RX-LEN ! WHILE FRAME-IN PAUSE REPEAT  6 IRQ-ON 6 EVENT DUP EV-WAIT EV-NONE  AGAIN ;
COMPUTER-WORDLIST CURRENT !
: UDP-OPEN ( port -- s )   // port 0: any free one
  65535 AND DUP 0= IF DROP CYCLES 16383 AND 49152 + BEGIN DUP SOCKET WHILE 1+ 49152 OR 65535 AND REPEAT THEN
  DUP SOCKET ABORT" UDP: this port is open already"  0 SOCKET DUP 0= ABORT" UDP: 8 ports are open already"   ( port s )
  12288 ALLOCATE THROW OVER 8 + !  0 OVER 16 + ! 0 OVER 24 + ! 0 OVER 32 + !  TUCK ! ;
: UDP-CLOSE ( s -- )  DUP @ IF 0 OVER ! 8 + @ FREE THROW ELSE DROP THEN ;
: UDP? ( s -- f )  DUP 16 + @ SWAP 24 + @ <> ;   // has something come?
: UDP-LOST ( s -- a )  32 + ;   // variable: datagrams lost because 8 were waiting
SYSTEM-WORDLIST CURRENT !
VARIABLE U-IP
VARIABLE U-PORT
VARIABLE U-MAC
VARIABLE U-N
COMPUTER-WORDLIST CURRENT !
: UDP-SEND ( a n ip port s -- f )   // n bytes, 1472 at most; 0: nobody answers for this address. (That it arrives, UDP does not promise)
  >R 2>R 0 1472 LIMITED 2R> OVER IP>MAC 0= IF 2DROP 2DROP R> DROP 0 EXIT THEN
  TX-READY 0= IF DROP 2DROP 2DROP R> DROP 0 EXIT THEN
  U-MAC ! U-PORT ! U-IP ! U-N !   // from here on without a PAUSE
  TXB 44 + U-N @ MOVE  R> @ TXB 36 + BH!  U-PORT @ TXB 38 + BH!  U-N @ 8 + TXB 40 + BH!  0 TXB 42 + H!
  MY-IP @ TXB 28 + BW!  U-IP @ TXB 32 + BW!
  TXB 36 + U-N @ 8 + TXB OVER 17 PSEUDO SUM16 FOLD INVERT $FFFF AND ?DUP 0= IF $FFFF THEN TXB 42 + H!
  U-MAC @ U-IP @ 17 U-N @ 8 + IP-OUT -1 ;
: UDP-RECEIVE ( a n ms s -- ip port n' -1 | 0 )   // the next datagram, n bytes of it at most; 0: none within ms milliseconds
  SWAP MILLIS @ BEGIN 2 PICK UDP? 0= WHILE 2DUP SWAP LATE? IF 2DROP DROP 2DROP 0 EXIT THEN 1 MS REPEAT 2DROP   ( a n s )
  >R R@ R@ 24 + @ DATAGRAM  TUCK @ MIN  ( a d n' ) >R DUP 24 + ROT R@ MOVE  R>   ( d n' )
  OVER 8 + @ ROT 16 + @ ROT  1 R> 24 + +!  -1 ;

// ================================================================ on, off, ping
: IP ( a b c d -- ip )  SWAP 8 LSHIFT OR SWAP 16 LSHIFT OR SWAP 24 LSHIFT OR ;   // 192 168 1 10 IP
: .IP ( ip -- )  BASE @ SWAP DECIMAL  4 0 DO I IF '.' EMIT THEN DUP 24 RSHIFT 255 AND 0 <# #S #> TYPE 8 LSHIFT LOOP DROP  BASE ! ;
SYSTEM-WORDLIST CURRENT !
: CARD-MAC ( -- mac )   // 02: an address that nobody has sold; then the card's serial number
  $02F600000000 ['] SD-UP? WITH-CARD IF 0 13 9 DO 8 LSHIFT SD-CID I + C@ OR LOOP ELSE 1 THEN OR ;
COMPUTER-WORDLIST CURRENT !
: NET-OFF ( -- )  0 ETH W!  6 IRQ-OFF  NETWORK ?DUP IF HALT THEN ;
: NET-ON ( -- )   // waits for the cable, 5 seconds at most; then frames come and go
  ETH-CLOCK? 0= ABORT" Ethernet: no module"  NET-OFF
  PHY? 0= ABORT" Ethernet: the module does not answer"
  MILLIS @ BEGIN LINK? 0= WHILE DUP 5000 LATE? ABORT" Ethernet: no link, the cable?" 10 MS REPEAT DROP
  MILLIS @ BEGIN ETH 4 + W@ 8 AND 0= WHILE DUP 100 LATE? ABORT" Ethernet: the module does not send" PAUSE REPEAT DROP
  MY-MAC @ 0= IF CARD-MAC MY-MAC ! THEN  MY-MAC @ ETH 16 + !
  BEGIN ETH 8 + W@ WHILE 0 ETH 12 + W! REPEAT  0 ETH 32 + W! 0 ETH 36 + W!  ARPS 256 ERASE
  NET-TASK @ 0= IF ['] NETWORK UNNAMED NET-TASK ! THEN
  31 PHY@ 2 RSHIFT 3 AND 2 = 4 AND  $101 OR ETH W!  SERVES ;
: MY-IP! ( ip mask gateway -- )  MY-GATEWAY ! MY-MASK ! MY-IP ! ;
: PING? ( ip ms -- us -1 | 0 )   // how many microseconds the answer took; 0: none within ms milliseconds
  SWAP DUP IP>MAC 0= IF 2DROP 0 EXIT THEN  TX-READY 0= IF 2DROP DROP 0 EXIT THEN  SWAP   ( ms mac ip )
  PING-SEQ @ 1+ $FFFF AND PING-SEQ !  $800 TXB 36 + BH!  $F064 TXB 40 + BH!  PING-SEQ @ TXB 42 + BH!
  32 0 DO I 'a' + TXB 44 + I + C! LOOP  40 ICMP-OUT  CYCLES PING-SEQ @ ROT MILLIS @   ( t seq ms t' )
  BEGIN PING-SEEN @ 3 PICK = IF 2DROP DROP PING-TIME @ SWAP - 1000000 CPU-HZ */ -1 EXIT THEN
    2DUP SWAP LATE? 0= WHILE PAUSE REPEAT 2DROP 2DROP 0 ;
: PING ( ip -- )   // four times
  4 0 DO CR DUP .IP DUP 1000 PING? IF ." : " . ." us" ELSE ."  does not answer" THEN 100 MS LOOP DROP CR ;
: .NET ( -- )
  CR ." MAC " BASE @ HEX MY-MAC @ 0 <# # # # # # # # # # # # # #> TYPE BASE !
  ." , IP " MY-IP @ .IP ." , mask " MY-MASK @ .IP ." , gateway " MY-GATEWAY @ .IP ." , DNS " MY-DNS @ .IP
  CR ETH-CLOCK? IF LINK? IF ETH W@ 4 AND IF ." 100" ELSE ." 10" THEN ."  Mbit/s" ELSE ." no link" THEN ELSE ." no module" THEN
  ." , frames lost: " ETH 32 + W@ . ." damaged: " ETH 36 + W@ . CR ;

// ================================================================ DHCP: an address from the router
SYSTEM-WORDLIST CURRENT !
CREATE DH 600 ALLOT   // the message: what we send, then what came
VARIABLE DH-ID
VARIABLE DH-LEN
VARIABLE DH-END   // where the next option goes
: DH, ( c -- )  DH-END @ C! 1 DH-END +! ;
: DH-IP, ( ip code -- )  DH, 4 DH, 4 0 DO DUP 24 RSHIFT DH, 8 LSHIFT LOOP DROP ;
: DH-NEW ( type -- )   // 1 who gives addresses? 3 I take this one
  DH 600 ERASE  $1010600 DH BW!  DH-ID @ DH 4 + BW!  $8000 DH 10 + BH!   // the answer to all: we have no address yet
  MY-MAC @ DH 28 + MAC!  $63825363 DH 236 + BW!  DH 240 + DH-END !  53 DH, 1 DH, DH, ;
: DH-OUT ( s -- )  55 DH, 3 DH, 1 DH, 3 DH, 6 DH, 255 DH,  >R DH 300 $FFFFFFFF 67 R> UDP-SEND DROP ;
: DH-OPTION ( code -- a | 0 )   // the bytes of an option of the message that came
  DH DH-LEN @ + >R  DH 240 + BEGIN DUP 1+ R@ < WHILE   ( code a )
    DUP C@ 255 = IF R> DROP 2DROP 0 EXIT THEN
    DUP C@ IF 2DUP C@ = IF NIP DUP 1+ C@ OVER + 2 + R> > IF DROP 0 ELSE 2 + THEN EXIT THEN
      DUP 1+ C@ + 2 + ELSE 1+ THEN
  REPEAT R> DROP 2DROP 0 ;
: DH-NUMBER ( code -- u )  DH-OPTION ?DUP IF 0 4 0 DO 8 LSHIFT OVER I + C@ OR LOOP NIP ELSE 0 THEN ;
: DH-WAIT ( type s -- f )   // an answer of this type to our question, within a second
  MILLIS @ BEGIN DUP 1000 LATE? 0= WHILE
    DH 600 100 4 PICK UDP-RECEIVE IF DH-LEN ! 2DROP
      DH-LEN @ 243 > DH C@ 2 = AND DH 4 + BW@ DH-ID @ = AND  53 DH-OPTION ?DUP IF C@ 4 PICK = ELSE 0 THEN AND
      IF 2DROP DROP -1 EXIT THEN THEN
  REPEAT 2DROP DROP 0 ;
: DH-ASK ( s -- f )
  CYCLES $FFFFFFFF AND DH-ID !
  1 DH-NEW DUP DH-OUT  2 OVER DH-WAIT 0= IF DROP 0 EXIT THEN
  DH 16 + BW@ 54 DH-NUMBER  3 DH-NEW 54 DH-IP, 50 DH-IP,  DUP DH-OUT
  5 SWAP DH-WAIT DUP IF DH 16 + BW@ 1 DH-NUMBER 3 DH-NUMBER MY-IP!  6 DH-NUMBER ?DUP IF MY-DNS ! THEN THEN ;
COMPUTER-WORDLIST CURRENT !
: DHCP ( -- f )   // our address, mask and gateway from the net's DHCP server; four tries
  MY-IP @ MY-MASK @ MY-GATEWAY @  0 0 0 MY-IP!  68 UDP-OPEN
  4 0 DO DUP DH-ASK IF UDP-CLOSE 2DROP DROP -1 UNLOOP EXIT THEN LOOP  UDP-CLOSE MY-IP! 0 ;
FORTH-WORDLIST CURRENT !
