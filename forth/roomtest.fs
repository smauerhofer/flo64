// roomtest.fs: more tests of the vocabulary FILE (filetest.fs), an image of its own: room for files, taking files and directories away. Behind
// them the bench types roomtyped.txt.

: TRY ( a n -- ior )  ['] EVALUATE CATCH DUP IF NIP NIP THEN ;
ALSO SYSTEM
S" FILES" NEW-VOLUME  1024 22 SET-RANGE SYSTEM  1100 200 SET-RANGE SOURCE  1400 6 SET-RANGE DIR  1500 100 SET-RANGE DATA
1024 LOAD
ONLY ALSO SYSTEM ALSO FILE
MKDIR music  MKDIR apps  MKDIR music/rock
1500 3 10000 -1 0 ADD-FILE music/a.mp3  1505 3 12288 -1 0 ADD-FILE music/rock/b.pix  1024 22 90112 2 0 ADD-FILE apps/file
T{ 2 18 FREE-RANGE 3 18 FREE-RANGE 92 21 FREE-RANGE 93 21 ' FREE-RANGE CATCH NIP NIP 1 2 FREE-RANGE 21 KIND-RANGE USED-END 0 KIND-RANGE USED-END -> 1503 1508 1508 -271 1100 1508 1100 }T
T{ S" DELETE music" TRY S" DELETE nix" TRY S" RMDIR music" TRY S" RMDIR music/a.mp3" TRY S" RMDIR nix" TRY S" RM music" TRY S" RM nix" TRY -> -269 -266 -270 -266 -266 -270 -266 }T
T{ DELETE music/a.mp3 S" OPEN music/a.mp3" TRY 3 18 FREE-RANGE CD music/rock RM b.pix 100 18 FREE-RANGE -> -266 1500 1500 }T
T{ RMDIR /music/rock HERE-DIR 1403 BLOCK W@ S" CD /music/rock" TRY CD / -> 1401 0 -266 }T
T{ MKDIR music/x CD music/x RM ../x HERE-DIR CD / S" CD music/x" TRY -> 1401 -266 }T

// a picture: 5 x 2 pixels
: PIXELS ( -- )  1520 BLOCK 4096 ERASE $00332211 1520 BLOCK 28 + W! UPDATE SAVE-BUFFERS ;
PIXELS  1520 1 1034 -1 0 ADD-FILE p.pix  5 2 SET-SIZE p.pix
: FILLED ( -- )  10 0 DO I 1+ 1520 BLOCK 1024 + I + C! LOOP UPDATE SAVE-BUFFERS ;   FILLED
T{ SHOW p.pix 0 0 P@ 4 0 P@ 5 0 P@ 0 1 P@ 4 1 P@ 0 2 P@ 7 PAL@ TARGET S-FMT @ -> 1 5 0 6 10 0 $FF112233 0 }T
T{ S" SHOW nix" TRY 1600 1 100 21 0 ADD-FILE x S" SHOW x" TRY RM x RM p.pix START-PALETTE 0 G-MODE -> -266 -273 }T

CR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR
