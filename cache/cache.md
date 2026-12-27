# flo64: the caches

Between the processor and the DDR3 (2026-12-24: simulated and built with the computer; not yet on the board). What they do
for the processor is in `../cpu/cpu.md`, "The caches"; here is how.

| file | |
|---|---|
| `dcache.v` | the D-cache, the write buffer, the write-through region |
| `icache.v` | the I-cache |
| `cache.v` | both, connected |
| `ram.v` | a block RAM with a port to read and one to write |
| `cache_tb.v` | random accesses, `make -j8 test` |
| `speed_tb.v` | the ticks of the table below, `make speed` |

Both have 32 KB, 2 ways, lines of 32 bytes: 512 sets, chosen by address bits 13..5. The tag is bits 29..14. When a line must
go, it is the one of the two that was used longer ago. After a reset the tags are cleared, which takes 512 ticks (10 us);
an access that comes earlier waits. The boot RAM does not go through the caches.

| an access | ticks |
|---|---|
| a load that hits in the D-cache | 2 in stage 4 |
| the same on the data port (a line for a stack cache, a load the short way did not catch) | 2 of `m_sel` |
| a store that hits | 2 of `m_sel`; the store buffer hides them |
| a line of code that hits in the I-cache | 1 |
| a line of code out of the D-cache | 3 |
| a line from the DDR3 | about 23, on the model |

## A load: the short way

The block RAMs get bits 13..5 of the address at the end of execute (`q_index`), from the adder. In the load's first tick in stage 4 the
tags are compared, and the answer goes into a register: the load goes on in the second tick. So nothing of the
D-cache is in the tick of stage 4 that decides whether the pipeline moves; that one is full. A load that could go on in its
first tick, as `../cpu/cpu.md` had planned it, would have to come into that tick.

The short way only says yes, never no. It says nothing when the block RAMs were busy for somebody else. Stage 4 does not take the
answer while an older store to the same cell, or the same line of a stack cache, is still on its way. In all these cases
the load comes on the data port a tick later, as every miss does.

## A miss

The line is asked from the DDR3 first. If the line that goes is dirty, it moves into the write buffer in the same
tick, and from there to the DDR3 after the read. A whole line from the stack caches needs no
read. While the DDR3 brings a line for the I-cache, stage 4 can go on with everything that hits.

**The write buffer** has one line with a bit for each byte. Whoever needs the line that waits there, or its place,
lets it go to the DDR3 first.

## The write-through region

Never in the D-cache. Stores go into the write buffer as long as they fall into the same line, so drawing pixel after pixel
is one write a line. The buffer goes to the DDR3:

- when all 32 bytes are there, or 32 ticks bring no store
- when a store falls into another line, or somebody reads this one
- when a device is asked. So what was drawn is on its way before the blitter is started.

The line read last can be read again without the DDR3, until something else is read from there, or stored into the region, or a device is
asked: it might have been the blitter, whether it is done.

`old` says that something stored before a device was asked has not gone to the DDR3 yet: the blitter waits for that before it starts
(`../display/blitter.md`).

## Code that a program writes

A store in stage 4 is told to the I-cache (`snoop`), which has its tags twice, so that this does not disturb fetch. Two ticks later the
line is dropped. The processor asks for no line of code before an older store is in the D-cache, and the
I-cache asks the D-cache first; so the new code is seen. A line on its way that is changed meanwhile is given to fetch, which knows
that it is old, but not kept.

## Tested

`make -j8 test`: loads, stores and lines of code at random, at the same time, on 40 lines in 5 sets, so that lines are thrown
out all the time; two of the 8 tags are in the write-through region. Resets now and then. Every answer is compared with what the line must
be, and at the end the DDR3 together with the dirty lines. 1.6 million ticks in 8 runs, 0 wrong. The block
RAMs' model gives nonsense for a place that is written in the same tick.

13 mistakes put in on purpose: 10 are found. The other 3 change nothing: one condition was not needed and is gone, and
two watch over a case that another condition also covers.

The random machine code of `../cpu/stage1/cpu_tb.v` runs with a model of the short way; the computer's test
program (`../computer/computer.md`) runs on the real caches and the model of the DDR3.
