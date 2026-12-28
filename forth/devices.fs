// devices.fs: the serial ports UART1 to 8, SPI, I2C, the timers 1 to 3, the interrupt inputs (devices.md). In the image as text; COLD compiles
// it behind blocks.fs. One handler in forth.s (irq_event) serves the ports, the timers and the inputs.

// ================================================================ what the handler tells
// EVENT (tasks.fs) of interrupt k: +0 how often it came (a port: how many bytes), +8 the task that waits for it, +16 how many of them the
// program has seen, +24 a port: the bytes that were lost. The records of the SPI and I2C buses only say which task has the bus.
SYSTEM-WORDLIST CURRENT !
: LIMITED ( n lo hi -- n )  2 PICK -ROT 1+ WITHIN 0= IF -24 THROW THEN ;
: EV-NEW? ( a -- f )  DUP @ SWAP 16 + @ <> ;
: EV-SEEN? ( a -- f )  DUP @ OVER 16 + @ OVER <> -ROT SWAP 16 + ! ;   // new since it was asked the last time?
: EV-WAIT ( a -- )   // the task sleeps until something is new
  UP@ OVER CELL+ !  BEGIN 0 STATUS ! DUP EV-NEW? 0= WHILE PAUSE REPEAT 1 STATUS !  0 SWAP CELL+ ! ;
: EV-NONE ( a -- )  DUP @ SWAP 16 + ! ;
COMPUTER-WORDLIST CURRENT !
: IRQ-ON ( k -- )  1 SWAP LSHIFT $70001028 ! ;   // interrupt k may come
: IRQ-OFF ( k -- )  1 SWAP LSHIFT $70001030 ! ;

// ================================================================ the serial ports, n = 1 .. 8 (../uart/uart.md)
: UART-IO ( n -- a )  1 8 LIMITED 12 LSHIFT $70010000 + ;   // DATA, STATUS, DIV, CTRL
SYSTEM-WORDLIST CURRENT !
: UART-EV ( n -- a )  1 8 LIMITED 14 + EVENT ;
COMPUTER-WORDLIST CURRENT !
: UART-STATUS ( n -- x )  UART-IO 4 + W@ ;
: UART-LOST ( n -- a )  UART-EV 24 + ;   // variable: bytes lost because the queue was full
: UART-FLUSH ( n -- )  BEGIN DUP UART-STATUS 4 AND 0= WHILE PAUSE REPEAT DROP ;   // until all is sent
: UART-BAUD ( u n -- )
  DUP UART-FLUSH  SWAP CPU-HZ 16 * OVER 2/ + SWAP /  256 MAX $FFFFF MIN  SWAP UART-IO 8 + W! ;
: UART-CLOSE ( n -- )  0 SWAP UART-IO 12 + W! ;   // receives no longer; what is in the queue stays
: UART-OPEN ( u n -- )   // u baud; the queue is empty
  DUP UART-CLOSE  TUCK UART-BAUD  BEGIN DUP UART-IO W@ 0= UNTIL  $18 OVER UART-IO 4 + W!
  DUP UART-EV EV-NONE  0 OVER UART-LOST !  DUP 14 + IRQ-ON  1 SWAP UART-IO 12 + W! ;
: UART-KEY? ( n -- f )  UART-EV EV-NEW? ;
: UART-KEY ( n -- c )   // the next byte; the task sleeps until there is one
  DUP UART-EV DUP EV-WAIT 16 + DUP @  ROT 1- 12 LSHIFT $3BF08000 +  OVER 4095 AND + C@  -ROT 1+ SWAP ! ;
: UART-EMIT ( c n -- )  BEGIN DUP UART-STATUS 2 AND WHILE PAUSE REPEAT UART-IO W! ;
: UART-TYPE ( a u n -- )  -ROT 0 ?DO COUNT 2 PICK UART-EMIT LOOP 2DROP ;
: UART-CR ( n -- )  13 OVER UART-EMIT 10 SWAP UART-EMIT ;
: UART-TERM ( n -- )   // a terminal: what comes is shown, the keys are sent; Ctrl-X ends it
  BEGIN
    BEGIN DUP UART-KEY? WHILE DUP UART-KEY EMIT REPEAT
    KEY? IF KEY DUP 24 = IF 2DROP EXIT THEN OVER UART-EMIT THEN  PAUSE
  AGAIN ;

// ================================================================ SPI, bus 0 and 1 (../spi/spi.md)
// a device: +0 its bus's registers, +8 CTRL without the chip select, +16 DIV, +24 which task has the bus
: SPI-DEVICE ( hz mode dev bus "name" -- )   // name: ( -- d ). hz: at most so fast; dev 0 .. 7
  0 1 LIMITED >R  0 7 LIMITED  SWAP 0 3 LIMITED 4 LSHIFT OR  SWAP 2* CPU-HZ 1- SWAP U/ 65535 MIN  SWAP
  CREATE  R@ 12 LSHIFT $70008000 + ,  ,  ,  R> 10 + EVENT CELL+ , ;
SYSTEM-WORDLIST CURRENT !
: SPI-QUIET ( io -- )  BEGIN DUP 16 + W@ 4 AND OVER W@ OR WHILE PAUSE REPEAT DROP ;   // nothing under way, nothing received is left
: SPI-CTRL! ( x io -- )  DUP SPI-QUIET TUCK 20 + W! SPI-QUIET ;
: SPI-GET ( io -- c )  BEGIN DUP W@ ?DUP UNTIL NIP 255 AND ;
COMPUTER-WORDLIST CURRENT !
: SPI-SELECT ( d -- )   // its bus is this task's, and its chip select is on
  DUP 24 + @ GET  DUP @ SPI-QUIET  DUP 16 + @ OVER @ 24 + W!  DUP 8 + @ 8 OR SWAP @ SPI-CTRL! ;
: SPI-RELEASE ( d -- )  DUP 8 + @ OVER @ SPI-CTRL!  24 + @ RELEASE ;
: SPI-SWAP ( c d -- c' )  @ TUCK W! SPI-GET ;   // a byte out, a byte in
: SPI-SEND ( a n d -- )   // what comes in is not kept
  DUP >R 8 + @ $48 OR R@ @ SPI-CTRL!  R@ @ -ROT
  0 ?DO COUNT 2 PICK BEGIN DUP 16 + W@ 2 AND WHILE PAUSE REPEAT W! LOOP 2DROP
  R@ 8 + @ 8 OR R> @ SPI-CTRL! ;
: SPI-RECEIVE ( a n d -- )   // $FF goes out
  @ -ROT BEGIN DUP 0> WHILE   ( io a n )
    DUP 65535 MIN  3 PICK DUP SPI-QUIET 2DUP 28 + W! DROP  TUCK - SWAP
    0 DO SWAP 2 PICK SPI-GET OVER C! 1+ SWAP LOOP
  REPEAT 2DROP DROP ;

// ================================================================ I2C (../i2c/i2c.md): dev is the device's address 0 .. 127 on bus 0; dev I2C1: on bus 1
: I2C1 ( dev -- dev' )  128 OR ;
SYSTEM-WORDLIST CURRENT !
: I2C-IO ( dev -- io )  7 RSHIFT 1 AND 12 LSHIFT $7000A000 + ;
: I2C-OWNER ( dev -- a )  7 RSHIFT 1 AND 12 + EVENT CELL+ ;
: I2C-CMD ( x io -- )  BEGIN DUP 8 + W@ 2 AND WHILE PAUSE REPEAT W! ;
: I2C-BEGIN ( dev -- io )  DUP I2C-OWNER GET  I2C-IO $38 OVER 8 + W! ;
: I2C-END ( dev -- f )   // the transfer has ended with its STOP; f: every byte was acknowledged
  DUP I2C-IO 8 + BEGIN DUP W@ 32 AND 0= WHILE PAUSE REPEAT W@ 24 AND 0=  SWAP I2C-OWNER RELEASE ;
: I2C-ADDR ( dev rw -- x )  SWAP 127 AND 2* OR $300 OR ;   // START and the address
: I2C-OUT ( a n io -- )   // n bytes, the last with STOP
  BEGIN OVER WHILE  >R 1- OVER C@ $200 OR OVER 0= $1000 AND OR R@ I2C-CMD SWAP 1+ SWAP R>  REPEAT 2DROP DROP ;
: I2C-BYTE ( io -- c )   // the next one received; after a failure 0
  BEGIN DUP 4 + W@ DUP 256 AND IF NIP 255 AND EXIT THEN DROP  DUP 8 + W@ 24 AND IF DROP 0 EXIT THEN  PAUSE AGAIN ;
: I2C-IN ( io a n -- )   // n bytes, 16 at a time, the last with NACK and STOP
  BEGIN DUP WHILE  DUP 16 MIN
    DUP 0 DO OVER I 1+ = $1800 AND $600 OR 4 PICK I2C-CMD LOOP
    0 DO 2 PICK I2C-BYTE 2 PICK C! 1- SWAP 1+ SWAP LOOP
  REPEAT 2DROP DROP ;
COMPUTER-WORDLIST CURRENT !
: I2C? ( dev -- f )  DUP I2C-BEGIN OVER 0 I2C-ADDR $1000 OR SWAP I2C-CMD I2C-END ;   // does it answer?
: I2C-SEND ( a n dev -- f )   // n bytes to the device
  OVER 1 < IF NIP NIP I2C? EXIT THEN
  DUP >R I2C-BEGIN  R@ 0 I2C-ADDR OVER I2C-CMD  I2C-OUT  R> I2C-END ;
: I2C-RECEIVE ( a n dev -- f )   // n bytes from it
  OVER 1 < IF NIP NIP I2C? EXIT THEN
  DUP >R I2C-BEGIN  R@ 1 I2C-ADDR OVER I2C-CMD  -ROT I2C-IN  R> I2C-END ;
: I2C-WRITE ( a n reg dev -- f )   // n bytes into its registers, from reg on
  DUP >R I2C-BEGIN  R@ 0 I2C-ADDR OVER I2C-CMD
  SWAP 255 AND $200 OR 2 PICK 1 < $1000 AND OR OVER I2C-CMD  OVER 0> IF I2C-OUT ELSE 2DROP DROP THEN  R> I2C-END ;
: I2C-READ ( a n reg dev -- f )   // n bytes from its registers, from reg on
  2 PICK 1 < IF NIP NIP NIP I2C? EXIT THEN
  DUP >R I2C-BEGIN  R@ 0 I2C-ADDR OVER I2C-CMD  SWAP 255 AND $200 OR OVER I2C-CMD
  R@ 1 I2C-ADDR OVER I2C-CMD  -ROT I2C-IN  R> I2C-END ;
: I2C-SPEED ( hz bus -- )   // hz at most
  0 1 LIMITED 7 LSHIFT DUP I2C-OWNER GET  SWAP 4 * CPU-HZ OVER + 1- SWAP U/ 1 MAX 65535 MIN  OVER I2C-IO 16 + W!  I2C-OWNER RELEASE ;
: I2C-RESET ( bus -- )   // frees a bus that a device holds: nine clocks and a STOP
  0 1 LIMITED 7 LSHIFT DUP I2C-BEGIN 256 SWAP 12 + W! I2C-END DROP ;

// ================================================================ the timers, n = 1 .. 3 (../timer/timer.md); timer 0 is the kernel's
SYSTEM-WORDLIST CURRENT !
: TIMER-IO ( n -- a )  1 3 LIMITED 4 LSHIFT $70002000 + ;
: TIMER-IRQ ( n -- k )  1 3 LIMITED DUP 1 = IF DROP 3 ELSE 21 + THEN ;
: TIMER-EV ( n -- a )  TIMER-IRQ EVENT ;
COMPUTER-WORDLIST CURRENT !
: TIMER-STOP ( n -- )  DUP TIMER-IRQ IRQ-OFF  TIMER-IO 0 OVER W! 3 SWAP 12 + W! ;
: TIMER-START ( us n -- )   // a period of us microseconds, from now on, again and again; 500 ticks at least
  DUP TIMER-STOP  SWAP CPU-HZ 1000000 */ 500 MAX $FFFFFFFF MIN  OVER TIMER-IO 4 + W!
  DUP TIMER-EV 0 OVER ! EV-NONE  DUP TIMER-IRQ IRQ-ON  3 SWAP TIMER-IO W! ;
: TIMER@ ( n -- u )  TIMER-EV @ ;   // the periods since TIMER-START
: TIMER? ( n -- f )  TIMER-EV EV-SEEN? ;   // has one ended since this was asked the last time?
: TIMER-WAIT ( n -- )  TIMER-EV DUP EV-WAIT EV-SEEN? DROP ;   // the task sleeps until one ends

// ================================================================ the interrupt inputs, n = 0 .. 17 (../extint/extint.md)
: XINT@ ( -- x )  $7000C000 W@ ;   // bit n: input n is high
SYSTEM-WORDLIST CURRENT !
VARIABLE XINT-LIVE   // bit n: XINT-ON
: XINT-IRQ ( n -- k )  0 17 LIMITED 32 + ;
: XINT-EV ( n -- a )  XINT-IRQ EVENT ;
: BIT-IN ( x f n -- x' )  1 SWAP LSHIFT ROT OVER INVERT AND -ROT SWAP 0<> AND OR ;   // x with bit n set (f) or cleared
COMPUTER-WORDLIST CURRENT !
: XINT-OFF ( n -- )  DUP XINT-IRQ IRQ-OFF  XINT-LIVE @ 0 ROT BIT-IN XINT-LIVE ! ;
: XINT-MODE ( mode n -- )   // when it asks: 0 at a falling edge, 1 a rising one, 2 while it is low, 3 while it is high; then XINT-ON
  DUP XINT-OFF  SWAP 0 3 LIMITED SWAP
  $70001010 @ 2 PICK 2 AND 0= 2 PICK XINT-IRQ BIT-IN $70001010 !
  $7000C008 W@ -ROT SWAP 1 AND SWAP BIT-IN $7000C008 W! ;
: XINT-FILTER ( f n -- )  DUP XINT-OFF  $7000C004 W@ -ROT BIT-IN $7000C004 W! ;   // f: debounced, for switches
: XINT-ON ( n -- )   // from now on
  DUP XINT-EV EV-NONE  1 OVER XINT-IRQ LSHIFT $70001000 !  XINT-LIVE @ -1 2 PICK BIT-IN XINT-LIVE !  XINT-IRQ IRQ-ON ;
: XINT? ( n -- f )   // did it ask since this was asked the last time?
  DUP XINT-EV EV-SEEN? IF DROP -1 EXIT THEN   // (by level the handler switched it off, until the device is served: until now)
  DUP XINT-LIVE @ SWAP RSHIFT 1 AND IF XINT-IRQ IRQ-ON ELSE DROP THEN 0 ;
: XINT-WAIT ( n -- )  BEGIN DUP XINT? 0= WHILE DUP XINT-EV EV-WAIT REPEAT DROP ;   // the task sleeps until it asks

// ================================================================ the time: a DS3231 on I2C bus 0
SYSTEM-WORDLIST CURRENT !
$68 CONSTANT RTC-DEV
CREATE RTC-BUF 8 ALLOT   // its registers from 0 on: seconds, minutes, hours, day of the week, day, month, year, in BCD
: BCD> ( x -- u )  DUP 4 RSHIFT 10 * SWAP 15 AND + ;
: >BCD ( u -- x )  10 /MOD 4 LSHIFT OR ;
: RTC-BYTE ( i mask -- u )  SWAP RTC-BUF + C@ AND BCD> ;
: HOUR> ( x -- hour )  DUP 64 AND 0= IF 63 AND BCD> EXIT THEN  DUP 31 AND BCD> 12 MOD SWAP 32 AND IF 12 + THEN ;   // 64: with AM and PM
COMPUTER-WORDLIST CURRENT !
: RTC@ ( -- secs -1 | 0 )   // as NOW; 0: it does not answer
  RTC-BUF 7 0 RTC-DEV I2C-READ 0= IF 0 EXIT THEN
  4 63 RTC-BYTE 5 31 RTC-BYTE 6 255 RTC-BYTE 2000 + RTC-BUF 5 + C@ 128 AND IF 100 + THEN DATE>DAYS 24 *
  RTC-BUF 2 + C@ HOUR> + 60 * 1 127 RTC-BYTE + 60 * 0 127 RTC-BYTE + -1 ;
: RTC! ( secs -- f )   // f: it answered. Its square wave of 1 Hz is on
  86400 /MOD  DUP 2 + 7 MOD 1+ RTC-BUF 3 + C!
  DAYS>DATE 2000 - 100 /MOD 1 AND 7 LSHIFT SWAP >BCD RTC-BUF 6 + C!  SWAP >BCD OR RTC-BUF 5 + C!  >BCD RTC-BUF 4 + C!
  60 /MOD 60 /MOD >BCD RTC-BUF 2 + C!  >BCD RTC-BUF 1+ C!  >BCD RTC-BUF C!
  RTC-BUF 7 0 RTC-DEV I2C-WRITE  0 RTC-BUF H!  RTC-BUF 2 $0E RTC-DEV I2C-WRITE AND ;   // CONTROL, STATUS: its time is right
: RTC-OK? ( -- f )  RTC-BUF 1 $0F RTC-DEV I2C-READ RTC-BUF C@ 128 AND 0= AND ;   // it answers, and it has not stood still since it was set
: RTC-LOAD ( -- f )  RTC-OK? IF RTC@ IF NOW! -1 EXIT THEN THEN 0 ;   // NOW from it; COLD does it
: RTC-TEMP ( -- n )   // quarters of a degree Celsius
  RTC-BUF 2 $11 RTC-DEV I2C-READ DROP  RTC-BUF C@ DUP 128 AND 2* - 4 *  RTC-BUF 1+ C@ 6 RSHIFT + ;
SYSTEM-WORDLIST CURRENT !
: SET-NOW ( secs -- )  DUP NOW! RTC! DROP ;
COMPUTER-WORDLIST CURRENT !
: TIME&DATE ( -- sec min hour day month year )  NOW 86400 /MOD >R 60 /MOD 60 /MOD R> DAYS>DATE ;
: TIME! ( sec min hour -- )  60 * + 60 * + NOW 86400 / 86400 * + SET-NOW ;   // the clock's too
: DATE! ( day month year -- )  DATE>DAYS 86400 * NOW 86400 MOD + SET-NOW ;
RTC-LOAD DROP
FORTH-WORDLIST CURRENT !
