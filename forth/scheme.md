# Scheme on the flo64

The processor has tagged values, list opcodes, an allocation pointer with a heap limit that calls the garbage collector, and a stack
of its own for the values the collector must find. On top of that runs a **Scheme**, written in FORTH as an app on the SD card
([source/scheme.fb](source/scheme.fb), blocks 5000 .. 5047), from the flo32. New here: 64-bit values (fixnums of 62 bits), two spaces of
127 MB, and the kernel's hook for a full heap.

This file is the whole picture: what the hardware gives (in short; the details are in
`../cpu/isa.md`, LISP), how to use the Scheme, and how it is built.

- [Getting started](#getting-started)
- [The Scheme so far](#the-scheme-so-far)
- [The hardware](#the-hardware)
- [Values](#values)
- [The heap and the garbage collector](#the-heap-and-the-garbage-collector)
- [The Lisp stack](#the-lisp-stack)
- [The reader and the printer](#the-reader-and-the-printer)
- [Eval](#eval)
- [Scheme source blocks](#scheme-source-blocks)
- [The words (SCHEMEV)](#the-words-schemev)
- [Errors](#errors)
- [Testing from FORTH](#testing-from-forth)
- [Not there yet](#not-there-yet)
- [Scheme in several tasks](#scheme-in-several-tasks)
- [Notes](#notes)

## Getting started

    make blocks FB=source/scheme.fb FIRST=5000 PORT=COM4
    on the board:   5000 RECEIVE      (once: the blocks stay on the card)
                    5000 LOAD

`5000 LOAD` loads the words once (a second LOAD only starts it),
sets up the heap and starts the REPL, `SCHEME` (a word in FORTH: later just `SCHEME`):

    flo64 Scheme, (exit) to leave
    scheme> (+ 1 2)
    3
    scheme> (define (fact n)
    .. (if (= n 0) 1 (* n (fact (- n 1)))))
    fact
    scheme> (fact 12)
    479001600
    scheme> (define (count n) (if (= n 0) 'done (count (- n 1))))
    count
    scheme> (count 100000)
    done
    scheme> (let ((x 3) (y 4)) (list x y (* x y)))
    (3 4 12)
    scheme> (exit)
    back in FORTH

`scheme> ` asks for a datum, `.. ` for the rest of one that goes on over more lines.
What was read stays in the heap from one `SCHEME` to the next. To load a changed
Scheme: a reset first (the old words would stay, and the app block loads only once).

## The Scheme so far

The REPL reads a datum, evaluates it in the global environment and writes its value (nothing for an unspecified one, as after
`(display "hi")`).

The dialect is Scheme: one namespace, `#t` / `#f` (only `#f` is false, `()` is
true), lexical closures and **proper tail calls**: a loop written as a recursion in a
tail position runs in constant space, however long. Symbols are case-folded to lower
case (`Define` is `define`), as in R5RS, so the keyboard's capitals do no harm.

**Special forms:**

| form | |
|---|---|
| `(quote d)`, `'d` | d itself |
| `(if c a)`, `(if c a b)` | a or b in the tail |
| `(define x e)`, `(define (f a ...) body ...)` | the global variable, or a local one inside a body; its value is the name |
| `(set! x e)` | a defined variable (a global must be defined first) |
| `(lambda (a b) body ...)`, `(lambda args ...)`, `(lambda (a . rest) ...)` | a closure |
| `(begin e ...)` | the last one's value |
| `(let ((v e) ...) body ...)` | a new frame; no e sees the v |
| `(let f ((v e) ...) body ...)` | the named `let`: f is a procedure of the v with this body, called with the e: a call of f in the tail is a loop |
| `(let* ((v e) ...) body ...)` | one after the other: an e sees the v before it |
| `(letrec ((v e) ...) body ...)`, `letrec*` | every e sees all the v: functions that call each other. The e are evaluated in their order; one that needs a later v is an error ("unbound variable") |
| `(cond (test e ...) ... (else e ...))` | a clause `(test)` gives the test's value |
| `(case key ((d ...) e ...) ... (else e ...))` | the first clause with the key's value (by `eqv?`) in its list: numbers, symbols, characters, not strings. The d are not evaluated. No clause: no value |
| `(when test e ...)`, `(unless test e ...)` | the e in turn when the test is true / false, else no value |
| `(do ((v e step) ...) (test r ...) body ...)` | the v start with the e; as long as the test is false the body runs, then all v get their steps at once (a v without a step keeps its value); then the r, the last one is the value. Each round has v of its own: a closure made in the body keeps them |
| `(and e ...)`, `(or e ...)` | the last one in the tail |
| `` `(a ,b ,@c) ``, `(quasiquote ...)` | a copy of the template: `,x` the value of x, `,@x` the elements of the list x spliced in; nested `` ` `` keep their own `,` (a level each); vectors are not walked |

**Primitives** (the global values of their names: a `define` can replace one):

| | |
|---|---|
| numbers | `+ - * quotient remainder modulo = < > <= >=`, `abs min max zero? positive? negative? odd? even? square gcd lcm expt` (fixnums; "integer overflow" beyond -2^61 .. 2^61 - 1) |
| bits (SRFI 151) | `bitwise-and bitwise-ior bitwise-xor bitwise-not arithmetic-shift bit-count integer-length first-set-bit bit-set?` (`bit-count`: PCNT, `integer-length`, `first-set-bit`: CLZ) |
| pairs, lists | `car cdr cons set-car! set-cdr! list length append reverse list-tail list-ref memq memv member assq assv assoc` |
| higher order | `map for-each` (one list: `(map f l)`), `apply` |
| predicates | `null? pair? list? not number? symbol? string? char? vector? boolean? procedure? eq? eqv? equal?` |
| vectors | `vector make-vector vector-length vector-ref vector-set! vector->list list->vector` |
| characters, strings | `char->integer integer->char string-length string-ref string=? substring string-copy string-append symbol->string string->symbol number->string string->number` |
| output | `display write newline` |
| loading | `load` (`(load u)`: the Scheme text of block u and its chain), `defined?` (`(defined? 'x)`: x has a global value) |
| the rest | `(apply f list)`, `exit`, `gc` (collects; the bytes free) |

### The primitives one by one

`n` a fixnum, `k` a fixnum >= 0, `x` any value, `l` a list, `v` a vector, `s` a
string, `c` a character, `f` a procedure; `...` any number more. The block is the one
that defines it (`DEFPRIM`).

| primitive | arguments | gives | block |
|---|---|---|---|
| `+` `*` | n ... | the sum, the product (`(+)` 0, `(*)` 1) | 5028 |
| `-` | n n ... | the difference; `(- n)` the negation | 5028 |
| `quotient` `remainder` `modulo` | n n | truncated quotient and remainder; `modulo` floored | 5028 |
| `=` `<` `>` `<=` `>=` | n n ... | #t when it holds for each neighbouring pair | 5028 |
| `abs` | n | the absolute value | 5032 |
| `min` `max` | n n ... | the smallest, the largest | 5032 |
| `zero?` `positive?` `negative?` `odd?` `even?` | n | #t / #f | 5032 |
| `square` | n | n * n | 5032 |
| `gcd` `lcm` | n ... | the greatest common divisor (`(gcd)` 0), the least common multiple (`(lcm)` 1), >= 0 | 5032 |
| `expt` | n k | n to the power k | 5032 |
| `bitwise-and` `bitwise-ior` `bitwise-xor` | n ... | the bits combined (`(bitwise-and)` -1, the others 0) | 5034 |
| `bitwise-not` | n | -n - 1 | 5034 |
| `arithmetic-shift` | n n2 | n shifted left by n2 (right when n2 < 0, the sign kept) | 5034 |
| `bit-count` | n | the 1 bits of n >= 0, the 0 bits of n < 0 (PCNT) | 5034 |
| `integer-length` | n | the bits n needs without its sign: `(integer-length 255)` 8 (CLZ) | 5034 |
| `first-set-bit` | n | the number of the lowest 1 bit, -1 for 0 | 5034 |
| `bit-set?` | k n | #t when bit k of n is 1 | 5034 |
| `car` `cdr` | pair | its car, its cdr | 5030 |
| `cons` | x x2 | a new pair | 5030 |
| `set-car!` `set-cdr!` | pair x | changes the pair | 5030 |
| `list` | x ... | a new list of them | 5030 |
| `length` | l | its number of elements | 5030 |
| `append` | l ... x | a list of the elements of each, then the last (not copied) | 5036 |
| `reverse` | l | a new list, reversed | 5036 |
| `list-tail` | l k | l after k cdrs | 5036 |
| `list-ref` | l k | element k (0: the first) | 5036 |
| `memq` `memv` `member` | x l | the first tail of l whose car is x (`eq?`, `eqv?`, `equal?`), else #f | 5036 |
| `assq` `assv` `assoc` | x l | the first pair of the list l whose car is x, else #f | 5036 |
| `map` | f l | a new list of `(f x)` for each element (one list) | 5036 |
| `for-each` | f l | `(f x)` for each element, in order; no value | 5036 |
| `apply` | f l | f called with the elements of l | 5030 |
| `null?` `pair?` `list?` `number?` `symbol?` `string?` `char?` `vector?` `boolean?` `procedure?` | x | #t / #f (`list?`: a proper list) | 5030 .. 5038 |
| `not` | x | #t for #f, else #f | 5030 |
| `eq?` `eqv?` | x x2 | the same value (fixnums and characters are immediate) | 5030 |
| `equal?` | x x2 | the same, or lists and strings with equal parts | 5030 |
| `vector` | x ... | a new vector of them | 5038 |
| `make-vector` | k [x] | a new vector of k elements, each x (0 without it) | 5038 |
| `vector-length` | v | its number of elements | 5030 |
| `vector-ref` | v k | element k | 5030 |
| `vector-set!` | v k x | sets element k | 5038 |
| `vector->list` `list->vector` | v / l | the elements as a new list / vector | 5038 |
| `char->integer` `integer->char` | c / k | the code 0 .. 255, the character | 5038 |
| `string-length` | s | its number of characters | 5038 |
| `string-ref` | s k | character k | 5038 |
| `string=?` | s s2 | the same characters | 5038 |
| `substring` `string-copy` | s k k2 / s [k [k2]] | a new string of characters k .. k2 - 1 (`string-copy`: all of s without k, k2) | 5042 |
| `string-append` | s ... | a new string of them all | 5042 |
| `symbol->string` `string->symbol` | sym / s | its name; the symbol of that name (the case kept) | 5042 |
| `number->string` | n [radix] | its digits (radix 2 .. 36, 10 without it) | 5042 |
| `string->number` | s | the fixnum it reads as (decimal), else #f; too big: an error | 5042 |
| `display` `write` | x | x shown as the printer shows it: strings and characters as they are / as the reader reads them back | 5042 |
| `newline` | | a new line | 5042 |
| `load` | k | reads and evaluates the Scheme blocks from block k (its chain) | 5044 |
| `defined?` | sym | #t when the symbol has a global value | 5044 |
| `gc` | | collects; the bytes free | 5030 |
| `exit` | | the REPL ends after this datum: back to FORTH | 5030 |

An argument of the wrong type is an error (`not a number`, `not a pair`, `not a
vector`, `not a string`, `not a list`, `index out of range`, ...), a result beyond the
fixnums `integer overflow`. Any of them can be replaced by a `define` of its name.

## The hardware

What the CPU gives LISP (`../cpu/isa.md`, LISP; `../cpu/cpu.md`):

| what | opcodes, registers |
|---|---|
| lists | `CAR` 0x2C, `CDR` 0x2D (something else than a pair: exception 2), `RPLACA` 0x2E, `RPLACD` 0x2F |
| allocation | `CONS` 0x31: a cell at **L**, L + 16; when L > **HLIM**, exception 4 at the CONS, which runs again after the handler's RTI |
| fixnum arithmetic | `TADD` 0x32, `TSUB` 0x33: ADD / SUB, V also when a tag is not 00 |
| tag tests | `TTAG mask, value` 0x87: Z = ((T & mask) == value) |
| tagging | `LSLI 2` / `ASRI 2` (0x47) |
| the Lisp stack | **LSP**, **LSPL**, **LSPH**; `LPUSH` 0x34, `LPOP` 0x35; exceptions 12, 13 |

The registers:

| register | what |
|---|---|
| L | the allocation pointer: the next cell's address + 1 (tagged as a pair) |
| HLIM | the heap limit: the largest L at which CONS allocates (reset: 0, so CONS raises the exception) |
| LSP | the Lisp stack pointer |
| LSPL | the lowest LSP may take, bit 0 = the check on (reset: off) |
| LSPH | the highest LSP may take, bit 0 = the check on (reset: off) |

LSP and its limits are there once: the interrupts do not use the Lisp stack, so they
are not swapped with the I flag as PSP and RSP are.

The exceptions:

| n | what | the kernel |
|---|---|---|
| 4 | CONS: the heap is full (L > HLIM) | EXECUTEs the word in `'HEAP-FULL` ( car cdr -- car cdr ), then makes the CONS again; `THROW -257` when there is none |
| 12 | LPUSH below LSPL: the Lisp stack is full | `THROW -276` "Lisp stack overflow" |
| 13 | LPOP above LSPH: the Lisp stack is empty | `THROW -277` "Lisp stack underflow" |

Every exception comes back to the instruction that raised it, with nothing done: R =
its address, so an RTI from the handler runs it again (that is how the GC works).

## Values

One cell of 64 bits, the low 2 bits its tag:

| tag | what | the word |
|---|---|---|
| 00 | fixnum | n * 4, n from -2^61 to 2^61 - 1 |
| 01 | pair | the address of a cell of 16 bytes + 1: the car at -1, the cdr at +7 |
| 10 | object | the address of its header + 2 |
| 11 | immediate | the low byte says which |

The immediates:

| value | what |
|---|---|
| `$03` | `()`, the empty list (NIL) |
| `$07` | `#f` |
| `$0F` | `#t` |
| `$13` | unspecified (the value of a form that has none) |
| `$17` | the end of file |
| `$1B` | unbound (a symbol's value before `define`) |
| c * 256 + `$0B` | the character c |
| `$1F` | (never a value) the low byte of an object's header word |
| `$23` | (never a value) FWD: a cell or object the GC has copied |
| `$27`, `$2B` | (never a value) the reader's markers for `)` and a lone `.` |

An **object** is a header of 8 bytes, then its payload, padded to the next 16 bytes (at
least 16 in all):

    bits 63..13   the payload's length in bytes (up to 2 GB)
    bits 12..8    the type
    bits  7..0    $1F

| type | what | payload |
|---|---|---|
| 1 | symbol | its name (a string), its global value |
| 2 | vector | values |
| 3 | closure | its parameters, its body, its environment |
| 4 | primitive | the word's xt (as a fixnum), the least and most arguments (-1: any), its name |
| 16 | string | bytes |

Below type 16 the payload is values, which the GC follows; from 16 up it is bytes.

## The heap and the garbage collector

Two **spaces**, the two halves of the **Lisp heap** (`LISP-HEAP @` .. `$3BF00000`), taken at the LOAD: 127 MB each (`HALF`).
`u SCHEME-INIT` starts again with two spaces of u bytes (64 KB at least): all that was defined is gone, a GC comes sooner.

One space is in use at a time. The FORTH heap (`ALLOCATE`) is not touched.

A program that fills its space gets slow before `out of memory` comes: the interpreter makes about 14 pairs of garbage for each step of a loop, so
the less is free, the more often all that is kept is copied. With 64 KB the first 300 elements of a list need 2 collections, the
300 after 2000 need 4. So GC-TRAP gives up when a GC leaves less than 1/64 of the space free.

Pairs (CONS) and objects (ALLOC) are allocated together at L, 16-aligned, so a space
is one run of cells and objects: a word whose low byte is `$1F` starts an object,
anything else a cell.

- **CONS** allocates in hardware: the cell at L - 1, then L + 16.
  HLIM is the space's end - 15.
- **ALLOC** ( len type -- obj ) is FORTH: `ROOM` makes sure the bytes are there (a GC
  when not), then the header and 0s are written at L and L moves on.

When the space is full, **GC** copies what is alive into the other space (Cheney):
first the roots, then the copies are scanned from the start, and every pointer into
the old space is copied once (the old cell or object becomes FWD + where it went).
It needs no stack and no mark bits, it compacts, and its time grows with what is
alive, not with the garbage. Afterwards the other space is in use; when what is
alive leaves no room for what was asked: "out of memory".

**The trap.** At the LOAD, `'HEAP-FULL` gets GC-TRAP. A CONS with a full space raises
exception 4, its car and cdr still in S and T, and the kernel's handler calls GC-TRAP. It puts the two on the Lisp stack, collects, takes them back (moved)
and returns: the CONS runs again, with room. (r0 .. r29 are not kept: a CONS stands between two words.)

### The roots

The GC moves what it keeps, so it must know every place a Lisp value is kept:

- the **LVARs**: variables made with `LVAR` (the symbol table, the symbols the reader
  needs, the error's value, ...), 64 at most
- the **Lisp stack** (`>L`, `L>`; 8192 cells): Scheme's stack for values that must
  live across an allocation
- a trapped CONS's **two operands**

The FORTH stacks are **not** roots: they hold return addresses, loop indices and plain
numbers too, and the GC cannot tell them from values. So the rule for the code: **a
Lisp value on the FORTH stack is stale after anything that may allocate** (CONS,
ALLOC, INTERN, READ, ...) **or PAUSE** (EMIT, KEY, ...: another task may GC
meanwhile), except the two operands of that CONS. Such code keeps its
values on the Lisp stack (`>L ... L>`) or in LVARs. The reader, for instance, keeps a
list's items on the Lisp stack until the `)`, then builds the list with CONSes only.

**Texts in the heap.** The string primitives that make a string (block 5042) keep a
source's text as *base k n* (base the payload's start, k an offset, n a length) and
make the base good again after the one ALLOC. A GC changes in the old space only the
first two words of each object it copies (the header becomes `FWD`, the first payload
word the copy's address); an object it does not copy (dead) stays whole until the next
GC. So `FRESH ( base -- base' )`, right after the ALLOC: a base outside the old space
(`OTHER`) stays; with `FWD` at base - 8 it becomes the copy's payload; else it stays
(the old text is whole). Only a payload's start can be checked (an address inside a
text has no header before it), so k is added afterwards: `>TEXT ( base k n -- a n )`,
`MAKE-STRING3 ( base k n -- s )`. `string-append` puts base and length of each string
on the stack, adds the lengths, ALLOCs once, then copies each text after `FRESH`.
`MAKE-STRING ( a n -- str )` is for a text outside the heap (the reader, `INTERN`).

## The Lisp stack

The CPU's third stack, in memory like the other two, for the values the GC must
find: it holds nothing but Lisp values, so the GC can scan it, from LSP + 8 up to its
empty end.

It works as PSP: it grows down, a push stores at LSP and then takes 8 off it, a pop
adds 8 and then loads, so the top is at LSP + 8. For a stack in the cells from A up
to B - 8:

    LSP  = B - 8            ; empty
    LSPH = (B - 8) | 1      ; an LPOP on the empty stack: exception 13
    LSPL = (A - 8) | 1      ; an LPUSH on the full stack: exception 12

| opcode | stack effect | what |
|---|---|---|
| `LPUSH` 0x34 | ( x -- )  L: ( -- x ) | the cell at LSP = T, LSP - 8, then DROP |
| `LPOP` 0x35 | ( -- x )  L: ( x -- ) | DUP, then LSP + 8, T = the cell at LSP |
| `LDR3 T, LSP, 8n` | | the n-th value from the top, without a pop |
| `ADDI2 LSP, 8n` | | drop n values (not checked) |

In the Scheme, `L-STACK ( a n -- )` makes n cells at a the running task's Lisp stack:
it sets LSP, LSPL and LSPH, and `L0`, the stack's empty end, in the task's user area.
`LISP-STACK ( n -- )` takes the n cells from the FORTH heap (`ALLOCATE`) and keeps
their address in the user variable `'LSTACK`, so the stack goes back to the heap with
the task (`KILL`, `BUILD`) or when the task takes a new one (a second `LISP-STACK`).
OPERATOR's is 8192 cells (64 KB, `#LSTACK`) from the FORTH heap (`SCHEME-INIT`, at the
LOAD). The stack must never be in the Lisp heap: the GC would copy over it.
`L-EMPTY` empties the running task's stack (LSP = `L0` - 8); the REPL calls it before
each datum (and after an error), so a datum read halfway leaves nothing behind.
PAUSE keeps the three registers in the user area, so each task has its own stack
([Scheme in several tasks](#scheme-in-several-tasks)).

## The reader and the printer

The reader takes its lines from `'LREFILL` (the REPL: a prompt, then ACCEPT; later
the lines of source blocks). It reads:

| syntax | what |
|---|---|
| `(a b c)`, `(a . b)` | lists, dotted pairs |
| `'x` `` `x `` `,x` `,@x` | `(quote x)`, `(quasiquote x)`, `(unquote x)`, `(unquote-splicing x)` |
| `123`, `-45`, `+6` | fixnums (decimal; beyond -2^61 .. 2^61 - 1: "number too big") |
| `"text"` | strings, with `\" \\ \n \t`; a string may go on over several lines (up to 1024 bytes) |
| `#\a #\A #\( #\space #\newline #\tab` | characters (the case is kept) |
| `#t #true #f #false` | the booleans |
| `#(a b c)` | vectors |
| `; ...` | a comment to the end of the line |
| anything else | a symbol, in lower case |

The printer has two ways, as Scheme's `write` and `display`: `WRITE` shows strings and
characters as the reader reads them back (`"a\"b"`, `#\space`), `DISPLAY` as they are.
`(quote x)` comes out as `'x` (and `` ` `` `,` `,@` likewise), vectors as `#(...)`,
closures as `#<procedure>`, primitives as `#<primitive car>`, the immediates as `()`, `#t`, `#f`,
`#<unspecified>`, `#<eof>`, `#<unbound>`.

## Eval

`EVAL ( x env -- v )`: x and env go on the Lisp stack (the slots `L@ L2@`), then a
loop: a symbol is looked up, a pair whose car names a special form runs that form's
word, any other pair is an application, anything else is its own value.

An **environment** is `()` (the global one: each symbol's value cell) or a list of
**frames**, the innermost first; a frame is a pair whose car is a list of bindings
`(symbol . value)`. A closure's call makes one frame (`BIND`), so do `let` and `letrec`, and `do` for each round; `let*` makes one for each binding, the named `let` one for its name and one for the call; a
`define` inside a body adds a binding to the first frame.

**Tail calls.** A special form's word gives either a value or "go on": then it has
set the loop's x (and env) to the form in the tail position, and EVAL goes round the
loop again instead of calling itself. An application of a closure does the same with
the closure's body (`BIND`, then `TAIL-SEQ`: the body's forms but the last evaluated,
the last one in the loop). So only the calls that are not in a tail position (the
arguments, the tests of `if`, the forms of a body but the last) use the FORTH return
stack; nesting them some hundred deep is fine, deeper is "too deep".

**Applications.** The operator and the arguments are evaluated (`EVLIS`: the values
wait on the Lisp stack, then become a list); a primitive's word is called with the
list, `( args -- v )`, after its number has been checked; a closure gets its frame
and its body goes on in the loop.

**A new primitive:** a word `( args -- v )` in SCHEMEV, then `' word min max DEFPRIM
name` (max -1: any number of arguments) before `SCHEME-INIT`. If the word allocates,
it takes what it needs out of args first (CONS's operands are safe).

## Scheme source blocks

Scheme programs live on the card as source blocks, the same as FORTH's: the magic,
a title, `next` (the chain), a shadow block, the CRC, the last change; `LIST`, `EDIT`,
`INDEX`, `APPS` and `RECEIVE` work on them as they are. The **format** byte (57) says
the language of the text:

| format | language | LOAD | Scheme's `(load u)` | extension |
|---|---|---|---|---|
| 0 | FORTH | interprets it | "not a Scheme block" | `.fb` |
| 1 | Scheme | refuses it: -278 | reads it | `.scm` |

`(load u)` reads block u's 56 lines (the blanks at their ends cut), then the block it
`CHAIN`s to, and so on to a `next` of 0; each datum is evaluated in the global
environment. The input it came from is kept: a `(load 6000)` typed in a line goes on
with the rest of that line afterwards, and a `(load)` in a loaded block with the rest
of its block (4 deep). An error says where it was (`in block 6002 line 7`), then the
REPL shows it as always. From FORTH, `u SCM-LOAD` does the same (with the Scheme
loaded first), and FILE's `RUN path` uses it for a `.scm` program.

**Making them.** On the PC, a `.scm` file in the form [blocks.py](blocks.py) knows
(`@block` / `@shadow` sections) gives Scheme blocks: the language comes from the
extension, or from `@block ... lang=scheme` in any file:

```
@block title="queens" type=app
; queens: 6000 is the app's block; its code from 6002 on
(if (not (defined? 'queens)) (load 6002))
(queens 8)
@shadow
the eight queens: (queens n) prints the solutions for an n x n board
@block title="queens: code" type=part
(define (queens n) ...)
```

    make blocks FB=source/queens.scm FIRST=6000 PORT=COM4     on the board: 6000 RECEIVE

On the board, **F9** in the editor (`EDIT`) switches a block between FORTH and Scheme. `INDEX` marks a Scheme block. In a directory
(`source/file.fb`) a Scheme program has the format 1, `SCM`, and `RUN` SCM-LOADs it.

**Loading once.** As FORTH's apps, a Scheme app's block guards itself: `(defined?
'queens)` is true once its code is loaded, so the second time only `(queens 8)` runs.

## The words (SCHEMEV)

The Scheme's words are in the vocabulary SCHEMEV (`ALSO SCHEMEV` finds them); only
`SCHEME` is in FORTH. The opcodes are words of their own written with the kernel's
assembler, `CODE ... END-INLINE` ([assembler.md](assembler.md)): one or a few bytes in every word
that uses them, no call.

| block | words |
|---|---|
| 5002 primitives | `CAR CDR CONS SET-CAR! SET-CDR!`; `HP@ HP!` (L, the allocation pointer); `HLIM@ HLIM!`; `TAG UNTAG`; the immediates `NIL #F #T UNSPEC EOF-OBJ UNBOUND`; `FIXNUM? PAIR? OBJ? PTR? CHAR? >CHAR CHAR> TRUTH` |
| 5004 objects, roots | `T-SYMBOL T-VECTOR T-STRING`; `HDR@ TYPE@ LEN@ PAYLOAD OBJ-BYTES TYPE? SYMBOL? STRING? VECTOR?`; `LVAR`; `ERROR ( a n -- ) ERROR-WITH ( x a n -- )`; the Lisp stack: `>L L> L@ LDROP LSP@ LSP! LSPL! LSPH! L-STACK LISP-STACK L-EMPTY`; `ERR-A ERR-N ERR-OBJ X-AT` (USER) |
| 5006 heap, GC | `SPACE-SIZE`; `GC GC-TRAP ROOM ALLOC ( len type -- obj ) HALF HEAP-INIT ( u -- )`; `#GC` |
| 5008 strings, symbols | `MAKE-STRING STR S=`; `LENGTH LIST>VECTOR`; `MAKE-SYMBOL SYM-NAME SYM-VALUE INTERN ( a n -- sym ) FIND-SYMBOL`; `OBARRAY`; `S-QUOTE S-QUASI S-UNQUOTE S-SPLICE` |
| 5010 reader input | `PEEKC NEXTC UNREAD SKIP FLUSH-LINE 'LREFILL`; `READ-TOKEN >NUMBER? ATOM` |
| 5012 reader | `READ ( -- x )`, `READ-ITEM READ-LIST READ-QUOTED READ-STRING READ-CHAR READ-HASH` |
| 5014 environments | `L2@ L3@ L4@ L1! L2! L3! LPICK`; `T-CLOSURE T-PRIM CLOSURE? PRIM? MAKE-CLOSURE CLO-PARAMS CLO-BODY CLO-ENV`; `EVAL ( x env -- v )`; `LOOKUP VAR-VALUE VAR-SET DEFINE-VAR` |
| 5016 apply | `TAIL-SEQ EVAL-SEQ EVLIS BIND ARGC-OK? APPLY-PRIM APPLY-PROC` |
| 5018 special forms | `F-QUOTE F-IF F-DEFINE F-SET F-LAMBDA F-BEGIN F-COND F-AND F-OR`; the names `S-IF ... S-ELSE` |
| 5020 let | `NEW-FRAME BINDINGS COLUMN LET-BODY F-NAMED LET-VARS F-LET F-LET* F-LETREC` |
| 5022 case, do | `?BODY F-WHEN F-UNLESS IN? F-CASE F-DO` |
| 5024 quasiquote | `FORM? LIST2 APPEND2 QQ F-QUASI` |
| 5026 eval | `SPECIALS SPECIAL APPLICATION (EVAL) EVAL-SYMBOLS` |
| 5028 primitives 1 | `ARG1 ARG2 NUM (T+) (T-) P+ P- P* FIX* P-QUOTIENT P-REMAINDER P-MODULO COMPARE P= P< P> P<= P>= EQUAL?` |
| 5030 primitives 2 | `P-CAR ... P-GC`, `DONE?`; `DEFPRIM PRIM-LINK` and the table of the primitives |
| 5032 primitives 3 | numbers: `FOLD FOLD1 ABS-T GCD-T LCM-T`, `P-ABS ... P-EXPT` |
| 5034 primitives 4 | bits: `P-BIT-AND ... P-BIT-SET? BITS`; `PCNT CLZ ARSHIFT` are the kernel's |
| 5036 primitives 5 | lists: `CHECK-LIST LIST-REVERSE LIST-APPEND (APPEND) TAIL MEM ASS`, `P-APPEND ... P-FOR-EACH` |
| 5038 primitives 6 | vectors, characters, strings: `CHECK-VEC CHECK-STR CHECK-INDEX`, `P-VECTOR? ... P-STRING=?` |
| 5040 printer | `WRITE ( x -- ) DISPLAY ( x -- ) PRINT` |
| 5042 primitives 7 | `FRESH >TEXT MAKE-STRING3 SPAN APPEND-P`, `P-SUBSTRING P-STRING-APPEND P-SYMBOL->STRING P-STRING->SYMBOL P-NUMBER->STRING P-STRING->NUMBER P-DISPLAY P-WRITE P-NEWLINE` |
| 5044 load | `FMT-SCHEME ?CR SCHEME-BLOCK BLOCK-REFILL SAVE-SRC RESTORE-SRC LOAD-LOOP .WHERE SCM-BLOCKS P-LOAD P-DEFINED?`; `EOF?` (block 5010) |
| 5046 REPL | `MAKE-PRIM INIT-PRIMS REPL REPL-ONE BAD-FORM? .ERROR`; the tests `IOTA LSUM .HEAP GC-TEST`; `SCHEME-INIT ( u -- )`; `SCHEME` and `SCM-LOAD` (in FORTH) |

Each source block has a shadow block (the odd one after it) that says what its words
do: `5003 LIST`, or `5002 EDIT` and its shadow there.

## Errors

A Scheme error is `THROW -300` (`SCHEME-ERROR`) with a message (`ERROR`) and maybe a
value (`ERROR-WITH`); the REPL catches every THROW, shows it and goes on with the
next line:

| what the REPL shows | from |
|---|---|
| `error: <message>` / `error: <message>: <value>` | a Scheme error: "unbound variable: foo", "not a procedure: 3", "wrong number of arguments", "not a number", "not a pair", "integer overflow", "division by zero", "unexpected )", "out of memory", "not a Scheme block", "unexpected end of the blocks", ... |
| `in block u line n` (before the error) | the error came from a `(load)`: where it was reading |
| `error: value stack full` / `empty` | exception 12 / 13 (`THROW -276` / `-277`): the Lisp stack |
| `error: too deep (the return stack)` | `THROW -5`: calls nested too deep, not in tail positions (or a list nested too deep for the printer) |
| `error: bad form: <form>` | a special form that lacks a part, or has something else in its place: `(let ((a)) a)`, `(if)`, `(case 1 (1 'a))`. What there is too much, as in `(if a b c d)`, is ignored |
| `FORTH error <n>` | any other THROW |

## Testing from FORTH

    (exit)              ; back in FORTH
    ALSO SCHEMEV
    500 GC-TEST         ; 500 rounds of 1000 cells of garbage, a list kept in KEEP:
                        ; the GCs, "all kept", then the heap
    .HEAP               ; the bytes used in the space, the GCs so far
    10 IOTA WRITE       ; (9 8 7 6 5 4 3 2 1 0)
    S" hello" INTERN WRITE
    PREVIOUS

`GC-TEST` runs the whole path: CONS traps, GC-TRAP with LPUSH / LPOP, the copy of
the roots, and the symbol table found again after it.

Tested in simulation (`app_scheme.txt`, by `make apps APPS=scheme`): 110 typed lines with their answers, 0 wrong (2026-12-30). Among them the
largest and the smallest fixnum, an error of each kind, malformed forms, a Scheme app loaded twice, and collections with a space of 64 KB until it
is full, also inside `let*`, `letrec`, `do` and a named `let`. Three runs side by side, 19 minutes.

## Not there yet

- errors as Scheme values; `=>` in `cond` and `case`
- `map` over several lists; the graphics, sound and mouse words as primitives; the fractions and floats
- a compiler to flo64 code: subroutine threaded as FORTH, with CAR, CDR and TADD inlined
- the reader per task (below)

## Scheme in several tasks

There is one Scheme for the machine, and several tasks can use it (FORTH's task
words, [forth.md](forth.md)):

**One heap for all tasks.** L and HLIM stay global, as they are: the tasks share the
heap and the global environment (the symbols' values), so what one task defines or
builds the others can use. Tasks switch only at PAUSE (cooperative), and a CONS with
its trap and the GC runs to its end within one task, so sharing L needs no lock. (Not
a heap per task: each would need its two spaces, and the tasks could share nothing.)

**A Lisp stack per task.** The user area has five cells for it: LSP as
it was at the task's last PAUSE (`'LSP`), its LSPL and LSPH, and `L0`, the stack's
empty end (0: the task does not use Scheme), and `'LSTACK`, the stack's memory when it
came from the FORTH heap (`LISP-STACK`). PAUSE saves LSP, LSPL and LSPH into the
user area of the task it leaves and loads those of the task it goes to; `L-STACK`
sets the registers and `L0`. A task that runs Scheme gives itself a stack first, from
the FORTH heap:

    TASK WORKER
    : WORK  WORKER ACTIVATE  1024 LISP-STACK  ... ;
    WORK  ...  WORKER KILL      // KILL FREEs the task's area and its Lisp stack

`ERR-A`, `ERR-N`, `ERR-OBJ` (the error the REPL shows) and `WRITE?` (the printer's
mode) and `X-AT` (where the form evaluated now is on the Lisp stack, for `bad form`) are USER variables: each task has its own.

**The GC scans every task** (`SCAN-TASKS`). Its roots: the LVARs (global), and for
each task in the ring with `L0` not 0 the cells from its LSP + 8 up to its `L0` (the
running task's LSP from the register, the others' from `'LSP`), each task's
`ERR-OBJ`, and a trapped CONS's operands (the running task's, on its Lisp stack).

**No lock: safe points.** The GC never PAUSEs (it does no I/O and waits for nothing),
so no other task runs while it copies; the only question is where the other tasks
stopped. A task stops only at PAUSE, so the rule of the roots grows by one word: a
Lisp value on the FORTH stack is stale after anything that may allocate **or PAUSE**.
Every PAUSE a Scheme task can reach is a safe point, with its Lisp values on its Lisp
stack:

| where Scheme can PAUSE | safe? |
|---|---|
| the reader (ACCEPT, KEY: a line, a key) | yes: a list's items wait on the Lisp stack |
| EVAL between two evaluations | yes: x, env and the values are on the Lisp stack |
| the printer (EMIT when the output waits) | yes: `.PAIR` keeps the rest of the list on the Lisp stack, `.VECTOR` the vector, `.RAW` / `.QUOTED` the string (one character at a time from the heap) |
| the REPL between EVAL and WRITE (`?CR`) | yes: the value waits on the Lisp stack |
| a primitive that does I/O (`display`, `load` reading blocks) | as the printer; `load` copies each line into LBUF, so it is safe |
| a primitive that waits (a future `sleep`, a key) | a safe point by the rule: its arguments consumed first |

A lock that makes a GC wait while another task is in an unsafe place was weighed and
left out: the waiting task would PAUSE inside a CONS's trap, with the CONS's operands
on its FORTH stack, and a second task collecting meanwhile would leave them stale;
and a task that allocates while it holds the lock never gets it back.

**Not yet: the reader per task.** The reader's input (`LBUF`, `'LREFILL`, `EOF?`,
`CONT?`, the load's contexts `CTXS`) and `DONE?` are still global: one task at a time
may read Scheme text (the REPL, `load`, `SCM-LOAD`). Another task can evaluate and
print meanwhile, with values it got before. These go into USER variables next.

## Notes

- `COLD` throws away the Scheme's words and empties `'HEAP-FULL`, so a CONS without a Scheme is an error again (-257).
- One heap and one reader for the machine; a Lisp stack per task (see [Scheme in
  several tasks](#scheme-in-several-tasks)).
- The Scheme's blocks are text for the editor: `5002 EDIT`. They are sent from the PC
  as `source/scheme.fb` ([blocks.py](blocks.py): `@block` / `@shadow` sections).
