# Floats and PERF

`float.fs` and `perf.fs`, part of the kernel: COLD compiles them. Tried in simulation only.

A float is a 64-bit number (IEEE 754 double; about 16 digits, from 5E-324 to 1.8E308) in **one cell of the parameter stack**. There is
no float stack: `DUP`, `SWAP`, `@`, `!`, `,`, `CONSTANT`, `VARIABLE` and `LIT` are for floats too. A whole number is not a float: `2 3 F*` is wrong,
`2E 3E F*` right.

    2E FSQRT F.                 1.4142135623730951
    : AREA ( r -- r )  DUP F* PI F* ;
    2.5E AREA F.                19.634954084936208

## In and out

With an `E`, and if `BASE` is ten, a number is a float: `1E`, `1.5E0`, `-2E`, `.5e-3`. `1.5` without an `E` is a double number, as ever.
In `HEX` there are no floats, as E is a digit.

| word | what |
|---|---|
| `>FLOAT` ( a n -- r -1 \| 0 ) | text as a float, the `E` may be missing; only spaces: 0. 0: no number, or too big |
| `F.` ( r -- ) | `0.00125` `1250.`; below 1E-7 and from 1E21 on as `FS.` |
| `FS.` ( r -- ) | `1.25E-3` |
| `F.R` ( r w -- ) | as `F.`, at the right of w characters, without the space |
| `PRECISION` ( -- a ) | a variable: how many digits are shown at most, 1 to 17; 17 at the start |

Reading gives the float nearest to the text, however many digits it has. Printing shows 15 digits, and 16 or 17 only if a float could not be told from its
neighbours otherwise; zeros at the end are left out. So `0.1E F.` shows `0.1`, and what `F.` shows reads back as the same float
(unless `PRECISION` is smaller). Infinity and NaN are shown as `inf`, `-inf`, `nan`.

## Calculating

One instruction each, so they are copied into the word that uses them:

| words | what |
|---|---|
| `F+ F- F* F/` `FMIN FMAX` ( r1 r2 -- r ) | |
| `FSQRT FNEGATE FABS` ( r -- r ) | |
| `FMA` ( r1 r2 r3 -- r ) | r1 * r2 + r3, rounded only once |
| `F< F> F= F<> F<= F>=` ( r1 r2 -- f ), `F0< F0=` ( r -- f ) | with a NaN all are false but `F<>` |
| `S>F` ( n -- r ), `F>S` ( r -- n ) | whole number to float; back, towards 0 |
| `SF@` ( a -- r ), `SF!` ( r a -- ) | a float of 32 bits in memory |

In FORTH:

| words | what |
|---|---|
| `FLOOR FCEIL FROUND FTRUNC` ( r -- r ) | to a whole float: down, up, to the nearest (a half to the even one), towards 0 |
| `FSIN FCOS FTAN` ( r -- r ), `FSINCOS` ( r -- sin cos ) | r in radians, however large |
| `FASIN FACOS FATAN` ( r -- r ), `FATAN2` ( y x -- r ) | the angle; `FATAN2`: of the point x y, -pi to pi |
| `FEXP FLN` ( r -- r ) | e to the r, the natural logarithm |
| `FALOG FLOG` ( r -- r ) | 10 to the r, the logarithm to base ten |
| `F**` ( r1 r2 -- r ) | r1 to the r2; a negative r1 only with a whole r2 |
| `PI INFINITY NAN` ( -- r ) | |

`+ - =` of whole numbers do not work on floats, with one exception: two floats >= 0 are in the same order as their cells.

## Errors

A float that is too big, a division by 0 and an operation without a result (0 / 0, the root of -1) are errors. A flag says what then happens:

| word | what |
|---|---|
| `TRUE FTRAPS` | the error is a THROW: -43 too big, -42 by 0, -46 invalid. So it is after the start |
| `FALSE FTRAPS` | the result is infinity or NaN, and the program goes on |
| `FTRAPS?` ( -- f ) | which of them |
| `FERRORS@` ( -- n ) | what has happened since `FERRORS-CLEAR`: 1 rounded, 2 too small, 4 too big, 8 by 0, 16 invalid, added together |
| `FERRORS-CLEAR` ( -- ) | |

Each task has its own flag and its own errors; a new task starts with TRUE. The functions obey the flag as the instructions do: `0E FLN` is a
division by 0, `-1E FLN` invalid. `FERRORS@` sees also what a function did on its way, so "rounded" and "too small" say little after one.
`F>S` of a float that no cell can hold is invalid; without the THROW it gives the largest or the smallest number.

## How exact

`F+ F- F* F/ FSQRT FMA`, reading and `S>F` give the float nearest to the exact result. The functions were compared with results of 420 digits,
425 of them: `FLN` and `FLOG` gave the nearest float each time, the others were at most 2 units in the last place away. `FLOG` of a power of ten is exact, and so is `FALOG` of a whole number. `F**` multiplies for whole exponents
from 0 to 32.

A float of 1.7E308 has a sine too: 1280 bits of 2/pi are in the kernel, and the ones that matter are taken.

Ticks, counted in the simulation, code in the cache: `FSIN` 660 (2000 for a large angle), `FLN` 780, `FEXP` 620, `FATAN` 630, `FLOG` 880, `F**` 1630,
with a whole exponent 430. Reading `1.5E` 2000, `1.2345678901234E-5` 4200; making the text of `0.1` 4700. Far from 1 it is slower: reading `1.2345E300`
15,000, the digits of `1.7976931348623157E300` 129,000.

## PERF

The processor counts what it does (`../cpu/perf.md`). `xt PERF` runs a word and shows the counts:

    2E ' FSQRT PERF F.

| word | what |
|---|---|
| `PERF` ( i*x xt -- j*x ) | runs it and shows the table |
| `PERF-START PERF-STOP` ( -- ) | all counters to 0 and go; stop |
| `.PERF` ( -- ) | the table: what ticks were spent on, with their share; instructions, with the ticks each needed; the misses of the caches |
| `PERF@` ( n -- u ) | one counter, 1 to 21, in the table's order: 1 ticks, 11 instructions |

The handlers of interrupts are not counted; other tasks are, when the word does `PAUSE`. `PERF-START` and `PERF-STOP` belong into a word: at the prompt the interpreter's work would be counted.
