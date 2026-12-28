// sound.fs: tones, samples, sounds without gaps (sound.md). In the image as text; COLD compiles it behind graphics.fs. The sound unit:
// ../audio/audio.md; its interrupt is in forth.s: it fills the banks from the ring.

SYSTEM-WORDLIST CURRENT !
$70005000 CONSTANT SOUND-IO   // the registers, 32 bits each
$70030000 CONSTANT SND-BANKS   // two of 16 KB: write only
: SOUND@ ( off -- x )  SOUND-IO + W@ ;
: SOUND! ( x off -- )  SOUND-IO + W! ;
: SOUND-CTRL ( on off -- )  8 SOUND@ SWAP INVERT AND OR 8 SOUND! ;   // bits of CTRL to 1, others to 0
0 8 SOUND!   0 $14 SOUND!   $80008000 $24 SOUND!   $10000 $0C SOUND!   // after COLD: silent, the volume 1.0, 48,000 samples a second

COMPUTER-WORDLIST CURRENT !
// ================================================================ where to, how loud
1 CONSTANT SPEAKER   2 CONSTANT HDMI
VARIABLE SOUND-OUT   3 SOUND-OUT !   // SPEAKER, HDMI or both
: SOUND-ON ( -- )  SOUND-OUT @ DUP 1 AND SWAP 2 AND 3 LSHIFT OR $11 SOUND-CTRL ;
: SOUND-OFF ( -- )  0 $14 SOUND!  0 1 SOUND-CTRL ;   // the tone's end, the amplifier off; the HDMI cable goes on, silent
: SOUND-TO ( n -- )  3 AND SOUND-OUT !  8 SOUND@ $11 AND IF SOUND-ON THEN ;
: GAIN ( l r -- )   // for all of the sound: 32768 is 1.0, 65535 almost 2
  0 MAX $FFFF MIN 16 LSHIFT SWAP 0 MAX $FFFF MIN OR $24 SOUND! ;
: GAIN@ ( -- l r )  $24 SOUND@ DUP $FFFF AND SWAP 16 RSHIFT ;

// ================================================================ the tone
VARIABLE LOUDNESS   8000 LOUDNESS !   // its height: 0 .. 32767
: TONE ( hz ms -- )   // the program goes on; hz 0: silence; ms below 0: until the next one
  SOUND-ON  DUP 0< IF DROP $FFFFFF ELSE 48 * $FFFFFE MIN THEN SWAP
  DUP 0> IF DUP 48000 + SWAP 2* / 1 MAX $FFFF MIN ELSE DROP 0 THEN
  0 $14 SOUND!  LOUDNESS @ 0 MAX 32767 MIN 16 LSHIFT OR $10 SOUND!  $14 SOUND! ;
: TONE? ( -- f )  4 SOUND@ 16 AND 0<> ;   // does it still sound?
: NOTE ( hz ms -- )   // and waits for its end; hz 0: a rest
  0 MAX OVER 0> IF TONE BEGIN TONE? WHILE PAUSE REPEAT ELSE TUCK TONE MS THEN ;
: BEEP ( -- )  880 100 TONE ;

// ================================================================ samples, one by one: the queue holds 64
: SAMPLE-RATE! ( hz -- )  1 MAX 48000 MIN  16 LSHIFT 24000 + 48000 / $0C SOUND! ;   // for the queue and the ring
: SAMPLE-RATE ( -- hz )  $0C SOUND@ 48000 * $8000 + 16 RSHIFT ;
: STEREO ( -- )  32 0 SOUND-CTRL ;   : MONO ( -- )  0 32 SOUND-CTRL ;
: STEREO? ( -- f )  8 SOUND@ 32 AND 0<> ;
SYSTEM-WORDLIST CURRENT !
: >STEREO ( l r -- x )  16 LSHIFT SWAP $FFFF AND OR $FFFFFFFF AND ;
: QUEUE! ( x -- )  BEGIN 4 SOUND@ 2 AND WHILE PAUSE REPEAT 0 SOUND! ;   // waits while it is full
COMPUTER-WORDLIST CURRENT !
: SAMPLE ( n -- )  DUP >STEREO QUEUE! ;   // -32768 .. 32767, for both sides (SOUND-ON first)
: SAMPLE2 ( l r -- )  >STEREO QUEUE! ;   // (STEREO first)

// ================================================================ the ring: stereo samples of 32 bits; the interrupt takes them
SYSTEM-WORDLIST CURRENT !
SND-VARS      CONSTANT SND-RING   // its address, 0: none
SND-VARS  8 + CONSTANT SND-MASK   // its size - 1
SND-VARS 16 + CONSTANT SND-HEAD   // where the next sample goes; and where the interrupt takes one
SND-VARS 24 + CONSTANT SND-TAIL
SND-VARS 32 + CONSTANT SND-MISSED
SND-VARS 40 + CONSTANT SND-GAP   // samples of silence that count when the sound goes on; -1: nothing was there yet
SND-VARS 48 + CONSTANT SND-FILLS   // how many times a bank was filled, and the last one that had samples
SND-VARS 56 + CONSTANT SND-LAST
VARIABLE WAS-STEREO
COMPUTER-WORDLIST CURRENT !
: SND-STOP ( -- )   // at once
  SND-RING @ IF 0 $0C WAS-STEREO @ 0= $20 AND OR SOUND-CTRL  0 SND-RING ! THEN ;
: SND-START ( a u -- )   // the ring: u bytes at a, a power of 2; empty, so silent. A bank lasts 10.7 ms
  DUP 4096 U< OVER DUP 1- AND OR  2 PICK 7 AND OR ABORT" SND-START: a power of 2 from 4096 on, at a cell"
  SND-STOP  1- SND-MASK ! SND-RING !  0 SND-HEAD ! 0 SND-TAIL ! 0 SND-MISSED ! -1 SND-GAP ! 0 SND-FILLS ! -2 SND-LAST !
  STEREO? WAS-STEREO !  STEREO  $0C SOUND@ 7 RSHIFT 16 MAX DUP $1C SOUND!
  0 DO 0 SND-BANKS I 4 * + 2DUP W! $4000 + W! LOOP
  $68 $18 SOUND!  3 $20 SOUND!  SOUND-ON  1 5 LSHIFT $70001028 !  $0C 0 SOUND-CTRL ;
: SND-ROOM ( -- n )   // how many samples it takes now
  SND-RING @ 0= ABORT" no SND-START"  SND-TAIL @ SND-HEAD @ - 4 - SND-MASK @ AND 2 RSHIFT ;
: SND-PUT ( x -- )   // a stereo sample: left in the bits 15 .. 0, right above; waits while the ring is full
  BEGIN SND-ROOM 0= WHILE PAUSE REPEAT
  SND-HEAD @ TUCK SND-RING @ + W!  4 + SND-MASK @ AND SND-HEAD ! ;
: SND-PUT2 ( l r -- )  >STEREO SND-PUT ;
: SND-WRITE ( a n -- )   // n of them from memory
  BEGIN DUP 0> WHILE
    SND-ROOM ?DUP IF
      OVER MIN  SND-MASK @ 1+ SND-HEAD @ - 2 RSHIFT MIN >R
      OVER SND-HEAD @ SND-RING @ + R@ 4 * MOVE
      SND-HEAD @ R@ 4 * + SND-MASK @ AND SND-HEAD !
      R@ - SWAP R> 4 * + SWAP
    ELSE PAUSE THEN
  REPEAT 2DROP ;
: SND-EMPTY? ( -- f )  SND-HEAD @ SND-TAIL @ = ;
: SND-DONE? ( -- f )  SND-EMPTY? SND-FILLS @ SND-LAST @ - 1 > AND  SND-RING @ 0= OR ;   // all of it has been heard
: SND-WAIT ( -- )  BEGIN SND-DONE? 0= WHILE PAUSE REPEAT -1 SND-GAP ! ;   // (what comes next is another sound)
: SND-UNDER ( -- n )  SND-MISSED @ ;   // samples of silence in the middle: the ring was empty too early

FORTH-WORDLIST CURRENT !
