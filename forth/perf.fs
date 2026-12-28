// perf.fs: the processor's performance counters (../cpu/perf.md; float.md, "PERF"). In the image as text; COLD compiles it behind float.fs.

COMPUTER-WORDLIST CURRENT !
$70004000 CONSTANT PERF-IO
: PERF-START ( -- )  7 PERF-IO W! ;   // all counters from 0; the interrupts' handlers are not counted
: PERF-STOP ( -- )  0 PERF-IO W! ;
: PERF@ ( n -- u )  8 * PERF-IO + @ ;   // counter n, 1 .. 21, in the order of .PERF
SYSTEM-WORDLIST CURRENT !
: PERF-NAME ( n -- a n )
  1- 8 * S" TICKS   STEPS   EMPTY   LUWAIT  XWAIT   MEMWAIT SLEEP    IMWAIT  DMWAIT  IOWAIT INSTRS  JUMPS   STACKS  LOADS   STORES  IMISS   DMISS   DWBACK  SFILL   SSPILL  INTRS   "
  DROP + 8 ;
: TENTHS ( u -- )  10 /MOD 8 U.R '.' EMIT 0 .R ;
FORTH-WORDLIST CURRENT !
: .PERF ( -- )   // the counts; the waits as parts of the ticks, too
  22 1 DO
    CR I PERF-NAME TYPE I PERF@ 14 U.R
    I 2 11 WITHIN IF I PERF@ 1000 1 PERF@ 1 MAX */ TENTHS ."  %" THEN
    I 11 = IF 1 PERF@ 7 PERF@ - 10 I PERF@ 1 MAX */ TENTHS ."  ticks each" THEN
  LOOP CR ;
: PERF ( i*x xt -- j*x )  PERF-START EXECUTE PERF-STOP .PERF ;   // runs a word and shows what it needed
