// soundtest.fs: tests of the sound (sound.fs), an image of its own. The bench keeps every sample that goes out; test.py compares them (soundcheck:
// the order of the sounds here is the order there).

: TRY ( a n -- ior )  ['] EVALUATE CATCH DUP IF NIP NIP THEN ;
ALSO SYSTEM

// ---------------------------------------------------------------- the registers
T{ 8 SOUND@ SOUND-OUT @ GAIN@ SAMPLE-RATE STEREO? TONE? -> 0 3 32768 32768 48000 0 0 }T
T{ 1 SOUND-TO 8 SOUND@ SOUND-ON 8 SOUND@ HDMI SOUND-TO 8 SOUND@ SPEAKER HDMI OR SOUND-TO 8 SOUND@ SOUND-OFF 8 SOUND@ -> 0 1 $10 $11 $10 }T
T{ -5 70000 GAIN GAIN@ 32768 DUP GAIN -> 0 65535 }T
T{ STEREO STEREO? 8 SOUND@ MONO STEREO? 8 SOUND@ -> -1 $30 0 $10 }T
T{ 1000 LOUDNESS ! 440 -1 TONE $10 SOUND@ $14 SOUND@ TONE? 0 0 TONE $10 SOUND@ $FFFF AND TONE? 100000 0 TONE $10 SOUND@ 0 0 TONE 40000 LOUDNESS ! 0 0 TONE $10 SOUND@
  8000 LOUDNESS ! -> $3E80037 $FFFFFF -1 0 0 $3E80001 $7FFF0000 }T
T{ BEEP $10 SOUND@ $14 SOUND@ 4790 > SOUND-OFF TONE? $14 SOUND@ 8 SOUND@ -> $1F40001B -1 0 0 $10 }T

// ---------------------------------------------------------------- what is heard: a tone, left half as loud
3 MS   16384 32768 GAIN  5000 LOUDNESS !
T{ 2400 2 NOTE TONE? -> 0 }T   32768 DUP GAIN   20 MS
T{ MILLIS @ 0 30 NOTE MILLIS @ SWAP - 30 33 WITHIN -> -1 }T
// samples, more than the queue holds
: L ( i -- n )  37 * $3FFF AND 1+ ;   : R ( i -- n )  11 * 1+ NEGATE ;
STEREO   : QUEUED ( n -- )  0 DO I L I R SAMPLE2 LOOP ;
: WAITS ( -- f )  150 QUEUED 4 SOUND@ 8 RSHIFT 60 > ;   T{ WAITS -> -1 }T   30 MS
MONO   : MONOS ( n -- )  0 DO I R SAMPLE LOOP ;   40 MONOS   20 MS

// ---------------------------------------------------------------- the ring
CREATE RING 4096 ALLOT   CREATE MANY 6000 ALLOT
: FILLED ( -- )  1500 0 DO I L I R >STEREO MANY I 4 * + W! LOOP ;   FILLED
T{ S" SND-ROOM" TRY S" RING 4000 SND-START" TRY S" RING 2048 SND-START" TRY S" RING 4 + 4096 SND-START" TRY SND-DONE? -> -2 -2 -2 -2 -1 }T
T{ RING 4096 SND-START SND-ROOM SND-EMPTY? SND-DONE? STEREO? 8 SOUND@ $1C SOUND@ -> 1023 -1 -1 -1 $3D 512 }T
T{ MANY 1500 SND-WRITE SND-DONE? SND-EMPTY? 5 6 SND-PUT2 $00080007 SND-PUT SND-WAIT SND-EMPTY? SND-UNDER -> 0 0 -1 0 }T
// a gap: 100 samples, silence, 50
: BANKS# ( n -- )  SND-FILLS @ + BEGIN PAUSE DUP SND-FILLS @ <= UNTIL DROP ;
T{ MANY 100 SND-WRITE 2 BANKS# SND-UNDER SND-DONE? MANY 50 SND-WRITE SND-WAIT SND-UNDER 412 - 512 /MOD 0 3 WITHIN -> 0 0 0 -1 }T
// the interrupt comes so late that both banks have been played: first the one that is waited for, here bank 1
: LATE ( -- )  1 BANKS# $20 $70001030 ! BEGIN PAUSE $18 SOUND@ $60 AND $60 = UNTIL ;
T{ RING 4096 SND-START LATE $18 SOUND@ 4 AND MANY 900 SND-WRITE $20 $70001028 ! SND-WAIT SND-UNDER -> 4 0 }T
T{ SND-STOP STEREO? 8 SOUND@ SND-DONE? S" SND-ROOM" TRY -> 0 $11 -1 -2 }T

// ---------------------------------------------------------------- other rates; at the end, because from here on a sample may lie between two
T{ 44100 SAMPLE-RATE! $0C SOUND@ SAMPLE-RATE 8000 SAMPLE-RATE! $0C SOUND@ SAMPLE-RATE 99999 SAMPLE-RATE! $0C SOUND@ 0 SAMPLE-RATE! $0C SOUND@ 48000 SAMPLE-RATE! -> 60211 44100 10923 8000 65536 1 }T
T{ 8000 SAMPLE-RATE! STEREO RING 4096 SND-START $1C SOUND@ SND-STOP STEREO? MONO 48000 SAMPLE-RATE! -> 85 -1 }T

CR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR
