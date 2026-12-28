// playtest.fs: tests of PLAY (source/file.fb), an image of its own. test.py makes the files on the card (soundfiles) and compares what is heard
// (soundcheck: the order of the sounds here is the order there).

: TRY ( a n -- ior )  ['] EVALUATE CATCH DUP IF NIP NIP THEN ;
ALSO SYSTEM
S" FILES" NEW-VOLUME  1024 60 SET-RANGE SYSTEM  1100 200 SET-RANGE SOURCE  1400 6 SET-RANGE DIR  1500 100 SET-RANGE DATA
1024 LOAD
ONLY ALSO SYSTEM ALSO FILE
: BANKS# ( n -- )  SND-FILLS @ + BEGIN PAUSE DUP SND-FILLS @ <= UNTIL DROP ;

// ---------------------------------------------------------------- PLAY
1500 2 6896 -1 0 ADD-FILE a.wav   1502 1 344 -1 0 ADD-FILE b.wav   1503 1 668 -1 0 ADD-FILE c.wav   1504 1 444 -1 0 ADD-FILE d.wav
1505 1 1200 -1 0 ADD-FILE e.pcm   48000 2 SET-SIZE e.pcm   1506 1 100 -1 0 ADD-FILE f.wav   1507 1 100 -1 0 ADD-FILE g.wav   1508 1 100 -1 0 ADD-FILE h.wav
1509 8 32044 -1 0 ADD-FILE long.wav   1500 2 6894 -1 0 ADD-FILE x.mp3   1506 1 30 -1 0 ADD-FILE i.wav
T{ PLAY a.wav SND-UNDER SND-RING @ STEREO? -> 0 0 0 }T
: FREE# ( -- u )  FORTH-HEAP @ HEAP-SIZE ;   FREE# CONSTANT ALL
T{ PLAY c.wav PLAY d.wav FREE# ALL = -> -1 }T
T{ PLAY e.pcm S" PLAY i.wav" TRY -> -273 }T
T{ S" PLAY f.wav" TRY S" PLAY g.wav" TRY S" PLAY h.wav" TRY S" PLAY x.mp3" TRY S" PLAY nix" TRY FREE# ALL = -> -273 -273 -273 -273 -266 -1 }T
// a key stops it, and stays
T{ 'k' KEY-IN PLAY long.wav KEY SND-RING @ KEY? -> 'k' 0 0 }T
// in a task; another PLAY meanwhile; SND-STOP ends it
TASK ONE   VARIABLE N1
: BESIDE ( -- )  ONE ACTIVATE S" PLAY long.wav" EVALUATE 1 N1 ! ;
: STARTED ( -- )  BEGIN PAUSE SND-RING @ UNTIL ;
T{ 0 N1 ! BESIDE STARTED 2 BANKS# S" PLAY e.pcm" TRY SND-RING @ 0<> N1 @ 'k' KEY-IN 1 BANKS# KEY SND-RING @ 0<> N1 @ -> -2 -1 0 'k' -1 0 }T
: ENDED? ( -- )  BEGIN PAUSE N1 @ UNTIL ;
T{ SND-STOP ENDED? ONE TASK-ERROR HIS @ SND-RING @ PAUSE FREE# ALL = -> 0 0 -1 }T

// other rates; at the end, because from here on a sample may lie between two of the file's. b.wav is the last that test.py compares
T{ PLAY b.wav SAMPLE-RATE -> 48000 }T
T{ 44100 SAMPLE-RATE! PLAY e.pcm SAMPLE-RATE -> 44100 }T

CR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR
