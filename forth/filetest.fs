// filetest.fs: the tests of the vocabulary FILE, the directories (source/file.fb), an image of its own. The bench puts source/file.fb on the
// card at block 1024. More of them: roomtest.fs, dirtest.fs.

: TRY ( a n -- ior )  ['] EVALUATE CATCH DUP IF NIP NIP THEN ;

// ---------------------------------------------------------------- FILE: a volume with small ranges; the start loads it from the range SYSTEM
ALSO SYSTEM
5000 NOW!
S" FILES" NEW-VOLUME  1024 22 SET-RANGE SYSTEM  1100 200 SET-RANGE SOURCE  1400 6 SET-RANGE DIR  1500 100 SET-RANGE DATA
T{ [DEFINED] FILE AUTOLOAD GET-ORDER GET-CURRENT -> 0 COMPUTER-WORDLIST FORTH-WORDLIST 2 FORTH-WORDLIST }T   ALSO SYSTEM
T{ HERE 1024 LOAD HERE = -> -1 }T   // a second LOAD does nothing
ONLY ALSO SYSTEM ALSO FILE
T{ S" ab  " -TRAILING NIP S"    " -TRAILING NIP S" " -TRAILING NIP S" a b" -TRAILING NIP -> 2 0 0 3 }T
T{ S" ab/c/" SLASH S" abc" SLASH S" " SLASH -> 2 -1 -1 }T
T{ S" a.b.Mp3" EXT>KIND S" x" EXT>KIND S" x.zzz" EXT>KIND S" .txt" EXT>KIND S" x." EXT>KIND -> 18 3 21 0 21 0 16 1 21 0 }T
T{ 18 3 FORMAT-NAME S" mp3" SAME-NAME? 18 9 FORMAT-NAME S" ?" SAME-NAME? 0 0 FORMAT-NAME S" -" SAME-NAME? 21 KIND-NAME S" binary" SAME-NAME? -> -1 -1 -1 -1 }T
// directories
T{ VOL 12 + W@ ROOT-DIR ROOT-DIR VOL 12 + W@ HERE-DIR -> 0 1400 1400 1400 1400 }T
T{ S" MKDIR music" TRY S" MKDIR apps" TRY S" MKDIR music/rock" TRY -> 0 0 0 }T
T{ S" MKDIR MUSIC" TRY S" MKDIR nix/a" TRY S" MKDIR " TRY S" MKDIR .." TRY S" MKDIR music/." TRY -> -268 -266 -16 -16 -16 }T
T{ S" MKDIR a23456789012345678901234567890123" TRY S" CD nix" TRY S" CD " TRY -> -19 -266 -16 }T
EMPTY-BUFFERS
T{ CD music/ROCK HERE-DIR CD .. HERE-DIR CD / HERE-DIR CD.. HERE-DIR CD .. HERE-DIR -> 1403 1401 1400 1400 1400 }T
T{ CD music CD ../apps/./../music/rock HERE-DIR CD /music/ HERE-DIR CD . HERE-DIR CD / -> 1403 1401 1401 }T
T{ 1403 DIR-UP 1401 DIR-UP 1400 DIR-UP 1403 BLOCK 56 + C@ 1403 BLOCK 44 + W@ -> 1401 1400 1400 3 1 }T
T{ 1402 DIR-EMPTY? 1401 DIR-EMPTY? -> -1 0 }T
// files
T{ 1024 22 90112 2 0 ADD-FILE apps/file OPEN /apps/FILE -> 1024 22 90112 2 0 }T
T{ 1500 3 10000 -1 0 ADD-FILE music/a.mp3 1505 3 12288 -1 0 ADD-FILE music/rock/b.pix EMPTY-BUFFERS OPEN music/a.mp3 OPEN music/rock/b.pix -> 1500 3 10000 18 3 1505 3 12288 17 1 }T
T{ S" music/a.mp3" (OPEN) E-TIME W@ 5000 - 0 5 WITHIN S" music/a.mp3" (OPEN) 11 + C@ -> -1 BL }T
T{ S" 1 1 1 0 0 ADD-FILE music/A.MP3" TRY S" OPEN music/b" TRY S" CD music/a.mp3" TRY S" MKDIR music/a.mp3/x" TRY S" 1 1 1 0 0 ADD-FILE " TRY -> -268 -266 -266 -266 -16 }T
T{ 320 200 SET-SIZE music/rock/b.pix EMPTY-BUFFERS S" music/rock/b.pix" (OPEN) DUP E-W W@ SWAP E-H W@ -> 320 200 }T
VARIABLE N1   : ONE+ ( e -- )  DROP 1 N1 +! ;   T{ ' ONE+ EACH-ENTRY N1 @ -> 6 }T

CR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR
