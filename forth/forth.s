; forth.s: the FORTH kernel of the flo64 computer (forth.md). The boot loader (../computer/boot.s) loads it from the card,
; the flash or the serial port to 0001_0000 and starts it.
;   make            build/forth.img
;   make test       boots it on the whole computer in simulation and tests it (test.fs, typed.txt)
;
; T, S, R       the tops of the stacks
; r0 .. r29     free in every word, not kept across a call
; r30           the globals (G_...)       r31   the running task's user area (U_...)
; A device's handler keeps every register that it changes, on the interrupts' stacks.

        .include "memmap.inc"

; ---------------------------------------------------------------- macros
.macro PUSHL pval                       ; push a constant
        DUP
        LIT     pval
.endm
.macro LDA preg, pval                   ; a constant into a register; T stays, r13 not
        MOV2    r13, T
        LIT     pval
        MOVR    preg, T
        MOV2    T, r13
.endm
.macro PUSHR preg                       ; push a register
        DUP
        MOVR    T, preg
.endm
.macro POPR preg                        ; pop into a register
        MOVR    preg, T
        DROP
.endm
.macro ZDOTQ ptext                      ; print a text
        CALL    zdotq
        .ascii  ptext, 0
.endm
.macro USERV pxt, pname, poff           ; a user variable: ( -- a )
        HEAD    pxt, pname, 0, 6
        DUP
        MOVR    T, r31
        ADDI2   T, poff
        RET
.endm

.macro GLOBV pxt, pname, poff           ; a global: ( -- a )
        HEAD    pxt, pname, 0, 7
        DUP
        LIT     GP_BASE + poff
        RET
.endm
.macro SAVE preg, poff                  ; PAUSE: from and into the user area
        MOV2    r0, preg
        STR3    r0, r31, poff
.endm
.macro BACK preg, poff
        LDR3    r0, r31, poff
        MOV2    preg, r0
.endm

; ================================================================ the vector table
        .org    BASE
        GOTO    cold                    ; 0: the start, INTR 0
        .rept   3                       ; 1 .. 63: exceptions
        .org    BASE + 8 * (# + 1)
        MOVI2   r0, # + 1
        GOTO    exc
        .endr
        .org    BASE + 8 * 4            ; CONS: the Lisp heap is full
        GOTO    exc4
        .rept   2
        .org    BASE + 8 * (# + 5)
        MOVI2   r0, # + 5
        GOTO    exc
        .endr
        .org    BASE + 8 * 7            ; a device without room
        GOTO    busy7
        .rept   6                       
        .org    BASE + 8 * (# + 8)
        MOVI2   r0, # + 8
        GOTO    exc
        .endr
        .org    BASE + 8 * 14           ; the blitter's queue is full
        GOTO    busy14
        .rept   49                      
        .org    BASE + 8 * (# + 15)
        MOVI2   r0, # + 15
        GOTO    exc
        .endr
        .rept   2                       ; 64 .. 127: the devices
        .org    BASE + 8 * (# + 64)
        GOTO    irq_none
        .endr
        .org    BASE + 8 * (IRQ_TIMER0 + 64)
        GOTO    irq_timer0
        .rept   1
        .org    BASE + 8 * (# + 3 + 64)
        DUP
        LIT     # + 3
        GOTO    irq_event
        .endr
        .org    BASE + 8 * (IRQ_SOUND + 64)
        GOTO    irq_sound
        .org    BASE + 8 * (6 + 64)
        DUP
        LIT     6
        GOTO    irq_event
        .org    BASE + 8 * (7 + 64)
        GOTO    irq_none
        .rept   5
        .org    BASE + 8 * (# + 73)
        GOTO    irq_none
        .endr
        .org    BASE + 8 * (IRQ_FRAME + 64)
        GOTO    irq_frame
        .org    BASE + 8 * (IRQ_KBD + 64)
        GOTO    irq_kbd
        .org    BASE + 8 * (IRQ_UART0 + 64)
        GOTO    irq_uart0
        .rept   10
        .org    BASE + 8 * (# + 15 + 64)
        DUP
        LIT     # + 15
        GOTO    irq_event
        .endr
        .rept   2
        .org    BASE + 8 * (# + 89)
        GOTO    irq_none
        .endr
        .org    BASE + 8 * (27 + 64)
        DUP
        LIT     27
        GOTO    irq_event
        .rept   4
        .org    BASE + 8 * (# + 92)
        GOTO    irq_none
        .endr
        .rept   18
        .org    BASE + 8 * (# + 32 + 64)
        DUP
        LIT     # + 32
        GOTO    irq_event
        .endr
        .rept   142                     ; and 128 .. 255: INTR of a program
        .org    BASE + 8 * (# + 114)
        GOTO    irq_none
        .endr
        .org    BASE + $800

; an interrupt that nobody expects (its device stays off: only what COLD enables may come)
irq_none:
        MOVI2   r0, 64
; ---------------------------------------------------------------- the exceptions
; The program is given up where it was: THROW. r0 the number; R where it was, with ST in its upper half
exc:    STR3    r0, r30, G_EXCN
        MOVR    T, R
        LSLI    32
        LSRI    32
        STR3    T, r30, G_EXCPC
        MOV2    r1, EADDR
        STR3    r1, r30, G_EXCADDR
        LIT     exctab
        MOVR    r2, T
        CMPI2   r0, 21
        B       LO, @tab
        MOVI2   r0, 15
@tab:   ADD2    r2, r0
        ADD2    r2, r0
        LDRSH   r0, r2
        GOTO    throw_r0
        .align  2
exctab: .half   -258, -256, -23, -9, -257, -280, -10, -258, -3, -4, -5, -6, -276, -277, -258, -258, -41, -54, -43, -42, -46

; ---- 4: the word in 'HEAP-FULL makes room ( car cdr -- car cdr ), then RTI makes the CONS again; without one it is an error. r0 .. r29 are not
; kept: CONS comes between two words
exc4:   LDR3    r0, r30, G_HEAPFULL
        CMPI2   r0, 0
        B       EQ, @no
        PUSHR   r0
        CALL    w_execute
        RTI
@no:    MOVI2   r0, 4
        GOTO    exc

; ---- 7, 14: the store has found no room. The other tasks run, then RTI makes the store again. It may be in the middle of any word, so
; r0 .. r29 are kept. With E = 0 no other task may come in between: just again, until the device has room. In a device's handler
; (I = 1) it is an error
busy7:  STR3    r0, r31, U_REGS
        MOVI2   r0, 7
        GOTO    busy
busy14: STR3    r0, r31, U_REGS
        MOVI2   r0, 14
busy:   STR3    r1, r31, U_REGS + 8
        STR3    r2, r31, U_REGS + 16
        MOV2    r1, R                   ; ST is in the upper half
        MOVI2   r2, 36
        LSR2    r1, r2
        MOVI2   r2, 2                   ; I
        AND2    r2, r1
        B       NE, exc
        MOVI2   r2, 1                   ; E
        AND2    r2, r1
        B       EQ, @back
        LDR3    r1, r31, U_REGS + 8
        LDR3    r2, r31, U_REGS + 16
        LDR3    r0, r31, U_REGS
        .rept   10
        STR3    r#, r31, U_REGS + 80 * 0 + 8 * #
        .endr
        .rept   10
        STR3    r1#, r31, U_REGS + 80 * 1 + 8 * #
        .endr
        .rept   10
        STR3    r2#, r31, U_REGS + 80 * 2 + 8 * #
        .endr
        CALL    w_pause
        .rept   10
        LDR3    r#, r31, U_REGS + 80 * 0 + 8 * #
        .endr
        .rept   10
        LDR3    r1#, r31, U_REGS + 80 * 1 + 8 * #
        .endr
        .rept   10
        LDR3    r2#, r31, U_REGS + 80 * 2 + 8 * #
        .endr
        RTI
@back:  LDR3    r0, r31, U_REGS
        LDR3    r1, r31, U_REGS + 8
        LDR3    r2, r31, U_REGS + 16
        RTI

; ---------------------------------------------------------------- timer 0: every millisecond
; MILLIS + 1; and round the ring: the tasks in MS, whose U_MS is not 0, count down, and wake at 0
irq_timer0:
        PUSHR   r0
        PUSHR   r1
        PUSHR   r2
        DUP
        LIT     TIMERS
        MOVR    r0, T
        MOVI2   r1, 3                   ; F, OVR
        STRW3   r1, r0, 12
        LDR3    r0, r30, G_MILLIS
        INCR    r0
        STR3    r0, r30, G_MILLIS
        LIT     OP_UP
        MOVR    r0, T
@task:  LDR3    r1, r0, U_MS
        CMPI2   r1, 0
        B       EQ, @next
        ADDI2   r1, -1
        STR3    r1, r0, U_MS
        B       NE, @next
        MOVI2   r2, 1
        STR3    r2, r0, U_STATUS
@next:  LDR3    r0, r0, U_LINK
        CMPR    T, r0
        B       NE, @task
        DROP
        POPR    r2
        POPR    r1
        POPR    r0
        RTI

; ---------------------------------------------------------------- UART0
irq_uart0:
        PUSHR   r0
        PUSHR   r1
        PUSHR   r2
        PUSHR   r3
        PUSHR   r4
        PUSHR   r5
        PUSHR   r6
        DUP
        LIT     UART0
        MOVR    r0, T
        LIT     Q_SIZE - 1
        MOVR    r5, T
        ; ---- received bytes into the input queue
        LIT     INQ
        MOVR    r6, T
        LDR3    r2, r30, G_INHEAD
@rx:    LDRW3   T, r0, 0
        MOVR    r1, T
        LSRI    9                       ; C = VALID
        B       CC, @rxend
        ADD3    r3, r2, r6
        MOV2    r4, r2
        INCR    r4
        AND2    r4, r5
        LDR3    T, r30, G_INTAIL
        CMPR    T, r4
        B       EQ, @lost
        STRB    r1, r3
        MOV2    r2, r4
        GOTO    @rx
@lost:  LDR3    T, r30, G_LOST
        INC
        STR3    T, r30, G_LOST
        GOTO    @rx
@rxend: LDR3    r1, r30, G_INHEAD
        CMP2    r1, r2
        B       EQ, @tx
        STR3    r2, r30, G_INHEAD
        MOVI2   r2, 0                   ; who waits for it?
        MOVI2   r3, 1
        LDR3    r1, r30, G_INWAIT
        CMPI2   r1, 0
        B       EQ, @tx
        STR3    r2, r30, G_INWAIT
        STR3    r3, r1, U_STATUS
        ; ---- the output queue into the FIFO, as much as there is room
@tx:    LIT     OUTQ
        MOVR    r6, T
        LDR3    r2, r30, G_OUTTAIL
        LDR3    r4, r30, G_OUTHEAD
@txl:   CMP2    r2, r4
        B       EQ, @empty
        LDRW3   T, r0, 4
        LSRI    2                       ; C = TXF
        B       CS, @txend
        ADD3    r3, r2, r6
        LDRB    r1, r3
        STRW3   r1, r0, 0
        INCR    r2
        AND2    r2, r5
        GOTO    @txl
@empty: MOVI2   r1, 1                   ; nothing left: only RXIE
        STRW3   r1, r0, 12
@txend: LDR3    r1, r30, G_OUTTAIL
        CMP2    r1, r2
        B       EQ, @end
        STR3    r2, r30, G_OUTTAIL
        LDR3    r1, r30, G_OUTWAIT      ; who waits for room?
        CMPI2   r1, 0
        B       EQ, @end
        MOVI2   r2, 0
        MOVI2   r3, 1
        STR3    r2, r30, G_OUTWAIT
        STR3    r3, r1, U_STATUS
@end:   DROP
        POPR    r6
        POPR    r5
        POPR    r4
        POPR    r3
        POPR    r2
        POPR    r1
        POPR    r0
        RTI

; ---------------------------------------------------------------- UART1 to 8, timers 1 to 3, the interrupt inputs (devices.fs), Ethernet (net.fs), the picture decoder (picture.fs): interrupt T.
; Its record in EVENTS: how often it came, or how many bytes; the task that waits; what is seen; the bytes that were lost
irq_event:
        PUSHR   r0                      ; (through T)
        MOV2    r0, S
        PUSHR   r1
        PUSHR   r2
        PUSHR   r3
        PUSHR   r4
        PUSHR   r5
        PUSHR   r6
        PUSHR   r7
        DUP
        MOV2    r1, r0
        MOVR    T, r1
        LSLI    5
        MOVR    r2, T
        LIT     EVENTS
        MOVR    r0, T
        ADD2    r2, r0                  ; the record
        CMPI2   r1, 32
        B       HS, @xint
        CMPI2   r1, 6                   ; Ethernet: off until NETWORK has taken all frames
        B       EQ, @xint
        CMPI2   r1, 27                  ; the picture decoder: off until J-SLEEP waits again
        B       EQ, @xint
        CMPI2   r1, 15
        B       LO, @timer1
        CMPI2   r1, 23
        B       LO, @uart
        ADDI2   r1, -21                 ; 23, 24: timers 2, 3
        GOTO    @timer
@timer1:
        MOVI2   r1, 1
@timer: MOVR    T, r1
        LSLI    4
        MOVR    r1, T
        LIT     TIMERS
        MOVR    r0, T
        ADD2    r0, r1
        MOVI2   r3, 3                   ; F, OVR
        STRW3   r3, r0, 12
@count: LDR3    r3, r2, 0
        INCR    r3
        STR3    r3, r2, 0
@wake:  LDR3    r1, r2, 8
        CMPI2   r1, 0
        B       EQ, @end
        MOVI2   r3, 1
        STR3    r3, r1, U_STATUS
@end:   DROP
        POPR    r7
        POPR    r6
        POPR    r5
        POPR    r4
        POPR    r3
        POPR    r2
        POPR    r1
        POPR    r0
        DROP                            ; the number
        RTI
@xint:  MOVI2   r4, 1
        LSL2    r4, r1
        LIT     IRQC
        MOVR    r0, T
        LDR3    r3, r0, $10             ; IRQ_EDGE
        AND2    r3, r4
        CMPI2   r3, 0
        B       NE, @edge
        STR3    r4, r0, $30             ; by level: off, until the program has served the device
        GOTO    @count
@edge:  STR3    r4, r0, 0               ; its flag away
        GOTO    @count
@uart:  MOVR    T, r1
        LSLI    12
        MOVR    r1, T
        LIT     UART0 - (14 << 12)
        MOVR    r0, T
        ADD2    r0, r1                  ; its registers
        LIT     UARTQ - (15 << 12)
        MOVR    r5, T
        ADD2    r5, r1                  ; its queue
        LIT     4095
        MOVR    r7, T
        LDR3    r3, r2, 0
        LDR3    r6, r2, 16
@rx:    LDRW3   T, r0, 0
        MOVR    r4, T
        LSRI    9                       ; C = VALID
        B       CC, @rxend
        SUB3    r1, r3, r6
        CMP2    r7, r1
        B       LO, @lost               ; the queue is full
        MOV2    r1, r3
        AND2    r1, r7
        ADD2    r1, r5
        STRB    r4, r1
        INCR    r3
        GOTO    @rx
@lost:  LDR3    T, r2, 24
        INC
        STR3    T, r2, 24
        GOTO    @rx
@rxend: STR3    r3, r2, 0
        GOTO    @wake

; ---------------------------------------------------------------- the video unit: a picture is over
irq_frame:
        PUSHR   r0
        PUSHR   r1
        DUP
        LIT     VIDEO
        MOVR    r0, T
        MOVI2   r1, 2
        STRW3   r1, r0, V_IRQSTAT
        LDR3    T, r30, G_FRAMES
        INC
        STR3    T, r30, G_FRAMES
        DROP
        POPR    r1
        POPR    r0
        RTI

; ---------------------------------------------------------------- the sound: a bank has been played; the next BLEN samples from the ring
; (sound.fs) into it, silence where there are none. 512 samples take about 0.15 ms
irq_sound:
        PUSHR   r0
        PUSHR   r1
        PUSHR   r2
        PUSHR   r3
        PUSHR   r4
        PUSHR   r5
        PUSHR   r6
        PUSHR   r7
        PUSHR   r8
        PUSHR   r9
        DUP
        LIT     SOUND
        MOVR    r0, T
@next:  LDRW3   r1, r0, $18             ; BSTATUS
        MOVR    T, r1
        LSRI    5
        MOVI2   r4, 3
        ANDR    T, r4
        CMPI2   T, 0
        B       EQ, @end
        MOVR    r3, T                   ; DONE1, DONE0
        MOVI2   r2, 0                   ; the bank: first the one that is waited for
        MOVR    T, r1
        LSRI    3                       ; C = BANK
        B       CC, @a
        MOVI2   r2, 1
@a:     MOV2    r4, r2                  ; its bit
        INCR    r4
        MOV2    r5, r3
        AND2    r5, r4
        CMPI2   r5, 0
        B       NE, @fill
        MOV2    r4, r3                  ; only the other one
        MOV2    r2, r3
        DECR    r2
@fill:  MOVR    T, r4
        LSLI    5
        STRW3   T, r0, $18              ; DONE away
        LIT     BANKS
        MOVR    r5, T
        MOVR    T, r2
        LSLI    14
        ADDR    T, r5
        MOVR    r5, T                   ; where to
        LDRW3   r6, r0, $1C             ; BLEN
        LDR3    r1, r30, G_SND
        LDR3    r7, r30, G_SNDMASK
        LDR3    r8, r30, G_SNDTAIL
        LDR3    r2, r30, G_SNDHEAD
        SUB3    r9, r2, r8
        AND2    r9, r7
        MOVR    T, r9
        LSRI    2
        MOVR    r9, T                   ; so many samples are there
        MIN2    r9, r6                  ; so many are taken
        SUB2    r6, r9                  ; and so many are silence
        LDR3    r2, r30, G_SNDGAP
        CMPI2   r9, 0
        B       EQ, @none
        CMPI2   r2, 0
        B       LT, @first
        LDR3    T, r30, G_SNDMISS       ; the sound goes on: the silence before was a gap
        ADDR    T, r2
        STR3    T, r30, G_SNDMISS
@first: STR3    r6, r30, G_SNDGAP
        LDR3    T, r30, G_SNDFILLS
        INC
        STR3    T, r30, G_SNDLAST
        DECR    r9
@copy:  ADD3    r2, r1, r8
        LDRW    r2, r2
        STRW    r2, r5
        ADDI2   r5, 4
        ADDI2   r8, 4
        AND2    r8, r7
        NEXT2   r9, @copy
        STR3    r8, r30, G_SNDTAIL
        GOTO    @rest
@none:  CMPI2   r2, 0
        B       LT, @rest
        ADD2    r2, r6
        STR3    r2, r30, G_SNDGAP
@rest:  CMPI2   r6, 0
        B       EQ, @ready
        MOVI2   r2, 0
        DECR    r6
@zero:  STRW    r2, r5
        ADDI2   r5, 4
        NEXT2   r6, @zero
@ready: STRW3   r4, r0, $20             ; READY
        LDR3    T, r30, G_SNDFILLS
        INC
        STR3    T, r30, G_SNDFILLS
        GOTO    @next
@end:   DROP
        POPR    r9
        POPR    r8
        POPR    r7
        POPR    r6
        POPR    r5
        POPR    r4
        POPR    r3
        POPR    r2
        POPR    r1
        POPR    r0
        RTI

; ---------------------------------------------------------------- the mouse, while it is followed (mouse.fs), and
; the keyboard: its reports into the queue KBQ, as they are; the task
; KEYBOARD (keyboard.fs) makes characters of them. When KBQ is full a report takes the place of the last one: the last state is right
irq_kbd:
        PUSHR   r0
        PUSHR   r1
        PUSHR   r2
        PUSHR   r3
        PUSHR   r4
        PUSHR   r5
        DUP
        LIT     KBD
        MOVR    r0, T
        LDRW3   T, r0, $10              ; STATUS
        LSRI    2                       ; C = MOUSE
        B       CC, @keys
        LDR3    T, r30, G_MOUSE
        CMPI2   T, 0
        B       EQ, @keys
        ; ---- the mouse: what it did since the last time
        LDR3    r2, r0, 8
        LDR3    r3, r30, G_COLS
        MOVI2   r5, 0
        MOVR    T, r3                   ; the picture has 8 * COLS dots a line
        LSLI    3
        DEC
        MOVR    r4, T
        MOVR    T, r2
        LSLI    48
        ASRI    48
        LDR3    r1, r30, G_MX
        ADDR    T, r1
        MOVR    r1, T
        MIN2    r1, r4
        MAX2    r1, r5
        STR3    r1, r30, G_MX
        LDR3    T, r30, G_HIGH
        DEC
        MOVR    r4, T
        MOVR    T, r2
        LSLI    32
        ASRI    48
        LDR3    r3, r30, G_MY
        ADDR    T, r3
        MOVR    r3, T
        MIN2    r3, r4
        MAX2    r3, r5
        STR3    r3, r30, G_MY
        MOVR    T, r2
        LSLI    16
        ASRI    48
        LDR3    r4, r30, G_MWHEEL
        ADDR    T, r4
        STR3    T, r30, G_MWHEEL
        MOVR    T, r2
        LSLI    8
        LSRI    56
        STR3    T, r30, G_MBUT
        MOVR    T, r2
        LSRI    56                      ; the buttons that went down
        MOVR    r2, T
        CMPI2   r2, 0
        B       EQ, @show
        STR3    r1, r30, G_MCLICKX
        STR3    r3, r30, G_MCLICKY
        .rept   3
        MOVI2   r5, 1
        AND2    r5, r2
        LDR3    T, r30, G_MCLICKS + 8 * #
        ADDR    T, r5
        STR3    T, r30, G_MCLICKS + 8 * #
        MOVR    T, r2
        LSRI    1
        MOVR    r2, T
        .endr
@show:  LDR3    T, r30, G_MOUSE
        LSRI    2                       ; C = the pointer
        B       CC, @keys
        LDR3    r4, r30, G_MHOTY
        SUB2    r3, r4
        LDR3    r4, r30, G_MHOTX
        SUB2    r1, r4
        LIT     $FFFF
        MOVR    r4, T
        AND2    r1, r4
        MOVR    T, r3
        LSLI    16
        ADDR    T, r1
        MOVR    r3, T
        LIT     VIDEO + V_SPRITES
        MOVR    r4, T
        STRW    r3, r4                  ; sprite 0: y and x
@keys:  LIT     KBQ
        MOVR    r3, T
        MOVI2   r5, KBQ_SIZE - 1
        LDR3    r1, r30, G_KBHEAD
@next:  LDR3    T, r0, 0                ; KEYS
        MOVR    r2, T
        LSRI    9                       ; C = VALID
        B       CC, @done
        MOV2    r4, r1
        INCR    r4
        AND2    r4, r5
        LDR3    T, r30, G_KBTAIL
        CMPR    T, r4
        B       NE, @room
        DECR    r1
        AND2    r1, r5
@room:  MOVR    T, r1
        LSLI    3
        ADDR    T, r3
        STR     r2, T
        INCR    r1
        AND2    r1, r5
        GOTO    @next
@done:  STR3    r1, r30, G_KBHEAD
        LDR3    r0, r30, G_KBTASK
        CMPI2   r0, 0
        B       EQ, @end
        MOVI2   r1, 1
        STR3    r1, r0, U_STATUS
@end:   DROP
        POPR    r5
        POPR    r4
        POPR    r3
        POPR    r2
        POPR    r1
        POPR    r0
        RTI

; ================================================================ the screen
; COLS x ROWS cells of 32 bits (../display/video.md, "The text layer") at TEXT. The rows WTOP .. WTOP + WROWS - 1 are the text window: its
; text goes round by WOFF rows, so scrolling writes one row. All of this uses r0 .. r5 and r13 only.

; row_text: r1, a row of the screen, becomes the row of the text that it shows. Uses r2 .. r4
row_text:
        LDR3    r2, r30, G_WTOP
        CMP2    r1, r2
        B       LO, @ret
        LDR3    r4, r30, G_WROWS
        ADD3    r3, r2, r4              ; the row below the window
        CMP2    r1, r3
        B       HS, @ret
        LDR3    r2, r30, G_WOFF
        ADD2    r1, r2
        CMP2    r1, r3
        B       LO, @ret
        SUB2    r1, r4
@ret:   RET
; row_addr: r0 = the address of the text's row r1. Uses r2
row_addr:
        ADD3    r0, r1, r1
        ADD2    r0, r0
        ADD2    r0, r1                  ; 5 * the row
        LDR3    r2, r30, G_SHIFT
        LSL2    r0, r2
        LDA     r2, TEXT
        ADD2    r0, r2
        RET
; cell_addr: r0 = the address of the cursor's cell. Uses r1 .. r4
cell_addr:
        LDR3    r1, r30, G_ROW
        CALL    row_text
        CALL    row_addr
        LDR3    r3, r30, G_COL
        ADD2    r3, r3
        ADD2    r3, r3
        ADD2    r0, r3
        RET
; set_window: the text window's register. Uses r1 .. r3
set_window:
        LDR3    r1, r30, G_WOFF
        MOVI2   r3, 8
        LSL2    r1, r3
        LDR3    r2, r30, G_WROWS
        OR2     r1, r2
        LSL2    r1, r3
        LDR3    r2, r30, G_WTOP
        OR2     r1, r2
        LDA     r2, VIDEO
        STRW3   r1, r2, V_WIN
        RET
; blank_rows: r3 rows of the text, from row r1 on: spaces in COLOURS. Uses r0 .. r3
blank_rows:
        CALL    row_addr
        ADD3    r2, r3, r3
        ADD2    r2, r2
        ADD2    r3, r2                  ; 5 * the rows
        LDR3    r2, r30, G_SHIFT
        ADDI2   r2, -3
        LSL2    r3, r2
        DECR    r3                      ; two cells at a time
        LDR3    r1, r30, G_COLOURS
        MOVI2   r2, ' '
        OR2     r1, r2
        MOVI2   r2, 32
        LSL3    r2, r1, r2
        OR2     r1, r2
@l:     STR     r1, r0
        INCWR   r0
        NEXT    r3, @l
        RET

; The cursor is a FLASH cell, there while a task waits in KEY. G_CURSOR: its cell's address, 0: it is not shown
cursor_hide:                            ; uses r0 .. r2
        LDR3    r0, r30, G_CURSOR
        CMPI2   r0, 0
        B       EQ, cursor_ret
        MOVI2   r2, 0
        STR3    r2, r30, G_CURSOR
        LDRW    r1, r0
        LDA     r2, FLASH
        OR2     r1, r2
        XOR2    r1, r2
        STRW    r1, r0
cursor_ret:
        RET
cursor_show:                            ; uses r0 .. r4
        LDR3    r0, r30, G_INWAIT
        CMPI2   r0, 0
        B       EQ, cursor_ret
        CALL    cell_addr
        STR3    r0, r30, G_CURSOR
        LDRW    r1, r0
        LDA     r2, FLASH
        OR2     r1, r2
        STRW    r1, r0
        RET

; scr_putc: the character r5 at the cursor. CR, LF and BS move it, other control codes do nothing
scr_putc:
        CALL    cursor_hide
        CMPI2   r5, ' '
        B       LO, @ctrl
        CALL    cell_addr
        LDR3    r1, r30, G_COLOURS
        STRW    r1, r0
        STRB    r5, r0
        LDR3    r1, r30, G_COL
        INCR    r1
        STR3    r1, r30, G_COL
        LDR3    r2, r30, G_COLS
        CMP2    r1, r2
        B       LO, cursor_show
        MOVI2   r1, 0
        STR3    r1, r30, G_COL
        GOTO    @lf
@ctrl:  LDR3    r1, r30, G_COL
        CMPI2   r5, 13
        B       NE, @bs
        MOVI2   r1, 0
@col:   STR3    r1, r30, G_COL
        GOTO    cursor_show
@bs:    CMPI2   r5, 8
        B       NE, @nl
        CMPI2   r1, 0
        B       EQ, cursor_show
        DECR    r1
        GOTO    @col
@nl:    CMPI2   r5, 10
        B       NE, cursor_show
        ; the cursor one row down; from the text window's last row the window scrolls up; below it the screen's last row is the end
@lf:    LDR3    r1, r30, G_ROW
        INCR    r1
        LDR3    r2, r30, G_WTOP
        LDR3    r3, r30, G_WROWS
        ADD2    r2, r3
        CMP2    r1, r2
        B       EQ, @scroll
        LDR3    r3, r30, G_ROWS
        CMP2    r1, r3
        B       HS, cursor_show
        STR3    r1, r30, G_ROW
        GOTO    cursor_show
@scroll:
        LDR3    r1, r30, G_WOFF
        INCR    r1
        CMP2    r1, r3
        B       LO, @off
        MOVI2   r1, 0
@off:   STR3    r1, r30, G_WOFF
        CALL    set_window
        LDR3    r1, r30, G_ROW          ; the window's last row
        CALL    row_text
        MOVI2   r3, 1
        CALL    blank_rows
        GOTO    cursor_show

; scr_cls: all rows blank, scr_page: those of the text window; the cursor at its top
scr_cls:
        MOVI2   r5, 0
        LDR3    r3, r30, G_ROWS
        GOTO    scr_blank
scr_page:
        LDR3    r5, r30, G_WTOP
        LDR3    r3, r30, G_WROWS
scr_blank:
        MOVI2   r1, 0
        STR3    r1, r30, G_WOFF
        STR3    r1, r30, G_COL
        STR3    r1, r30, G_CURSOR
        MOV2    r1, r5
        CALL    blank_rows
        LDR3    r1, r30, G_WTOP
        STR3    r1, r30, G_ROW
        CALL    set_window
        GOTO    cursor_show

; scr_mode: r5 columns, r0 rows, r3 = 7 for 160, 6 for 80 columns, r4 their font: the table T, pairs of a register and its value; then everything blank. T is dropped
scr_mode:
        STR3    r5, r30, G_COLS
        STR3    r3, r30, G_SHIFT
        STR3    r0, r30, G_ROWS
        MOV2    r1, r3
        ADDI2   r1, -3                  ; 16 or 8 lines a row
        LSL2    r0, r1
        STR3    r0, r30, G_HIGH
        LDR3    r1, r30, G_COLOURS
        LDA     r2, $F00                ; the font in COLOURS
        OR2     r1, r2
        XOR2    r1, r2
        MOVI2   r2, 8
        LSL2    r4, r2
        OR2     r1, r4
        STR3    r1, r30, G_COLOURS
        MOVI2   r1, 0
        STR3    r1, r30, G_WTOP
        LDR3    r1, r30, G_ROWS
        STR3    r1, r30, G_WROWS
        CALL    scr_cls
scr_regs:                               ; ( table -- )
        LDA     r2, VIDEO
@l:     LDRW3   r0, T, 0
        LDRW3   r1, T, 4
        LDA     r3, $FFFF
        CMP2    r0, r3
        B       EQ, @end
        ADD2    r0, r2
        STRW    r1, r0
        ADDI2   T, 8
        GOTO    @l
@end:   DROP
        RET
        .align  4
mode_160:                               ; 1280 x 720, cells of 8 x 16
        .word   V_MODE, $103, V_TBASE, TEXT, V_TSTRIDE, 640, V_TSIZE, 160 | ROWS << 16, V_TSCROLL, 0
        .word   V_TPOS, 0, V_TVIEW, 1280 | 720 << 16, V_TCTRL, 3, $FFFF, 0
mode_80:                                ; 640 x 360, each pixel twice as large, cells of 8 x 8
        .word   V_MODE, $113, V_TBASE, TEXT, V_TSTRIDE, 320, V_TSIZE, 80 | ROWS << 16, V_TSCROLL, 0
        .word   V_TPOS, 0, V_TVIEW, 640 | 360 << 16, V_TCTRL, 1, $FFFF, 0
mode_60:                                ; 640 x 480 on the cable too, cells of 8 x 8: flo32's screen
        .word   V_MODE, $100, V_TBASE, TEXT, V_TSTRIDE, 320, V_TSIZE, 80 | 60 << 16, V_TSCROLL, 0
        .word   V_TPOS, 0, V_TVIEW, 640 | 480 << 16, V_TCTRL, 1, $FFFF, 0
mode_off:                               ; COLD: the graphics, the sprites and the copper off, the frame interrupt on
        .word   V_GCTRL, $FF0A, V_SCTRL, 0, V_CCTRL, 0, V_BACK, 0, V_TBLINK, 30, V_IRQSTAT, 15, V_IRQCTRL, 2, $FFFF, 0

; ================================================================ COLD
; From the boot loader: VEC = the table above, r1 = where the image came from. INTR 0 and a push that fails come here too, perhaps
; out of a device's handler; so an RTI first, which makes E = 0, I = 0, LEVEL = 0
cold:   CLRE
        MOVI2   r0, 0
        MOV2    RSPL, r0
        MOV2    RSPH, r0
        LIT     OP_R0 - 64
        MOVR    RSP, T
        LIT     @go
        MOVR    R, T
        RTI
@go:    MOVI2   r0, 0
        MOV2    PSPL, r0                ; no limits yet
        MOV2    PSPH, r0
        MOV2    RSPL, r0
        MOV2    RSPH, r0
        MOV2    LSPL, r0
        MOV2    LSPH, r0
        MOV2    FST, r0
        LIT     OP_S0
        MOVR    PSP, T
        LIT     OP_R0
        MOVR    RSP, T
        LIT     GP_BASE
        MOVR    r30, T
        LIT     OP_UP
        MOVR    r31, T
        LIT     IRQC                    ; no device interrupts
        MOVR    r2, T
        STR3    r0, r2, IRQ_ENABLE

        ; ---- the globals, the word lists, OPERATOR's user area: 4 KB of 0
        LIT     SYSTEM
        MOVR    r2, T
        LIT     511
        MOVR    r3, T
@clear: STR     r0, r2
        INCWR   r2
        NEXT    r3, @clear
        STR3    r1, r30, G_BOOTED
        MOVI2   r2, 15
        STR3    r2, r30, G_INLMAX
        LIT     DICT_END
        STR3    T, r30, G_DICTEND
        STR3    T, r30, G_FHEAP
        LIT     LHEAP
        STR3    T, r30, G_LHEAP
        LIT     LEAVES
        STR3    T, r30, G_LSP
        LIT     wl_init                 ; the four word lists: the kernel's words
        MOVR    r2, T
        LIT     WL_FORTH
        MOVR    r3, T
        MOVI2   r4, 4 * NTHREADS - 1
@lists: LDR     r5, r2
        STR     r5, r3
        INCWR   r2
        INCWR   r3
        NEXT    r4, @lists

        LIT     p_ops                   ; the words that the peephole knows: their place in p_ops
        MOVR    r2, T
        MOVI2   r3, 0
@ops:   INCR    r3
        LDR     r4, r2
        ADDI2   r2, 24
        CMPI2   r4, 0
        B       EQ, @opsend
        STRB3   r3, r4, H_PEEP
        GOTO    @ops
@opsend:
        ; ---- OPERATOR, alone in the ring of tasks
        MOVI2   r2, 1
        STR3    r2, r31, U_STATUS
        STR3    r31, r31, U_LINK
        LIT     OP_S0
        STR3    T, r31, U_S0
        INC
        STR3    T, r31, U_PSPH          ; empty, the check on
        LIT     OP_PSTACK - 8 + 1
        STR3    T, r31, U_PSPL
        LIT     OP_R0
        STR3    T, r31, U_R0
        INC
        STR3    T, r31, U_RSPH
        LIT     OP_RSTACK + RS_ROOM - 8 + 1
        STR3    T, r31, U_RSPL
        MOVI2   r2, 10
        STR3    r2, r31, U_BASE
        LIT     kernel_end
        STR3    T, r31, U_DP
        LIT     OP_TIB
        STR3    T, r31, U_TIB
        LIT     OP_WORD
        STR3    T, r31, U_WORD
        LIT     OP_HOLD
        STR3    T, r31, U_HOLD
        STR3    T, r31, U_HLD
        LIT     OP_PAD
        STR3    T, r31, U_PAD
        LIT     WL_FORTH                ; the FORTH text defines into FORTH, and finds SYSTEM's words too
        STR3    T, r31, U_CURRENT
        STR3    T, r31, U_CONTEXT + 8
        LIT     WL_COMPUTER
        STR3    T, r31, U_CONTEXT + 16
        LIT     WL_SYSTEM
        STR3    T, r31, U_CONTEXT
        MOVI2   r2, 3
        STR3    r2, r31, U_NORDER
        LIT     w_pkey
        STR3    T, r31, U_KEY
        LIT     w_pemit
        STR3    T, r31, U_EMIT

        ; ---- the interrupts' stacks, then all limits on
        LIT     I_S0
        MOVR    iPSP, T
        INC
        MOVR    iPSPH, T
        LIT     I_PSTACK - 8 + 1
        MOVR    iPSPL, T
        LIT     I_R0
        MOVR    iRSP, T
        INC
        MOVR    iRSPH, T
        LIT     I_RSTACK + RS_ROOM - 8 + 1
        MOVR    iRSPL, T
        LDR3    r2, r31, U_PSPL
        MOV2    PSPL, r2
        LDR3    r2, r31, U_PSPH
        MOV2    PSPH, r2
        LDR3    r2, r31, U_RSPL
        MOV2    RSPL, r2
        LDR3    r2, r31, U_RSPH
        MOV2    RSPH, r2

        ; ---- UART0: the speed stays as it is
        LIT     UART0
        MOVR    r2, T
        MOVI2   r3, 1                   ; RXIE
        STRW3   r3, r2, 12
        ; ---- timer 0: a millisecond
        LIT     BOARD
        LDRW3   T, T, 4                 ; the clock's rate
        PUSHL   1000
        UDIV
        LDA     r2, TIMERS
        STRW3   T, r2, 4                ; PERIOD
        MOVI2   r3, 3
        STRW3   r3, r2, 12              ; FLAGS cleared
        STRW3   r3, r2, 0               ; EN, IE
        LIT     (1 << IRQ_UART0) | (1 << IRQ_TIMER0)
        MOVR    r3, T
        LIT     IRQC
        MOVR    r2, T
        STR3    r3, r2, IRQ_ON
        SETE

        ; ---- the screen, the keyboard
        LDA     r1, COLOURS0
        STR3    r1, r30, G_COLOURS
        PUSHL   mode_off
        CALL    scr_regs
        CALL    w_160
        LDA     r2, KBD
        MOVI2   r3, 0
        STRW3   r3, r2, $18             ; LEDS
        MOVI2   r3, 5                   ; KIE, TXEN
        STRW3   r3, r2, $14
        LIT     (1 << IRQ_FRAME) | (1 << IRQ_KBD)
        MOVR    r3, T
        LDA     r2, IRQC
        STR3    r3, r2, IRQ_ON

        ; ---- the words that are written in FORTH
        PUSHL   fs_text
        PUSHL   fs_end - fs_text
        CALL    eval_catch
        PUSHL   tasks_text
        PUSHL   tasks_end - tasks_text
        CALL    eval_catch
        PUSHL   screen_text
        PUSHL   screen_end - screen_text
        CALL    eval_catch
        PUSHL   blocks_text
        PUSHL   blocks_end - blocks_text
        CALL    eval_catch
.ifdef TEST
        LIT     test_done               ; once: not again at COLD
        LDR     r0, T
        STR     T, T
        CMPI2   r0, 0
        B       NE, @tested
        PUSHL   test_text
        PUSHL   test_end - test_text
        CALL    eval_catch
@tested:
.endif
        LIT     WL_FORTH                ; the search order from here on: FORTH COMPUTER, then ROOT
        STR3    T, r31, U_CONTEXT
        LIT     WL_COMPUTER
        STR3    T, r31, U_CONTEXT + 8
        MOVI2   r2, 2
        STR3    r2, r31, U_NORDER
        CALL    w_cr
        ZDOTQ   "flo64 FORTH, "
        CALL    w_unused
        CALL    w_udot
        ZDOTQ   "bytes free"
        CALL    w_cr
        LDR3    r0, r30, G_AUTOLOAD     ; the card's blocks for the start
        CMPI2   r0, 0
        B       EQ, @quit
        PUSHR   r0
        CALL    w_catch
        CMPI2   T, 0
        B       EQ, @drop
        CALL    error_msg
        GOTO    w_quit
@drop:  DROP
@quit:  GOTO    w_quit
; eval_catch ( a n -- ): EVALUATE; an error is shown, with the text behind which it happened
eval_catch:
        PUSHL   w_evaluate
        CALL    w_catch
        CMPI2   T, 0
        B       EQ, @ok
        CALL    error_msg
        DROP                            ; ( a n ), or what was there
        DROP
        LDR3    r0, r30, G_ERRAT        ; the 60 characters before the place
        ADDI2   r0, -60
        MOVI2   r3, 60
        PUSHR   r0
        PUSHR   r3
        CALL    w_type
        GOTO    w_cr
@ok:    DROP
        RET

; ================================================================ the stacks' words
        HEAD    w_dup, "DUP", 0, 1
        DUP
        RET
        HEAD    w_drop, "DROP", 0, 1
        DROP
        RET
        HEAD    w_swap, "SWAP", 0, 1
        SWAP
        RET
        HEAD    w_over, "OVER", 0, 1
        OVER
        RET
        HEAD    w_nip, "NIP", 0, 1
        NIP
        RET
        HEAD    w_tuck, "TUCK", 0, 1
        TUCK
        RET
        HEAD    w_rot, "ROT", 0, 1
        ROT
        RET
        HEAD    w_mrot, "-ROT", 0, 1
        DROT
        RET
        HEAD    w_2dup, "2DUP", 0, 2
        OVER
        OVER
        RET
        HEAD    w_2drop, "2DROP", 0, 2
        DROP
        DROP
        RET
        HEAD    w_2swap, "2SWAP", 0, 6
        ROT
        PUSH
        DROP
        ROT
        DUP
        POP
        RET
        HEAD    w_2over, "2OVER", 0, 15
        LDR3    r0, PSP, 16             ; ( a b c d -- a b c d a b )
        LDR3    r1, PSP, 8
        DIP
        TUCK
        MOV2    S, r0
        MOVR    T, r1
        RET
        HEAD    w_qdup, "?DUP", 0, 0
        CMPI2   T, 0
        B       EQ, @r
        DUP
@r:     RET
        HEAD    w_pick, "PICK", 0, 0
        DIP                             ; ( xu .. x0 u -- xu .. x0 xu )
        LSLI    3
        MOV2    r0, PSP
        ADDR    T, r0
        LDR3    T, T, 8
        ADDI2   PSP, 8
        RET
        HEAD    w_depth, "DEPTH", 0, 12
        MOV2    r0, PSP
        DUP
        LDR3    T, r31, U_S0
        SUBR    T, r0
        ASRI    3
        RET
        HEAD    w_tor, ">R", F_COMPILE, 2
        PUSH
        DROP
        RET
        HEAD    w_rfrom, "R>", F_COMPILE, 2
        DUP
        POP
        RET
        HEAD    w_rfetch, "R@", F_COMPILE, 3
        DUP
        MOVR    T, R
        RET
        HEAD    w_2tor, "2>R", F_COMPILE, 5
        SWAP
        PUSH
        DROP
        PUSH
        DROP
        RET
        HEAD    w_2rfrom, "2R>", F_COMPILE, 5
        DUP
        POP
        DUP
        POP
        SWAP
        RET
        HEAD    w_2rfetch, "2R@", F_COMPILE, 8
        DUP
        LDR3    T, RSP, 8
        DUP
        MOVR    T, R
        RET
        HEAD    w_rdup, "RDUP", F_COMPILE, 1
        RDUP
        RET
        HEAD    w_rdrop, "RDROP", F_COMPILE, 1
        RDROP
        RET

; ================================================================ arithmetic
        HEAD    w_plus, "+", 0, 1
        ADD
        RET
        HEAD    w_minus, "-", 0, 1
        SUB
        RET
        HEAD    w_and, "AND", 0, 1
        AND
        RET
        HEAD    w_or, "OR", 0, 1
        OR
        RET
        HEAD    w_xor, "XOR", 0, 1
        XOR
        RET
        HEAD    w_invert, "INVERT", 0, 1
        INV
        RET
        HEAD    w_negate, "NEGATE", 0, 1
        NEG
        RET
        HEAD    w_1plus, "1+", 0, 1
        INC
        RET
        HEAD    w_1minus, "1-", 0, 1
        DEC
        RET
        HEAD    w_2star, "2*", 0, 1
        LSL
        RET
        HEAD    w_2slash, "2/", 0, 1
        ASR
        RET
        HEAD    w_cellplus, "CELL+", 0, 1
        INCW
        RET
        HEAD    w_cells, "CELLS", 0, 2
        LSLI    3
        RET
        HEAD    w_charplus, "CHAR+", 0, 1
        INC
        RET
        HEAD    w_chars, "CHARS", 0, 1
        NOP
        RET
        HEAD    w_abs, "ABS", 0, 3
        ABS     T, T
        RET
        HEAD    w_min, "MIN", 0, 5
        MIN3    T, S, T
        NIP
        RET
        HEAD    w_max, "MAX", 0, 5
        MAX3    T, S, T
        NIP
        RET
        HEAD    w_umin, "UMIN", 0, 5
        MINU3   T, S, T
        NIP
        RET
        HEAD    w_umax, "UMAX", 0, 5
        MAXU3   T, S, T
        NIP
        RET
        HEAD    w_lshift, "LSHIFT", 0, 5
        LSL3    T, S, T
        NIP
        RET
        HEAD    w_rshift, "RSHIFT", 0, 5
        LSR3    T, S, T
        NIP
        RET
        HEAD    w_arshift, "ARSHIFT", 0, 5
        ASR3    T, S, T
        NIP
        RET
        HEAD    w_lrotate, "LROTATE", 0, 5
        ROL3    T, S, T
        NIP
        RET
        HEAD    w_rrotate, "RROTATE", 0, 5
        ROR3    T, S, T
        NIP
        RET
        HEAD    w_pcnt, "PCNT", 0, 3
        PCNT    T, T
        RET
        HEAD    w_clz, "CLZ", 0, 3
        CLZ     T, T
        RET
        HEAD    w_log2, "LOG2", 0, 7
        CLZ     T, T                    ; 63 - CLZ
        INV
        ADDI2   T, 64
        RET
        HEAD    w_star, "*", 0, 2
        MUL
        NIP
        RET
        HEAD    w_umstar, "UM*", 0, 2
        MUL
        SWAP
        RET
        HEAD    w_mstar, "M*", 0, 2
        SMUL
        SWAP
        RET
        HEAD    w_slash, "/", 0, 2
        DIV
        RET
        HEAD    w_mod, "MOD", 0, 2
        MOD
        RET
        HEAD    w_slashmod, "/MOD", 0, 2
        DIVMOD
        RET
        HEAD    w_uslash, "U/", 0, 2
        UDIV
        RET
        HEAD    w_umod, "UMOD", 0, 2
        UMOD
        RET
        HEAD    w_uslashmod, "U/MOD", 0, 2
        UDIVMOD
        RET
        HEAD    w_slashf, "/F", 0, 2
        DIVD
        RET
        HEAD    w_modf, "MODF", 0, 2
        MODD
        RET
        HEAD    w_slashmodf, "/MODF", 0, 2
        DIVMODD
        RET

; udiv: {r1, r0} / r2, unsigned, r1 below r2: r0 the quotient, r3 the remainder. T, S are used, r4 .. r29 not
udiv:   MOV2    T, r2
        MOV2    S, r0
        CMPI2   r1, 0
        B       NE, @long
        UDIVMOD
        MOVR    r0, T
        MOV2    r3, S
        RET
@long:  MOV2    TMPL, r0
        MOV2    S, r2
        MOV2    T, r1
        CLRC
        .rept   65
        DIVS
        .endr
        RORC
        MOVR    r3, T
        MOV2    r0, TMPL
        RET
; can_div: THROW if {r1, r0} / r2 does not fit: by 0, or too big
can_div:
        CMP2    r1, r2
        B       HS, @no
        RET
@no:    MOVI2   r0, -10
        CMPI2   r2, 0
        B       EQ, throw_r0
        MOVI2   r0, -11
        GOTO    throw_r0
        HEAD    w_ummod, "UM/MOD", 0, 0
        MOVR    r2, T                   ; ( ud u -- rem quot )
        DROP
        MOVR    r1, T
        MOV2    r0, S
        CALL    can_div
        CALL    udiv
        MOV2    S, r3
        MOVR    T, r0
        RET
        HEAD    w_smrem, "SM/REM", 0, 0
        MOVR    r2, T                   ; ( d n -- rem quot ), towards 0
        DROP
        MOVR    r1, T
        MOV2    r0, S
        MOV2    r8, r1                  ; the remainder's sign
        XOR3    r9, r1, r2              ; the quotient's
        MOVI2   r3, 0
        CMPI2   r1, 0
        B       PL, @pos
        SUB3    r0, r3, r0
        SBC3    r1, r3, r1
@pos:   ABS     r2, r2
        CALL    can_div
        CALL    udiv
        MOV2    S, r3
        MOVR    T, r0
        CMPI2   r9, 0
        B       PL, @qp
        NEG
@qp:    CMPI2   r8, 0
        B       PL, @rp
        MOVI2   r3, 0
        SUB3    S, r3, S
@rp:    RET
        HEAD    w_fmmod, "FM/MOD", 0, 0
        DUP                             ; ( d n -- rem quot ), rounded down
        PUSH
        DROP
        CALL    w_smrem
        CMPI2   S, 0
        B       EQ, @r
        XOR3    r0, S, R
        B       PL, @r                  ; the remainder has n's sign
        ADD2    S, R
        DEC
@r:     RDROP
        RET
        HEAD    w_ssmod, "*/MOD", 0, 0
        PUSH                            ; ( a b c -- rem quot ), 128 bits between
        DROP
        SMUL
        SWAP
        DUP
        POP
        GOTO    w_smrem
        HEAD    w_starslash, "*/", 0, 0
        CALL    w_ssmod
        NIP
        RET

; ---------------------------------------------------------------- 128 bits: lo hi
        HEAD    w_stod, "S>D", 0, 3
        DUP
        ASRI    63
        RET
        HEAD    w_umplus, "UM+", 0, 4
        ADD                             ; ( u1 u2 -- u carry )
        DUP
        SETB    CS
        RET
        HEAD    w_dplus, "D+", 0, 12
        MOVR    r1, T
        DROP
        MOVR    r0, T
        DROP
        ADD2    S, r0
        ADC2    T, r1
        RET
        HEAD    w_dminus, "D-", 0, 12
        MOVR    r1, T
        DROP
        MOVR    r0, T
        DROP
        SUB2    S, r0
        SBC2    T, r1
        RET
        HEAD    w_mplus, "M+", 0, 13
        MOVR    r0, T                   ; ( d n -- d' )
        ASRI    63
        MOVR    r1, T
        DROP
        ADD2    S, r0
        ADC2    T, r1
        RET
        HEAD    w_dnegate, "DNEGATE", 0, 11
        MOVI2   r0, 0
        SUB3    S, r0, S
        SBC3    T, r0, T
        RET
        HEAD    w_dabs, "DABS", 0, 0
        CMPI2   T, 0
        B       MI, w_dnegate
        RET
        HEAD    w_d2star, "D2*", 0, 4
        SWAP
        LSL
        SWAP
        ROLC
        RET
        HEAD    w_d2slash, "D2/", 0, 4
        ASR
        SWAP
        RORC
        SWAP
        RET
        HEAD    w_dzequal, "D0=", 0, 3
        OR
        SET     TZ
        RET
        HEAD    w_dzless, "D0<", 0, 3
        NIP
        ASRI    63
        RET
        HEAD    w_dequal, "D=", 0, 15
        MOVR    r1, T
        DROP
        MOVR    r0, T
        DROP
        XOR2    S, r0
        XOR2    T, r1
        OR
        SET     TZ
        RET
        HEAD    w_dless, "D<", 0, 15
        MOVR    r1, T
        DROP
        MOVR    r0, T
        DROP
        SUB2    S, r0
        SBC2    T, r1
        NIP
        SET     LT
        RET
        HEAD    w_duless, "DU<", 0, 15
        MOVR    r1, T
        DROP
        MOVR    r0, T
        DROP
        SUB2    S, r0
        SBC2    T, r1
        NIP
        SET     LO
        RET

; ---------------------------------------------------------------- comparisons
.macro COMPARE pxt, pname, pcond
        HEAD    pxt, pname, 0, 4
        CMP
        NIP
        SET     pcond
        RET
.endm
        COMPARE w_equal, "=", EQ
        COMPARE w_nequal, "<>", NE
        COMPARE w_less, "<", LT
        COMPARE w_greater, ">", GT
        COMPARE w_lesseq, "<=", LE
        COMPARE w_greatereq, ">=", GE
        COMPARE w_uless, "U<", LO
        COMPARE w_ugreater, "U>", HI
        COMPARE w_ulesseq, "U<=", LS
        COMPARE w_ugreatereq, "U>=", HS
        HEAD    w_zequal, "0=", 0, 2
        SET     TZ
        RET
        HEAD    w_znequal, "0<>", 0, 3
        SET     TZ
        INV
        RET
        HEAD    w_zless, "0<", 0, 2
        ASRI    63
        RET
        HEAD    w_zgreatereq, "0>=", 0, 3
        INV
        ASRI    63
        RET
        HEAD    w_zgreater, "0>", 0, 5
        CMPI2   T, 0
        SET     GT
        RET
        HEAD    w_zlesseq, "0<=", 0, 5
        CMPI2   T, 0
        SET     LE
        RET
        HEAD    w_within, "WITHIN", 0, 13
        MOV2    r0, S                   ; ( n lo hi -- f ): lo <= n < hi, round the circle
        SUBR    T, r0
        NIP
        SUB2    S, r0
        CMP
        NIP
        SET     LO
        RET
        HEAD    w_true, "TRUE", 0, 3
        DUP
        LIT8    -1
        RET
        HEAD    w_false, "FALSE", 0, 3
        DUP
        LIT8    0
        RET
        HEAD    w_bl, "BL", 0, 3
        DUP
        LIT8    ' '
        RET

; ================================================================ memory
.macro LOADW pxt, pname, pop
        HEAD    pxt, pname, 0, 3
        pop     T, T
        RET
.endm
.macro STOREW pxt, pname, pop
        HEAD    pxt, pname, 0, 5
        pop     S, T
        DROP
        DROP
        RET
.endm
        LOADW   w_fetch, "@", LDR
        LOADW   w_wfetch, "W@", LDRW
        LOADW   w_swfetch, "SW@", LDRSW
        LOADW   w_hfetch, "H@", LDRH
        LOADW   w_shfetch, "SH@", LDRSH
        LOADW   w_cfetch, "C@", LDRB
        LOADW   w_scfetch, "SC@", LDRSB
        STOREW  w_store, "!", STR
        STOREW  w_wstore, "W!", STRW
        STOREW  w_hstore, "H!", STRH
        STOREW  w_cstore, "C!", STRB
        HEAD    w_plusstore, "+!", 0, 11
        LDR     r0, T
        ADD2    r0, S
        STR     r0, T
        DROP
        DROP
        RET
        HEAD    w_2fetch, "2@", 0, 8
        DUP                             ; ( a -- x1 x2 ): x2 at a, x1 behind it
        LDR3    S, T, 8
        LDR     T, T
        RET
        HEAD    w_2store, "2!", 0, 10
        STR     S, T                    ; ( x1 x2 a -- )
        NIP
        STR3    S, T, 8
        DROP
        DROP
        RET
        HEAD    w_count, "COUNT", 0, 6
        DUP
        INCR    S
        LDRB    T, T
        RET
        HEAD    w_sstring, "/STRING", 0, 8
        MOVR    r0, T                   ; ( a n k -- a+k n-k )
        DROP
        ADD2    S, r0
        SUBR    T, r0
        RET
; CMOVE ( src dst n -- ): from the lowest byte on; by cells when both begin at one
        HEAD    w_cmove, "CMOVE", 0, 0
        MOVR    r2, T
        DROP
        MOVR    r1, T
        MOV2    r0, S
        DROP
        DROP
cmove_up:
        OR3     r3, r0, r1
        MOVI2   r4, 7
        AND2    r3, r4
        B       NE, @bytes
        MOVI2   r4, 3
        LSR3    r3, r2, r4
        B       EQ, @bytes
        DECR    r3
@c:     LDR     r4, r0
        INCWR   r0
        STR     r4, r1
        INCWR   r1
        NEXT    r3, @c
        MOVI2   r4, 7
        AND2    r2, r4
@bytes: CMPI2   r2, 0
        B       EQ, @r
        DECR    r2
@b:     LDRB    r4, r0
        INCR    r0
        STRB    r4, r1
        INCR    r1
        NEXT    r2, @b
@r:     RET
; CMOVE> ( src dst n -- ): from the highest byte down
        HEAD    w_cmoveup, "CMOVE>", 0, 0
        MOVR    r2, T
        DROP
        MOVR    r1, T
        MOV2    r0, S
        DROP
        DROP
cmove_down:
        ADD2    r0, r2
        ADD2    r1, r2
        OR3     r3, r0, r1
        MOVI2   r4, 7
        AND2    r3, r4
        B       NE, @bytes
        MOVI2   r4, 3
        LSR3    r3, r2, r4
        B       EQ, @bytes
        DECR    r3
@c:     DECWR   r0
        LDR     r4, r0
        DECWR   r1
        STR     r4, r1
        NEXT    r3, @c
        MOVI2   r4, 7
        AND2    r2, r4
@bytes: CMPI2   r2, 0
        B       EQ, @r
        DECR    r2
@b:     DECR    r0
        LDRB    r4, r0
        DECR    r1
        STRB    r4, r1
        NEXT    r2, @b
@r:     RET
        HEAD    w_move, "MOVE", 0, 0
        MOVR    r2, T                   ; ( src dst n -- ): right also when they overlap
        DROP
        MOVR    r1, T
        MOV2    r0, S
        DROP
        DROP
        SUB3    r3, r1, r0
        CMP2    r3, r2
        B       LO, cmove_down          ; dst lies in src's bytes
        GOTO    cmove_up
        HEAD    w_fill, "FILL", 0, 0
        MOVR    r2, T                   ; ( a n c -- )
        DROP
        MOVR    r1, T
        MOV2    r0, S
        DROP
        DROP
fill:   CMPI2   r1, 0
        B       EQ, @r
        MOVI2   r3, 7
        AND3    r4, r0, r3
        B       EQ, @cells
        STRB    r2, r0                  ; up to a cell
        INCR    r0
        DECR    r1
        GOTO    fill
@cells: DUP                             ; c in all bytes of a cell
        DUP
        MOVR    T, r2
        LSLI    56
        LSRI    56
        MOV2    S, T
        LIT     $0101010101010101
        MUL
        NIP
        MOVR    r5, T
        DROP
        MOVI2   r4, 3
        LSR3    r3, r1, r4
        B       EQ, @bytes
        DECR    r3
@c:     STR     r5, r0
        INCWR   r0
        NEXT    r3, @c
        MOVI2   r3, 7
        AND2    r1, r3
        B       EQ, @r
@bytes: STRB    r2, r0
        INCR    r0
        DECR    r1
        B       NE, @bytes
@r:     RET
        HEAD    w_erase, "ERASE", 0, 0
        MOVR    r1, T                   ; ( a n -- )
        MOV2    r0, S
        DROP
        DROP
        MOVI2   r2, 0
        GOTO    fill
; CRC32 ( a n -- u ): as zlib's; blocks.fs makes its table at CRCTAB. A block's 4032 bytes at every read and write, so not in FORTH
        .chain  SYSTEM
        HEAD    w_crc32, "CRC32", 0, 0
        LDA     r6, CRCTAB
        MOVR    r1, T
        DROP
        MOVR    r0, T
        LIT     $FFFFFFFF
        MOVR    r2, T
        CMPI2   r1, 0
        B       EQ, @end
        LDA     r5, 255
        MOVI2   r7, 8
        MOVI2   r8, 2
        DECR    r1
@byte:  LDRB    r3, r0
        INCR    r0
        XOR2    r3, r2
        AND2    r3, r5
        LSL2    r3, r8
        ADD2    r3, r6
        LDRW    r3, r3
        LSR2    r2, r7
        XOR2    r2, r3
        NEXT    r1, @byte
@end:   XORR    T, r2
        RET
        .chain  FORTH

; ---------------------------------------------------------------- variables
        USERV   w_base, "BASE", U_BASE
        USERV   w_state, "STATE", U_STATE
        USERV   w_toin, ">IN", U_IN
        .chain  SYSTEM
        USERV   w_hld, "HLD", U_HLD
        USERV   w_handler, "HANDLER", U_HANDLER
        USERV   w_s0, "S0", U_S0
        USERV   w_r0, "R0", U_R0
        USERV   w_dp, "DP", U_DP
        USERV   w_current, "CURRENT", U_CURRENT
        USERV   w_norder, "#ORDER", U_NORDER
        USERV   w_context, "CONTEXT", U_CONTEXT
        USERV   w_tkey, "'KEY", U_KEY
        USERV   w_temit, "'EMIT", U_EMIT
        HEAD    w_last, "LAST", 0, 0
        DUP                             ; ( -- xt ): the newest word
        LDR3    T, r30, G_LAST
        RET
        HEAD    w_inlinemax, "INLINE-MAX", 0, 7
        DUP                             ; ( -- a ): words of up to so many bytes are copied, 31 at most
        LIT     GP_BASE + G_INLMAX
        RET
        .chain  ROOT
        HEAD    w_forthwl, "FORTH-WORDLIST", 0, 7
        DUP
        LIT     WL_FORTH
        RET
        HEAD    w_rootwl, "ROOT-WORDLIST", 0, 7
        DUP
        LIT     WL_ROOT
        RET
        .chain  FORTH
        HEAD    w_syswl, "SYSTEM-WORDLIST", 0, 7
        DUP
        LIT     WL_SYSTEM
        RET
        HEAD    w_compwl, "COMPUTER-WORDLIST", 0, 7
        DUP
        LIT     WL_COMPUTER
        RET
        HEAD    w_hex, "HEX", 0, 7
        MOVI2   r0, 16
        STR3    r0, r31, U_BASE
        RET
        HEAD    w_decimal, "DECIMAL", 0, 7
        MOVI2   r0, 10
        STR3    r0, r31, U_BASE
        RET
        HEAD    w_pad, "PAD", 0, 5
        DUP
        LDR3    T, r31, U_PAD
        RET
        HEAD    w_source, "SOURCE", 0, 10
        DUP
        LDR3    T, r31, U_SOURCE
        DUP
        LDR3    T, r31, U_NSOURCE
        RET
        HEAD    w_sourceid, "SOURCE-ID", 0, 5
        DUP
        LDR3    T, r31, U_SOURCEID
        RET

; ---------------------------------------------------------------- the dictionary's end
        HEAD    w_here, "HERE", 0, 5
        DUP
        LDR3    T, r31, U_DP
        RET
        HEAD    w_allot, "ALLOT", 0, 0
        LDR3    r0, r31, U_DP           ; ( n -- )
        ADD2    r0, T
        LDR3    r1, r30, G_DICTEND
        CMP2    r0, r1
        B       HI, @full
        STR3    r0, r31, U_DP
        DROP
        RET
@full:  MOVI2   r0, -8
        GOTO    throw_r0
        HEAD    w_align, "ALIGN", 0, 0
        LDR3    r0, r31, U_DP
        ADDI2   r0, 7
        MOVI2   r1, -8
        AND2    r0, r1
        STR3    r0, r31, U_DP
        RET
        HEAD    w_aligned, "ALIGNED", 0, 8
        ADDI2   T, 7
        MOVI2   r0, -8
        ANDR    T, r0
        RET
.macro COMMA pxt, pname, pop, psize
        HEAD    pxt, pname, 0, 0
        LDR3    r0, r31, U_DP
        pop     T, r0
        ADDI2   r0, psize
        STR3    r0, r31, U_DP
        DROP
        RET
.endm
        COMMA   w_comma, ",", STR, 8
        COMMA   w_wcomma, "W,", STRW, 4
        COMMA   w_hcomma, "H,", STRH, 2
        COMMA   w_ccomma, "C,", STRB, 1
        HEAD    w_unused, "UNUSED", 0, 0
        DUP
        LDR3    T, r30, G_DICTEND
        LDR3    r0, r31, U_DP
        SUBR    T, r0
        RET
        HEAD    w_tobody, ">BODY", 0, 3
        ADDI2   T, 32
        RET
        HEAD    w_execute, "EXECUTE", 0, 3
        PUSH
        DROP
        EXEC
        RET

; ================================================================ tasks
; PAUSE: the next task that is awake runs; with none, WAIT for an interrupt, which may wake one. What a task keeps: T, S, R, PSP, RSP with
; their limits, FP, FST, LSP with its limits; not r0 .. r29 (forth.md, "Tasks")
        HEAD    w_pause, "PAUSE", 0, 0
@again: CLRE                            ; from the look to WAIT no wake-up may come in between
        MOV2    r1, r31
@scan:  LDR3    r1, r1, U_LINK
        LDR3    r0, r1, U_STATUS
        CMPI2   r0, 0
        B       NE, @found
        CMP2    r1, r31
        B       NE, @scan
        WAIT
        SETE
        GOTO    @again
@same:  SETE
        RET
@found: CMP2    r1, r31
        B       EQ, @same               ; only this one is awake
        DUP                             ; T and S into memory
        DUP
        PUSH                            ; R, where the task goes on
        SAVE    PSP, U_SPSAVE
        SAVE    RSP, U_RPSAVE
        SAVE    FP, U_FPSAVE
        SAVE    LSP, U_LSP
        SAVE    LSPL, U_LSPL
        SAVE    LSPH, U_LSPH
        SAVE    FST, U_FST
        MOV2    r31, r1                 ; the other one
        BACK    PSPL, U_PSPL
        BACK    PSPH, U_PSPH
        BACK    RSPL, U_RSPL
        BACK    RSPH, U_RSPH
        BACK    LSPL, U_LSPL
        BACK    LSPH, U_LSPH
        BACK    LSP, U_LSP
        BACK    FST, U_FST
        BACK    FP, U_FPSAVE
        BACK    RSP, U_RPSAVE
        BACK    PSP, U_SPSAVE
        SETE
        POP                             ; R; T had nothing
        DROP
        DROP
        RET
        HEAD    w_stop, "STOP", 0, 0
        MOVI2   r0, 0
        STR3    r0, r31, U_STATUS
        GOTO    w_pause
        HEAD    w_wake, "WAKE", 0, 0
        MOVI2   r0, 1                   ; ( task -- )
        STR3    r0, T, U_STATUS
        DROP
        RET
        HEAD    w_sleep, "SLEEP", 0, 0
        MOVI2   r0, 0                   ; ( task -- ): until WAKE; a wait in MS is over then
        STR3    r0, T, U_MS
        STR3    r0, T, U_STATUS
        DROP
        RET
        HEAD    w_upfetch, "UP@", 0, 3
        DUP                             ; ( -- task ): the running one
        MOVR    T, r31
        RET
        GLOBV   w_screen, "SCREEN", G_SCREEN
        GLOBV   w_serial, "SERIAL", G_SERIAL
        GLOBV   w_keys, "KEYS", G_KEYS
        GLOBV   w_card, "CARD", G_CARD
        .chain  SYSTEM
        GLOBV   w_gauto, "'AUTOLOAD", G_AUTOLOAD
        GLOBV   w_fnum, "'FLOAT", G_FNUM
        .chain  COMPUTER
        GLOBV   w_millis, "MILLIS", G_MILLIS
        .chain  SYSTEM
        GLOBV   w_fheap, "FORTH-HEAP", G_FHEAP
        GLOBV   w_lheap, "LISP-HEAP", G_LHEAP
        GLOBV   w_heapfull, "'HEAP-FULL", G_HEAPFULL
        GLOBV   w_inwait, "IN-WAIT", G_INWAIT
        GLOBV   w_outwait, "OUT-WAIT", G_OUTWAIT
        GLOBV   w_inhead, "IN-HEAD", G_INHEAD
        GLOBV   w_intail, "IN-TAIL", G_INTAIL
        GLOBV   w_kbhead, "KB-HEAD", G_KBHEAD
        GLOBV   w_kbtail, "KB-TAIL", G_KBTAIL
        GLOBV   w_kbtask, "'KEYBOARD", G_KBTASK
        GLOBV   w_snd, "SND-VARS", G_SND
        GLOBV   w_mouse, "MOUSE-VARS", G_MOUSE
        GLOBV   w_wtop, "W-TOP", G_WTOP
        GLOBV   w_wrows, "W-ROWS", G_WROWS
        HEAD    w_rowaddr, "ROW-ADDR", 0, 0
        MOVR    r1, T                   ; ( row -- a ): the first cell of a row of the screen
        CALL    row_text
        CALL    row_addr
        MOVR    T, r0
        RET
        HEAD    w_keyin, "KEY-IN", 0, 0
        CLRE                            ; ( c -- ): into the input queue, as a character of the serial port
        LDR3    r0, r30, G_INHEAD
        LDA     r1, INQ
        ADD2    r1, r0
        INCR    r0
        LDA     r2, Q_SIZE - 1
        AND2    r0, r2
        LDR3    r2, r30, G_INTAIL
        CMP2    r0, r2
        B       EQ, @lost
        STRB    T, r1
        STR3    r0, r30, G_INHEAD
        LDR3    r1, r30, G_INWAIT
        CMPI2   r1, 0
        B       EQ, @end
        MOVI2   r0, 0
        STR3    r0, r30, G_INWAIT
        MOVI2   r0, 1
        STR3    r0, r1, U_STATUS
@end:   SETE
        DROP
        RET
@lost:  LDR3    r0, r30, G_LOST
        INCR    r0
        STR3    r0, r30, G_LOST
        GOTO    @end
        .chain  COMPUTER
        GLOBV   w_frames, "FRAMES", G_FRAMES
        GLOBV   w_colours, "COLOURS", G_COLOURS
        GLOBV   w_col, "COL", G_COL
        GLOBV   w_row, "ROW", G_ROW
        HEAD    w_columns, "COLUMNS", 0, 5
        DUP                             ; ( -- 160 | 80 )
        LDR3    T, r30, G_COLS
        RET
        HEAD    w_rows, "ROWS", 0, 5
        DUP                             ; ( -- 45 | 60 )
        LDR3    T, r30, G_ROWS
        RET
        HEAD    w_160, "160-COLUMNS", 0, 0
        PUSHL   mode_160
        MOVI2   r5, 80
        ADD2    r5, r5
        MOVI2   r4, 8
        MOVI2   r3, 7
        MOVI2   r0, ROWS
        GOTO    scr_mode
        HEAD    w_80, "80-COLUMNS", 0, 0
        PUSHL   mode_80
        MOVI2   r0, ROWS
mode_c80:
        MOVI2   r5, 80
        MOVI2   r4, 0
        MOVI2   r3, 6
        GOTO    scr_mode
        HEAD    w_60, "60-ROWS", 0, 0  ; 80 columns, 60 rows, 640 x 480 pixels
        PUSHL   mode_60
        MOVI2   r0, 60
        GOTO    mode_c80
        HEAD    w_cls, "CLS", 0, 0
        GOTO    scr_cls
        .chain  FORTH
.ifdef TEST
        HEAD    w_wreck, "WRECK", 0, 0  ; every r0 .. r29 gets another value
        .rept   10
        MOVI2   r#, -1
        MOVI2   r1#, -1
        MOVI2   r2#, -1
        .endr
        RET
        HEAD    w_regtest, "REGTEST", 0, 0
        CMPI2   T, 0                    ; ( a n e -- 0 ): stores the 32-bit numbers n - 1 .. 0 to a; with E = 0 if e = 0. Not 0: a
        B       NE, @on                 ; register has changed
        CLRE
@on:    DROP
        .rept   10
        MOVI2   r#, #
        MOVI2   r1#, 1#
        MOVI2   r2#, 2#
        .endr
        MOVR    r1, T
        DROP
        MOVR    r0, T
@l:     ADDI2   r1, -1
        STRW3   r1, r0, 0
        B       NE, @l                  ; the flags are kept too
        SETE
        SUBR    T, r0                   ; and T
        MOVI2   r0, 0
        MOVI2   r1, 1
        .rept   10
        ADDI2   r#, -#
        ADDI2   r1#, -1#
        ADDI2   r2#, -2#
        ORR     T, r#
        ORR     T, r1#
        ORR     T, r2#
        .endr
        RET
.endif

; ================================================================ the terminal
        HEAD    w_emit, "EMIT", 0, 0
        DUP                             ; the task's 'EMIT
        LDR3    T, r31, U_EMIT
        PUSH
        DROP
        RET
        HEAD    w_key, "KEY", 0, 0
        DUP                             ; the task's 'KEY
        LDR3    T, r31, U_KEY
        PUSH
        DROP
        RET
; KEY? ( -- f ): if nothing is there but KEYBOARD has something to do, it gets its turn first (a PAUSE), so that a loop with KEY? and
; without a PAUSE sees the keyboard, too
        HEAD    w_keyq, "KEY?", 0, 0
        LDR3    r0, r30, G_INTAIL
        LDR3    r1, r30, G_INHEAD
        CMP2    r0, r1
        B       NE, @now
        LDR3    r0, r30, G_KBTASK
        CMPI2   r0, 0
        B       EQ, @now
        CMP2    r0, r31
        B       EQ, @now
        LDR3    r0, r0, U_STATUS
        CMPI2   r0, 0
        B       EQ, @now
        CALL    w_pause
@now:   DUP
        LDR3    r0, r30, G_INTAIL
        LDR3    r1, r30, G_INHEAD
        CMP2    r0, r1
        SET     NE
        RET
        .chain  SYSTEM
; (EMIT) ( c -- ): into UART0's output queue, and onto the screen
        HEAD    w_pemit, "(EMIT)", 0, 0
@again: CLRE
        LDR3    r1, r30, G_OUTHEAD
        MOV2    r2, r1
        INCR    r2
        LDA     r3, Q_SIZE - 1
        AND2    r2, r3
        LDR3    r3, r30, G_OUTTAIL
        CMP2    r2, r3
        B       NE, @room
        ; full: asleep until the interrupt has made room
        LDR3    r0, r30, G_OUTWAIT
        CMPI2   r0, 0
        B       EQ, @mine
        CMP2    r0, r31
        B       NE, @pause              ; another task waits here already: look again at each turn
@mine:  STR3    r31, r30, G_OUTWAIT
        MOVI2   r0, 0
        STR3    r0, r31, U_STATUS
@pause: CALL    w_pause
        GOTO    @again
@room:  LDA     r4, OUTQ
        ADD2    r4, r1
        STRB    T, r4
        STR3    r2, r30, G_OUTHEAD
        LDA     r4, UART0
        MOVI2   r5, 3                   ; RXIE, TXIE
        STRW3   r5, r4, 12
        SETE
        MOVR    r5, T
        DROP
        GOTO    scr_putc
; (KEY) ( -- c ): the next character of the input queue
        HEAD    w_pkey, "(KEY)", 0, 0
@again: CLRE
        LDR3    r0, r30, G_INTAIL
        LDR3    r1, r30, G_INHEAD
        CMP2    r0, r1
        B       NE, @got
        ; empty: asleep until the interrupt has put something in
        LDR3    r0, r30, G_INWAIT
        CMPI2   r0, 0
        B       EQ, @mine
        CMP2    r0, r31
        B       NE, @pause              ; another task waits here already: look again at each turn
@mine:  STR3    r31, r30, G_INWAIT
        MOVI2   r0, 0
        STR3    r0, r31, U_STATUS
@pause: SETE
        LDR3    r0, r30, G_CURSOR
        CMPI2   r0, 0
        B       NE, @shown
        CALL    cursor_show
@shown: CALL    w_pause
        GOTO    @again
@got:   LDA     r1, INQ
        ADD2    r1, r0
        INCR    r0
        LDA     r2, Q_SIZE - 1
        AND2    r0, r2
        DUP
        LDRB    T, r1
        STR3    r0, r30, G_INTAIL
        SETE
        GOTO    cursor_hide
        .chain  FORTH
        HEAD    w_type, "TYPE", 0, 0
        CMPI2   T, 0                    ; ( a n -- )
        B       LE, @done
@l:     OVER
        LDRB    T, T
        CALL    w_emit
        INCR    S
        DEC
        B       NE, @l
@done:  DROP
        DROP
        RET
        HEAD    w_cr, "CR", 0, 0
        PUSHL   13
        CALL    w_emit
        PUSHL   10
        GOTO    w_emit
        HEAD    w_page, "PAGE", 0, 0
        GOTO    scr_page
        HEAD    w_atxy, "AT-XY", 0, 0
        CALL    cursor_hide             ; ( column row -- ): the cursor; outside the screen its edge
        LDR3    r2, r30, G_ROWS
        DECR    r2
        MINU3   r1, T, r2
        STR3    r1, r30, G_ROW
        LDR3    r2, r30, G_COLS
        DECR    r2
        MINU3   r1, S, r2
        STR3    r1, r30, G_COL
        DROP
        DROP
        GOTO    cursor_show
        HEAD    w_space, "SPACE", 0, 0
        PUSHL   ' '
        GOTO    w_emit
        HEAD    w_spaces, "SPACES", 0, 0
@l:     CMPI2   T, 0
        B       LE, @r
        CALL    w_space
        DEC
        GOTO    @l
@r:     DROP
        RET
; zdotq: prints the text behind the call, up to its 0, and goes on behind it
zdotq:  DUP
        MOVR    T, R
@l:     LDRB    r0, T
        INC
        CMPI2   r0, 0
        B       EQ, @e
        PUSHR   r0
        CALL    w_emit
        GOTO    @l
@e:     MOVR    R, T
        DROP
        RET
; ztype ( a -- ): the text at a, up to its 0
ztype:  LDRB    r0, T
        INC
        CMPI2   r0, 0
        B       EQ, @e
        PUSHR   r0
        CALL    w_emit
        GOTO    ztype
@e:     DROP
        RET
; ACCEPT ( a n -- n' ): a line, edited with BS; CR, LF or CR LF ends it. Escape sequences are left out
        HEAD    w_accept, "ACCEPT", 0, 0
        OVER
        ADD
        OVER                            ; ( a end p )
@loop:  CALL    w_key                   ; ( a end p c )
@got:   CMPI2   T, 27
        B       EQ, @esc
        CMPI2   T, 13
        B       EQ, @cr
        CMPI2   T, 10
        B       EQ, @lf
        MOVI2   r0, 0
        STR3    r0, r30, G_CRLF
        CMPI2   T, 8
        B       EQ, @bs
        CMPI2   T, 127
        B       EQ, @bs
        CMPI2   T, ' '
        B       LO, @drop               ; other control codes
        LDR3    r0, PSP, 8              ; the end
        CMP2    S, r0
        B       HS, @drop               ; full
        STRB    T, S
        INCR    S
        CALL    w_emit                  ; the echo
        GOTO    @loop
@drop:  DROP
        GOTO    @loop
@esc:   DROP
        CALL    w_key
        CMPI2   T, '['
        B       EQ, @csi
        CMPI2   T, 'O'
        B       NE, @got                ; ESC alone: what follows counts
        DROP
        CALL    w_key                   ; ESC O x
        GOTO    @drop
@csi:   DROP                            ; ESC [ parameters, then a final byte ($40 .. $7E)
        CALL    w_key
        CMPI2   T, $40
        B       LO, @csi
        GOTO    @drop
@bs:    DROP                            ; ( a end p )
        LDR3    r0, PSP, 8              ; a
        CMPR    T, r0
        B       LS, @loop
        DEC
        PUSHL   8
        CALL    w_emit
        CALL    w_space
        PUSHL   8
        CALL    w_emit
        GOTO    @loop
@lf:    LDR3    r0, r30, G_CRLF         ; the LF of a CR LF: nothing
        MOVI2   r1, 0
        STR3    r1, r30, G_CRLF
        CMPI2   r0, 0
        B       NE, @drop
        GOTO    @end
@cr:    MOVI2   r0, 1
        STR3    r0, r30, G_CRLF
@end:   DROP                            ; ( a end p )
        NIP
        SWAP
        SUB
        GOTO    w_cr                    ; the output starts on the next line

; ================================================================ numbers out
        HEAD    w_hold, "HOLD", 0, 0
        LDR3    r0, r31, U_HLD          ; ( c -- )
        DECR    r0
        STRB    T, r0
        STR3    r0, r31, U_HLD
        DROP
        RET
        HEAD    w_lessnum, "<#", 0, 8
        LDR3    r0, r31, U_HOLD
        STR3    r0, r31, U_HLD
        RET
        HEAD    w_sharp, "#", 0, 0
        MOVR    r1, T                   ; ( ud -- ud' ): one digit
        MOV2    r5, S
        LDR3    r2, r31, U_BASE
        MOV2    r0, r1                  ; the high cell first, then its remainder and the low one
        MOVI2   r1, 0
        CALL    udiv
        MOV2    r6, r0
        MOV2    r1, r3
        MOV2    r0, r5
        CALL    udiv
        MOV2    S, r0
        MOVR    T, r6
        CMPI2   r3, 10
        B       LO, @d
        ADDI2   r3, 7
@d:     ADDI2   r3, '0'
        LDR3    r4, r31, U_HLD
        DECR    r4
        STRB    r3, r4
        STR3    r4, r31, U_HLD
        RET
        HEAD    w_sharps, "#S", 0, 0
@l:     CALL    w_sharp
        OR3     r0, S, T
        B       NE, @l
        RET
        HEAD    w_numgreater, "#>", 0, 0
        LDR3    r0, r31, U_HLD          ; ( ud -- a n )
        LDR3    r1, r31, U_HOLD
        MOV2    S, r0
        SUB3    T, r1, r0
        RET
        HEAD    w_sign, "SIGN", 0, 0
        CMPI2   T, 0
        DROP
        B       GE, @r
        PUSHL   '-'
        GOTO    w_hold
@r:     RET
; dotn, udotn ( n -- a n ): the number as text
dotn:   DUP
        ABS     T, T
        PUSHL   0
        CALL    w_lessnum
        CALL    w_sharps
        ROT
        CALL    w_sign
        GOTO    w_numgreater
udotn:  PUSHL   0
        CALL    w_lessnum
        CALL    w_sharps
        GOTO    w_numgreater
        HEAD    w_dot, ".", 0, 0
        CALL    dotn
        CALL    w_type
        GOTO    w_space
        HEAD    w_udot, "U.", 0, 0
        CALL    udotn
        CALL    w_type
        GOTO    w_space
        HEAD    w_dotr, ".R", 0, 0
        PUSH                            ; ( n w -- )
        DROP
        CALL    dotn
dotr:   DUP
        POP
        OVER
        SUB
        CALL    w_spaces
        GOTO    w_type
        HEAD    w_udotr, "U.R", 0, 0
        PUSH
        DROP
        CALL    udotn
        GOTO    dotr
        HEAD    w_question, "?", 0, 0
        LDR     T, T
        GOTO    w_dot
; hexdot ( u -- ): in hex, 8 digits at least
hexdot: LDR3    r0, r31, U_BASE
        PUSHR   r0
        PUSH
        DROP
        MOVI2   r0, 16
        STR3    r0, r31, U_BASE
        PUSHL   0
        CALL    w_lessnum
        .rept   7
        CALL    w_sharp
        .endr
        CALL    w_sharps
        CALL    w_numgreater
        CALL    w_type
base_back:                              ; BASE = R
        MOV2    r0, R
        RDROP
        STR3    r0, r31, U_BASE
        RET
        HEAD    w_dots, ".S", 0, 0
        CALL    w_depth                 ; ( -- ): [depth] the stack, bottom first
        PUSHL   '['
        CALL    w_emit
        DUP
        CALL    udotn
        CALL    w_type
        PUSHL   ']'
        CALL    w_emit
        CALL    w_space
        CMPI2   T, 0
        B       LE, @none
        PUSH
        DROP                            ; R: the count
@l:     DECR    R
        DUP
        MOVR    T, R
        CALL    w_pick
        CALL    w_dot
        CMPI2   R, 0
        B       NE, @l
        RDROP
        RET
@none:  DROP
        RET
        HEAD    w_dump, "DUMP", 0, 0
        LDR3    r0, r31, U_BASE         ; ( a n -- ): bytes in hex, 16 a line
        PUSHR   r0
        PUSH
        DROP
        MOVI2   r0, 16
        STR3    r0, r31, U_BASE
@line:  CMPI2   T, 0
        B       LE, @end
        CALL    w_cr
        OVER
        PUSHL   9
        CALL    w_udotr
        PUSHL   0                       ; ( a n j )
@byte:  CMPI2   T, 16
        B       GE, @next
        CMP                             ; n - j
        B       LE, @next
        DUP
        LDR3    r0, PSP, 16             ; a
        ADDR    T, r0
        LDRB    T, T
        PUSHL   3
        CALL    w_udotr
        INC
        GOTO    @byte
@next:  DROP
        ADDI2   T, -16
        ADDI2   S, 16
        GOTO    @line
@end:   DROP
        DROP
        CALL    w_cr
        GOTO    base_back

; ================================================================ numbers in
; NUMBER? ( a n -- 0 | x 1 | lo hi 2 ): a number in BASE; $ # % in front: hex, decimal, binary; then a -; 'c' a character;
; a . at the end: two cells. 0 too if it has more bits than its cells
        HEAD    w_number, "NUMBER?", 0, 0
        MOVR    r1, T
        MOV2    r0, S
        LDR3    r2, r31, U_BASE
        MOVI2   r3, 0                   ; negative?
        MOVI2   r5, 0                   ; the value: low, high
        MOVI2   r6, 0
        MOVI2   r7, 0                   ; two cells?
        MOVI2   r9, 0
        CMPI2   r1, 0
        B       EQ, @fail
        CMPI2   r1, 3                   ; 'c'
        B       NE, @pre
        LDRB    r4, r0
        CMPI2   r4, 39
        B       NE, @pre
        LDRB3   r4, r0, 2
        CMPI2   r4, 39
        B       NE, @pre
        LDRB3   r5, r0, 1
        GOTO    @ok
@pre:   ADD3    r4, r0, r1              ; a . at the end
        LDRB3   r4, r4, -1
        CMPI2   r4, '.'
        B       NE, @p0
        MOVI2   r7, 1
        DECR    r1
        B       EQ, @fail
@p0:    LDRB    r4, r0
        MOVI2   r8, 16
        CMPI2   r4, '$'
        B       EQ, @base
        MOVI2   r8, 10
        CMPI2   r4, '#'
        B       EQ, @base
        MOVI2   r8, 2
        CMPI2   r4, '%'
        B       NE, @sign
@base:  MOV2    r2, r8
        INCR    r0
        DECR    r1
        B       EQ, @fail
@sign:  LDRB    r4, r0
        CMPI2   r4, '-'
        B       NE, @dig
        MOVI2   r3, 1
        INCR    r0
        DECR    r1
        B       EQ, @fail
@dig:   LDRB    r4, r0
        CMPI2   r4, '0'
        B       LO, @fail
        CMPI2   r4, '9'
        B       HI, @alpha
        ADDI2   r4, -48
        GOTO    @have
@alpha: CMPI2   r4, 'a'
        B       LO, @up
        ADDI2   r4, -32
@up:    CMPI2   r4, 'A'
        B       LO, @fail
        ADDI2   r4, -55
@have:  CMP2    r4, r2
        B       HS, @fail
        MOVR    T, r5                   ; the value * base + the digit
        MOV2    S, r2
        MUL
        MOVR    r5, T
        MOV2    r8, S
        MOVR    T, r6
        MOV2    S, r2
        MUL
        CMPI2   S, 0
        B       NE, @fail
        MOVR    r6, T
        ADD2    r6, r8
        B       CS, @fail
        ADD2    r5, r4
        ADC2    r6, r9
        INCR    r0
        DECR    r1
        B       NE, @dig
@ok:    CMPI2   r7, 0
        B       NE, @two
        CMPI2   r6, 0
        B       NE, @fail
@two:   CMPI2   r3, 0
        B       EQ, @pos
        SUB3    r5, r9, r5
        SBC3    r6, r9, r6
@pos:   MOV2    S, r5
        MOVI2   T, 1
        CMPI2   r7, 0
        B       EQ, @r
        MOVR    T, r6
        PUSHL   2
@r:     RET
@fail:  DROP
        MOVI2   T, 0
        RET

; ================================================================ parsing
        HEAD    w_parsename, "PARSE-NAME", 0, 0
        LDR3    r0, r31, U_SOURCE       ; ( -- a n ): the next word (n = 0 at the end)
        LDR3    r1, r31, U_NSOURCE
        LDR3    r2, r31, U_IN
@skip:  CMP2    r2, r1
        B       HS, @end0
        LDRB3   r3, r0, r2
        CMPI2   r3, ' '
        B       HI, @word
        INCR    r2
        GOTO    @skip
@word:  MOV2    r4, r2
@scan:  INCR    r2
        CMP2    r2, r1
        B       HS, @end
        LDRB3   r3, r0, r2
        CMPI2   r3, ' '
        B       HI, @scan
        SUB3    r5, r2, r4
        INCR    r2                      ; past the space
        GOTO    @set
@end:   SUB3    r5, r2, r4
        GOTO    @set
@end0:  MOV2    r4, r2
        MOVI2   r5, 0
@set:   STR3    r2, r31, U_IN
        ADD2    r4, r0
        PUSHR   r4
        PUSHR   r5
        RET
        HEAD    w_parse, "PARSE", 0, 0
        MOVR    r6, T                   ; ( c -- a n ): up to c (or the end)
        LDR3    r0, r31, U_SOURCE
        LDR3    r1, r31, U_NSOURCE
        LDR3    r2, r31, U_IN
        MOV2    r4, r2
@scan:  CMP2    r2, r1
        B       HS, @end
        LDRB3   r3, r0, r2
        CMP2    r3, r6
        B       EQ, @found
        INCR    r2
        GOTO    @scan
@found: SUB3    r5, r2, r4
        INCR    r2
        GOTO    @set
@end:   SUB3    r5, r2, r4
@set:   STR3    r2, r31, U_IN
        ADD2    r4, r0
        MOVR    T, r4
        PUSHR   r5
        RET
; WORD ( c -- c-addr ): a counted string in WORD's buffer, at most 255 characters. BL: every control code is a space too
        HEAD    w_word, "WORD", 0, 0
        MOVR    r6, T
        LDR3    r0, r31, U_SOURCE
        LDR3    r1, r31, U_NSOURCE
        LDR3    r2, r31, U_IN
        MOV2    r7, r6                  ; the delimiters: r7 .. r6
        CMPI2   r6, ' '
        B       NE, @skip
        MOVI2   r7, 0
@skip:  CMP2    r2, r1                  ; delimiters in front
        B       HS, @start
        LDRB3   r3, r0, r2
        CMP2    r3, r6
        B       HI, @start
        CMP2    r3, r7
        B       LO, @start
        INCR    r2
        GOTO    @skip
@start: MOV2    r4, r2
@scan:  MOV2    r8, r2                  ; r8: where it ends, r2: where to go on
        CMP2    r2, r1
        B       HS, @copy
        LDRB3   r3, r0, r2
        INCR    r2
        CMP2    r3, r6
        B       HI, @scan
        CMP2    r3, r7
        B       LO, @scan
@copy:  STR3    r2, r31, U_IN
        SUB3    r2, r8, r4
        LDA     r3, 255
        MINU2   r2, r3
        ADD2    r0, r4
        LDR3    r1, r31, U_WORD
        MOVR    T, r1
        STRB    r2, r1
        INCR    r1
        ADD3    r5, r1, r2
        MOVI2   r3, ' '
        STRB    r3, r5
        GOTO    cmove_up
        HEAD    w_char, "CHAR", 0, 0
        CALL    w_parsename
        DROP
        LDRB    T, T
        RET
        HEAD    w_paren, "(", F_IMMEDIATE, 0
        PUSHL   ')'
        CALL    w_parse
        DROP
        DROP
        RET
; a comment to the end of the line
        HEAD    w_backslash, "\\", F_IMMEDIATE, 0
        GOTO    w_slashslash
        HEAD    w_slashslash, "//", F_IMMEDIATE, 0
        LDR3    r0, r31, U_BLK          ; in a block: up to the end of its line, a multiple of 72
        CMPI2   r0, 0
        B       NE, @blk
        LDR3    r0, r31, U_SOURCE
        LDR3    r1, r31, U_NSOURCE
        LDR3    r2, r31, U_IN
        CMPI2   r2, 0                   ; the space behind the word was the line's end?
        B       EQ, @s
        DECR    r2
@s:     CMP2    r2, r1
        B       HS, @e
        LDRB3   r3, r0, r2
        INCR    r2
        CMPI2   r3, 10
        B       EQ, @e
        CMPI2   r3, 13
        B       NE, @s
@e:     STR3    r2, r31, U_IN
        RET
@blk:   LDR3    r2, r31, U_IN           ; (the space behind the word may be the next line's)
        ADDI2   r2, 70
        MOVI2   r3, 72
        UDIV3   r2, r2, r3
        MOVI2   r3, 3
        LSL2    r2, r3
        LSL3    r3, r2, r3
        ADD2    r2, r3
        GOTO    @e
; /* a comment up to */, over lines: at the terminal it reads the next ones
        HEAD    w_slashstar, "/*", F_IMMEDIATE, 0
@scan:  LDR3    r0, r31, U_SOURCE
        LDR3    r1, r31, U_NSOURCE
        LDR3    r2, r31, U_IN
@l:     MOV2    r3, r2
        INCR    r3
        CMP2    r3, r1                  ; two characters left?
        B       HS, @end
        LDRB3   r4, r0, r2
        INCR    r2
        CMPI2   r4, '*'
        B       NE, @l
        LDRB3   r4, r0, r2
        CMPI2   r4, '/'
        B       NE, @l
        INCR    r2                      ; past the */
        STR3    r2, r31, U_IN
        RET
@end:   STR3    r1, r31, U_IN           ; the source is over
        LDR3    r0, r31, U_SOURCEID
        CMPI2   r0, 0
        B       NE, @r                  ; not the terminal: the comment ends here
        CALL    refill
        GOTO    @scan
@r:     RET
; refill: the next line from the terminal is the source
refill: LDR3    r0, r31, U_TIB
        STR3    r0, r31, U_SOURCE
        PUSHR   r0
        PUSHL   TIB_SIZE
        CALL    w_accept
        STR3    T, r31, U_NSOURCE
        DROP
        MOVI2   r0, 0
        STR3    r0, r31, U_IN
        RET
        HEAD    w_dotparen, ".(", F_IMMEDIATE, 0
        PUSHL   ')'
        CALL    w_parse
        GOTO    w_type

; ================================================================ finding words
; find_name: the name of r1 characters at r0, in capitals, into NAMEBUF; r14 = 8 * its thread: the cell's offset in a word
; list; r15 = NAMEBUF. The thread is (length + first + last character) mod 32: capitals and small letters are 32 apart.
; asm.py works it out the same way for the kernel's words. Z = 1: no such name can be (0 or more than 31 characters)
find_name:
        LDA     r15, NAMEBUF
        MOVI2   r14, 0
        CMPI2   r1, 0
        B       EQ, @r
        CMPI2   r1, NAME_MAX
        B       HI, @no
        LDRB    r14, r0
        ADD2    r14, r1
        ADD3    r4, r0, r1
        LDRB3   r4, r4, -1
        ADD2    r14, r4
        MOVI2   r4, NTHREADS - 1
        AND2    r14, r4
        MOVI2   r4, 3
        LSL2    r14, r4
        MOV2    r2, r0
        MOV2    r3, r15
        MOV2    r5, r1
@c:     LDRB    r4, r2
        CMPI2   r4, 'a'
        B       LO, @s
        CMPI2   r4, 'z'
        B       HI, @s
        ADDI2   r4, -32
@s:     STRB    r4, r3
        INCR    r2
        INCR    r3
        DECR    r5
        B       NE, @c
        CMPI2   r1, 0
        RET
@no:    CMP2    r1, r1
@r:     RET
; find_in: the name (find_name) in the word list r2: r2 its xt; Z = 1: not there
find_in:
        ADD2    r2, r14
        LDR     r2, r2                  ; the newest word of its thread
@w:     CMPI2   r2, 0
        B       EQ, @r
        LDRB3   r4, r2, H_LEN
        CMP2    r4, r1
        B       NE, @older
        LDRB3   r4, r2, H_FLAGS
        MOVI2   r5, F_HIDDEN
        AND2    r4, r5
        B       NE, @older
        SUB3    r5, r2, r1              ; its name
        ADDI2   r5, H_LINK
        MOV2    r6, r15
        MOV2    r7, r1
        DECR    r7
@c:     LDRB    r3, r5
        LDRB    r4, r6
        INCR    r5
        INCR    r6
        CMP2    r3, r4
        B       NE, @older
        NEXT    r7, @c
        CMPI2   r2, 0                   ; found: Z = 0
@r:     RET
@older: LDRW3   r2, r2, H_LINK
        GOTO    @w
; (FIND) ( a n -- xt flags -1 | a n 0 ): the word named a n in the search order, then in ROOT, which is always searched
        .chain  SYSTEM
        HEAD    w_pfind, "(FIND)", 0, 0
        MOVR    r1, T
        MOV2    r0, S
        CALL    find_name
        B       EQ, find_no
        LDR3    r9, r31, U_NORDER
        MOV2    r8, r31
        ADDI2   r8, U_CONTEXT
@l:     CMPI2   r9, 0
        B       EQ, @root
        LDR     r2, r8
        CALL    find_in
        B       NE, find_yes
        INCWR   r8
        DECR    r9
        GOTO    @l
@root:  LDA     r2, WL_ROOT
        CALL    find_in
        B       NE, find_yes
find_no:
        PUSHL   0
        RET
find_yes:
        MOV2    S, r2
        LDRB3   T, r2, H_FLAGS
        PUSHL   -1
        RET
; (SEARCH) ( a n wid -- xt flags -1 | a n 0 ): in this word list only
        HEAD    w_psearch, "(SEARCH)", 0, 0
        MOVR    r8, T
        DROP
        MOVR    r1, T
        MOV2    r0, S
        CALL    find_name
        B       EQ, find_no
        MOV2    r2, r8
        CALL    find_in
        B       NE, find_yes
        GOTO    find_no
        .chain  FORTH
        HEAD    w_find, "FIND", 0, 0
        DUP                             ; ( c-addr -- c-addr 0 | xt 1 | xt -1 ), 1: IMMEDIATE
        CALL    w_count
        CALL    w_pfind
        CMPI2   T, 0
        B       EQ, @no
        DROP                            ; ( c xt flags )
        CALL    immediate_sign
        ROT
        DROP
        RET
@no:    NIP
        NIP
        RET
immediate_sign:                         ; ( flags -- 1 | -1 )
        LSRI    1                       ; C = F_IMMEDIATE
        MOVI2   T, 1
        B       CS, @r
        MOVI2   T, -1
@r:     RET
        HEAD    w_searchwl, "SEARCH-WORDLIST", 0, 0
        CALL    w_psearch               ; ( a n wid -- 0 | xt 1 | xt -1 )
        CMPI2   T, 0
        B       EQ, @no
        DROP
        GOTO    immediate_sign
@no:    NIP
        NIP
        RET
        HEAD    w_tick, "'", 0, 0
        CALL    w_parsename             ; ( "name" -- xt )
        CALL    w_pfind
        CMPI2   T, 0
        B       EQ, undefined
        DROP
        DROP
        RET
; undefined ( a n 0 -- ): THROW -13 about the word a n (-16: no word)
undefined:
        DROP
        STR3    T, r30, G_ERRLEN
        STR3    S, r30, G_ERRADDR
        MOVI2   r0, -13
        CMPI2   T, 0
        B       NE, throw_r0
        MOVI2   r0, -16
        GOTO    throw_r0
; WORDS: those of the first list of the search order, the newest first: always the highest xt of the 32 threads
        .chain  ROOT
        HEAD    w_words, "WORDS", 0, 0
        LDR3    r0, r31, U_CONTEXT      ; a copy of its cells: where each thread goes on
        LDA     r1, WORDSBUF
        MOVI2   r3, NTHREADS - 1
@c:     LDR     r2, r0
        STR     r2, r1
        INCWR   r0
        INCWR   r1
        NEXT    r3, @c
@l:     LDA     r0, WORDSBUF
        MOVI2   r1, 0                   ; r1: the highest xt, r2: its cell
        MOVI2   r3, NTHREADS - 1
@m:     LDR     r4, r0
        CMP2    r4, r1
        B       LS, @m1
        MOV2    r1, r4
        MOV2    r2, r0
@m1:    INCWR   r0
        NEXT    r3, @m
        CMPI2   r1, 0
        B       EQ, w_cr                ; all done
        LDRW3   r3, r1, H_LINK
        STR     r3, r2                  ; its thread goes on with the next older word
        LDRB3   r3, r1, H_FLAGS
        MOVI2   r4, F_HIDDEN
        AND2    r3, r4
        B       NE, @l
        LDRB3   r3, r1, H_LEN
        SUB2    r1, r3
        ADDI2   r1, H_LINK
        PUSHR   r1
        PUSHR   r3
        LDR3    r4, r30, G_COL          ; does it fit into 79 columns?
        ADD2    r4, r3
        CMPI2   r4, 79
        B       LO, @fit
        CALL    w_cr
@fit:   CALL    w_type
        CALL    w_space
        GOTO    @l
        .chain  FORTH

; ================================================================ the interpreter
        HEAD    w_interpret, "INTERPRET", 0, 0
@l:     CALL    w_parsename             ; ( a n )
        CMPI2   T, 0
        B       EQ, @done
        CALL    w_pfind
        CMPI2   T, 0
        DROP
        B       EQ, @num
        LDR3    r0, r31, U_STATE        ; ( xt flags )
        MOVR    r1, T
        CMPI2   r0, 0
        B       EQ, @exec
        LSRI    1                       ; compiling; C = F_IMMEDIATE
        DROP
        B       CS, @run
        CALL    w_compilecomma
        GOTO    @l
@exec:  DROP                            ; interpreting
        MOVI2   r2, F_COMPILE
        AND2    r1, r2
        B       NE, @conly
@run:   CALL    w_execute
        GOTO    @l
@conly: LDRB3   r1, T, H_LEN            ; a word only for compiling
        SUBR    T, r1
        ADDI2   T, H_LINK
        STR3    T, r30, G_ERRADDR
        STR3    r1, r30, G_ERRLEN
        MOVI2   r0, -14
        GOTO    throw_r0
@num:   OVER                            ; ( a n )
        OVER
        CALL    w_number
        CMPI2   T, 0
        B       NE, @known
        LDR3    r0, r30, G_FNUM         ; perhaps a float
        CMPI2   r0, 0
        B       EQ, undefined
        DROP
        OVER
        OVER
        PUSHR   r0
        CALL    w_execute
        CMPI2   T, 0
        B       EQ, undefined
@known:
        CMPI2   T, 1
        DROP
        B       NE, @double
        NIP                             ; ( x )
        NIP
        LDR3    r0, r31, U_STATE
        CMPI2   r0, 0
        B       EQ, @l
        POPR    r6
        CALL    c_lit
        GOTO    @l
@double:
        ROT                             ; ( a n lo hi -- lo hi )
        DROP
        ROT
        DROP
        LDR3    r0, r31, U_STATE
        CMPI2   r0, 0
        B       EQ, @l
        MOV2    r6, S
        CALL    c_lit
        POPR    r6
        DROP
        CALL    c_lit
        GOTO    @l
@done:  DROP
        DROP
        RET
; EVALUATE ( a n -- ): the source before comes back also when there is a THROW
        HEAD    w_evaluate, "EVALUATE", 0, 0
        PUSHL   0
        GOTO    w_peval
        .chain  SYSTEM
        HEAD    w_peval, "(EVAL)", 0, 0 ; ( a n u -- ): EVALUATE, as the text of block u; 0: no block
        POPR    r4
        LDR3    r5, r31, U_BLK
        STR3    r4, r31, U_BLK
        LDR3    r0, r31, U_SOURCE
        LDR3    r1, r31, U_NSOURCE
        LDR3    r2, r31, U_IN
        LDR3    r3, r31, U_SOURCEID
        PUSHR   r0
        PUSH
        MOVR    T, r1
        PUSH
        MOVR    T, r2
        PUSH
        MOVR    T, r3
        PUSH
        MOVR    T, r5
        PUSH
        DROP
        STR3    T, r31, U_NSOURCE
        DROP
        STR3    T, r31, U_SOURCE
        DROP
        MOVI2   r0, 0
        STR3    r0, r31, U_IN
        MOVI2   r0, -1
        STR3    r0, r31, U_SOURCEID
        PUSHL   w_interpret
        CALL    w_catch
        CMPI2   T, 0
        B       EQ, @back
        LDR3    r0, r31, U_SOURCE       ; an error: where it was read, for eval_catch
        LDR3    r1, r31, U_IN
        ADD2    r0, r1
        STR3    r0, r30, G_ERRAT
        LDR3    r0, r31, U_BLK          ; and in which block and line, the innermost
        CMPI2   r0, 0
        B       EQ, @back
        LDR3    r2, r30, G_ERRBLK
        CMPI2   r2, 0
        B       NE, @back
        STR3    r0, r30, G_ERRBLK
        STR3    T, r30, G_ERRCODE
        ADDI2   r1, -2
        MOVI2   r2, 72
        DIV3    r1, r1, r2
        STR3    r1, r30, G_ERRLINE
@back:  DUP
        POP
        STR3    T, r31, U_BLK
        POP
        STR3    T, r31, U_SOURCEID
        POP
        STR3    T, r31, U_IN
        POP
        STR3    T, r31, U_NSOURCE
        POP
        STR3    T, r31, U_SOURCE
        DROP
        GOTO    w_throw                 ; (0: nothing)
        .chain  FORTH

; ================================================================ CATCH and THROW
; CATCH ( xt -- 0 | n ) keeps a frame on the return stack, and HANDLER points at it:
;   HANDLER + 8   the HANDLER before      + 16  PSP        + 24  T
;   HANDLER + 32  S                       + 40  the return address of CATCH
        HEAD    w_catch, "CATCH", 0, 0
        MOVI2   r0, 0                   ; what was caught before is over
        STR3    r0, r30, G_ERRBLK
        POPR    r0                      ; the xt
        PUSHS                           ; the return address into memory, R = S
        PUSH                            ; S into memory, R = T
        MOV2    r1, PSP
        LDR3    r2, r31, U_HANDLER
        PUSHR   r1
        PUSH                            ; T into memory, R = PSP
        MOVR    T, r2
        PUSH                            ; PSP into memory, R = the HANDLER before
        PUSH                            ; it into memory
        MOV2    r3, RSP
        STR3    r3, r31, U_HANDLER
        MOVR    T, r0
        PUSH
        DROP
        EXEC                            ; the xt
        LDR3    r1, r31, U_HANDLER      ; back without a THROW
        LDR3    r2, r1, 8
        STR3    r2, r31, U_HANDLER
        LDR3    R, r1, 40
        ADDI2   r1, 40
        MOV2    RSP, r1
        PUSHL   0
        RET
        HEAD    w_throw, "THROW", 0, 0
        MOVR    r0, T                   ; ( n -- ): 0 does nothing
        CMPI2   T, 0
        B       NE, throw_r0
        DROP
        RET
; throw_r0: THROW r0 (the exceptions come here too, perhaps out of a device's handler)
throw_r0:
        MOV2    r1, ST
        MOVI2   r2, 32                  ; I
        AND2    r1, r2
        B       EQ, throw_task
        LIT     throw_task              ; I = 1: out of all handlers, with E = 1, I = 0, LEVEL = 0
        MOVR    r1, T
        LIT     $10_0000_0000
        ORR     T, r1
        MOVR    R, T
        RTI
throw_task:
        LDA     r1, I_S0
        MOV2    iPSP, r1
        LDA     r1, I_R0
        MOV2    iRSP, r1
        SETE                            ; it may come out of a part with E = 0
        LDR3    r1, r31, U_HANDLER
        CMPI2   r1, 0
        B       EQ, @none
        MOV2    r2, RSP                 ; is the frame still there? What was popped is lost
        CMP2    r2, r1
        B       HI, @none
        LDR3    r2, r1, 8
        STR3    r2, r31, U_HANDLER
        LDR3    r2, r1, 16
        MOV2    PSP, r2
        LDR3    T, r1, 24
        LDR3    S, r1, 32
        LDR3    R, r1, 40
        ADDI2   r1, 40
        MOV2    RSP, r1
        PUSHR   r0
        RET                             ; out of CATCH, with n
@none:  LDR3    r1, r31, U_R0           ; no CATCH: say it, and QUIT
        MOV2    RSP, r1
        LDR3    r1, r31, U_S0
        MOV2    PSP, r1
        LDA     r1, OP_UP
        CMP2    r31, r1
        B       EQ, @say
        STR3    r0, r31, U_ERROR        ; a task but OPERATOR: it stops, and lets go what it owns; ACTIVATE starts it again
        MOVI2   r2, 0
        STR3    r2, r30, G_EXCN
        STR3    r2, r30, G_ERRBLK
        LDR3    r3, r30, G_SCREEN
        CMP2    r3, r31
        B       NE, @serial
        STR3    r2, r30, G_SCREEN
@serial:
        LDR3    r3, r30, G_SERIAL
        CMP2    r3, r31
        B       NE, @keys
        STR3    r2, r30, G_SERIAL
@keys:  LDR3    r3, r30, G_KEYS
        CMP2    r3, r31
        B       NE, @card
        STR3    r2, r30, G_KEYS
@card:  LDR3    r3, r30, G_CARD
        CMP2    r3, r31
        B       NE, @stop
        STR3    r2, r30, G_CARD
@stop:  CALL    w_stop
        GOTO    @stop
@say:   PUSHR   r0
        CALL    error_msg
        GOTO    w_quit
        HEAD    w_abort, "ABORT", 0, 0
        MOVI2   r0, -1
        GOTO    throw_r0

; error_msg ( n -- ): what THROW n means
        HEAD    w_doterror, ".ERROR", 0, 0
error_msg:                              ; ( n -- ): the message for a THROW
        CMPI2   T, -1
        B       EQ, @silent
        CMPI2   T, -2
        B       NE, @n13
        LDR3    r0, r30, G_ABORTMSG     ; ABORT" ..."
        PUSHR   r0
        CALL    w_count
        CALL    w_type
        GOTO    @end
@n13:   CMPI2   T, -13
        B       NE, @n14
        CALL    errword
        ZDOTQ   " ?"
        GOTO    @end
@n14:   CMPI2   T, -14
        B       NE, @table
        CALL    errword
        ZDOTQ   " compile only"
        GOTO    @end
@table: LDA     r0, errtab
@tl:    LDR     r1, r0
        CMPI2   r1, 0
        B       EQ, @unknown
        CMPR    T, r1
        B       EQ, @found
        ADDI2   r0, 16
        GOTO    @tl
@found: LDR3    r1, r0, 8
        PUSHR   r1
        CALL    ztype
        GOTO    @exc
@unknown:
        ZDOTQ   "error "
        DUP
        CALL    w_dot
@exc:   LDR3    r0, r30, G_EXCN         ; the processor raised it: where
        CMPI2   r0, 0
        B       EQ, @end
        CMPI2   r0, 21                  ; (not if a CATCH had that one, and this is another)
        B       HS, @at
        LDA     r1, exctab
        ADD2    r1, r0
        ADD2    r1, r0
        LDRSH   r1, r1
        CMPR    T, r1
        B       NE, @end
@at:        ZDOTQ   " at "
        LDR3    r0, r30, G_EXCPC
        PUSHR   r0
        CALL    hexdot
        LDR3    r0, r30, G_EXCN         ; 2, 3: which address
        ADDI2   r0, -2
        CMPI2   r0, 1
        B       HI, @end
        ZDOTQ   ", address "
        LDR3    r0, r30, G_EXCADDR
        PUSHR   r0
        CALL    hexdot
@end:   LDR3    r0, r30, G_ERRBLK       ; it was in a block that is LOADed: where
        CMPI2   r0, 0
        B       EQ, @cr
        LDR3    r0, r30, G_ERRCODE      ; (or that one was caught, and this is another)
        CMPR    T, r0
        B       NE, @cr
        ZDOTQ   " in block "
        LDR3    r0, r30, G_ERRBLK
        PUSHR   r0
        CALL    w_udot
        ZDOTQ   "line "
        LDR3    r0, r30, G_ERRLINE
        PUSHR   r0
        CALL    w_udot
@cr:    CALL    w_cr
@silent:
        DROP
        MOVI2   r0, 0
        STR3    r0, r30, G_EXCN
        STR3    r0, r30, G_ERRBLK
        RET
; errword: the word an error is about
errword:
        LDR3    r0, r30, G_ERRADDR
        LDR3    r1, r30, G_ERRLEN
        PUSHR   r0
        PUSHR   r1
        GOTO    w_type

; ================================================================ QUIT
        HEAD    w_quit, "QUIT", 0, 0
        LDR3    r0, r31, U_R0           ; the return stack empty
        MOV2    RSP, r0
        MOVI2   r0, 0
        STR3    r0, r31, U_SOURCEID
        STR3    r0, r31, U_HANDLER
        STR3    r0, r31, U_STATE
        STR3    r0, r31, U_BLK
        STR3    r0, r31, U_PINS
        SETE
@line:  MOVI2   r0, 0
        STR3    r0, r30, G_EXCN
        STR3    r0, r30, G_ERRBLK
        ZDOTQ   "> "                    ; the prompt
        CALL    refill                  ; a line into the TIB
        PUSHL   w_interpret
        CALL    w_catch
        CMPI2   T, 0
        B       NE, @err
        DROP
        LDR3    r0, r31, U_STATE
        CMPI2   r0, 0
        B       NE, @comp
        ZDOTQ   " ok"
        CALL    w_cr
        GOTO    @line
@comp:  LDR3    r0, r30, G_COL          ; compiling: no " ok", and a new line only when the line
        CMPI2   r0, 0                   ; printed something
        B       EQ, @line
        CALL    w_cr
        GOTO    @line
@err:   CALL    error_msg
        LDR3    r0, r31, U_S0           ; the stack empty, interpreting
        MOV2    PSP, r0
        GOTO    w_quit
        HEAD    w_cold, "COLD", 0, 0
        LDR3    r1, r30, G_BOOTED
        GOTO    cold

; ================================================================ putting code down
; They use r0 .. r5 (c_back, c_lit, c_inl and c_call more) and leave T and S alone.
; c_room: room for r1 bytes in this line, or a SKIP and the next line. r0 = HERE
c_room: LDR3    r0, r31, U_DP
        MOVI2   r2, 31
        AND2    r2, r0
        ADD2    r2, r1
        CMPI2   r2, 32
        B       LS, c_ret
; c_line: a SKIP, 0 up to the next line. r0 = HERE
c_line: LDR3    r0, r31, U_DP
        MOVI2   r3, $3C
@l:     STRB    r3, r0
        INCR    r0
        MOVI2   r3, 0
        MOVI2   r2, 31
        AND2    r2, r0
        B       NE, @l
        STR3    r0, r31, U_DP
c_ret:  RET
; c_ins: the instruction in r4 (its bytes, the opcode lowest, 0 above), by the line rule: bytes behind the line that are 0 are left
; out; for any other one that does not fit a SKIP goes in front
c_ins:  MOVI2   r2, 6                   ; its length
        LSR3    r1, r4, r2
        MOVI2   r2, 3
        AND2    r1, r2
        INCR    r1
        LDR3    r0, r31, U_DP
        MOVI2   r3, 31
        AND2    r3, r0
        MOVI2   r2, 32
        SUB2    r2, r3                  ; the bytes left in this line
        CMP2    r1, r2
        B       LS, c_put
        MOVI2   r3, 3
        LSL3    r3, r2, r3
        LSR3    r3, r4, r3              ; those behind it
        B       NE, @skip
        MOV2    r1, r2
        GOTO    c_put
@skip:  CALL    c_line
; c_put: r1 bytes of r4 at HERE. r3 = where, r0 = HERE behind them
c_put:  LDR3    r0, r31, U_DP
        MOV2    r3, r0
        MOVI2   r2, 8
@l:     STRB    r4, r0
        INCR    r0
        LSR2    r4, r2
        DECR    r1
        B       NE, @l
        STR3    r0, r31, U_DP
        RET
; c_call: a call of the xt r6: JSRS, JSR or JSRM
c_call: MOVI2   r5, $42
        MOVI2   r1, 2
        CALL    c_room
        SUB3    r4, r6, r0
        ADDI2   r4, -2
        MOVI2   r2, 127
        CMP2    r4, r2
        B       GT, @jsr
        MOVI2   r2, -128
        CMP2    r4, r2
        B       GE, @have
@jsr:   LDA     r5, $82
        MOVI2   r1, 3
        CALL    c_room
        SUB3    r4, r6, r0
        ADDI2   r4, -3
        LDA     r2, 32767
        CMP2    r4, r2
        B       GT, @jsrm
        LDA     r2, -32768
        CMP2    r4, r2
        B       GE, @have
@jsrm:  LDA     r5, $CA
        MOVI2   r1, 4
        CALL    c_room
        MOVI2   r2, 5
        LSR3    r4, r6, r2
        LSR3    r3, r0, r2
        SUB2    r4, r3
@have:  STR3    r0, r30, G_CALLAT
        CALL    c_field
        OR2     r4, r5
        CALL    c_put
        STR3    r0, r30, G_CALLEND
        RET
; c_field: r4, an offset, cut to the r1 - 1 bytes behind an opcode and shifted into their place
c_field:
        MOVI2   r2, 9
        SUB2    r2, r1
        MOVI2   r3, 3
        LSL2    r2, r3                  ; 64 - 8 * (r1 - 1)
        LSL2    r4, r2
        ADDI2   r2, -8
        LSR2    r4, r2
        RET
; c_tail: was a call the last thing, and does no branch go behind it? Then it becomes a jump, and r5 = 1; else 0
c_tail: MOVI2   r5, 0
        LDR3    r0, r31, U_DP
        LDR3    r1, r30, G_CALLAT
        CMPI2   r1, 0
        B       EQ, c_ret
        LDR3    r2, r30, G_CALLEND
        CMP2    r2, r0
        B       NE, c_ret
        LDR3    r2, r30, G_LABEL
        CMP2    r2, r0
        B       EQ, c_ret
        LDRB    r2, r1
        INCR    r2
        STRB    r2, r1
        MOVI2   r5, 1
        RET
; c_copy: a copy of r7 bytes of code from r6 on, instruction by instruction. r11 = the last opcode
c_copy: LDRB    r4, r6
        MOV2    r11, r4
        INCR    r6
        DECR    r7
        MOVI2   r2, 6
        LSR3    r8, r4, r2              ; the bytes behind the opcode
        MOVI2   r9, 8
@b:     CMPI2   r8, 0
        B       EQ, @i
        LDRB    r3, r6
        INCR    r6
        DECR    r7
        LSL2    r3, r9
        OR2     r4, r3
        ADDI2   r9, 8
        DECR    r8
        GOTO    @b
@i:     CALL    c_ins
        CMPI2   r7, 0
        B       NE, c_copy
        RET
; c_inl: the copy of a word (r6 its xt, r7 its INL). If it begins with a DUP whose T the next instruction overwrites, a pop
; just before cancels it (p_pop). What it was, and whether it ends with a pop of S, is remembered. Uses r0 .. r12
c_inl:  MOV2    r10, r6
        LDR3    r0, r31, U_DP
        STR3    r0, r30, G_LITAT
        MOVI2   r0, 0
        STR3    r0, r30, G_LITOP
        LDRB    r2, r6
        CMPI2   r2, $02                 ; DUP ...
        B       NE, @copy
        CMPI2   r7, 1                   ; ... alone
        B       EQ, @push
        LDRSB3  r2, r6, 1               ; ... then what?
        LDRB3   r3, r6, 2
        CMPI2   r2, $0B                 ; POP
        B       EQ, @push
        CMPI2   r2, $4C                 ; MOVR T, a register
        B       EQ, @reg
        CMPI2   r2, $C4 - 256           ; LDR3 T, a register, n
        B       NE, @copy
        LDRSB3  r4, r6, 2
        CMPI2   r4, $E0 - 256           ; 64 bits, to T
        B       NE, @copy
        LDRB3   r3, r6, 3
@reg:   ADDI2   r3, -64                 ; bit 6 is 1: to T; a constant offset
        CMPI2   r3, 32                  ; r0 .. r31, R, RSP: not changed by p_pop
        B       LO, @push
        CMPI2   r3, $22
        B       EQ, @push
        CMPI2   r3, $32
        B       NE, @copy
@push:  CALL    p_pop
        CMPI2   r5, 0
        B       EQ, @copy
        INCR    r6                      ; the code behind the DUP
        DECR    r7
        B       NE, @copy
        LDA     r4, $614C              ; DUP itself: MOVR T, S
        CALL    c_ins
        MOVI2   r11, 0
        GOTO    @note
@copy:  CALL    c_copy
@note:  LDR3    r0, r31, U_DP
        STR3    r0, r30, G_LITEND
        STR3    r10, r30, G_LITXT
        CMPI2   r11, $03                ; DROP
        B       EQ, @pop
        CMPI2   r11, $07                ; NIP
        B       EQ, @pop
        CMPI2   r11, $10                ; ADD
        B       EQ, @pop
        CMPI2   r11, $12                ; SUB
        B       EQ, @pop
        CMPI2   r11, $18                ; AND, OR, XOR
        B       LO, c_ret
        CMPI2   r11, $1A
        B       HI, c_ret
@pop:   STR3    r0, r30, G_POPEND
        STR3    r11, r30, G_POPOP
        RET
; c_lit: code that pushes the constant r6: DUP, unless a pop just before cancels it, and c_litv. Remembered for the peephole. Keeps r6
c_lit:  CALL    p_pop
        CMPI2   r5, 0
        B       NE, @v
        MOVI2   r4, $02
        CALL    c_ins
@v:     CALL    c_litv
        LDR3    r0, r31, U_DP
        STR3    r0, r30, G_LITEND
        STR3    r6, r30, G_LITVAL
        MOVI2   r0, 0
        STR3    r0, r30, G_LITXT
        RET
; c_litv: T = the constant r6: LIT8, LIT16 or LIT24, then up to two LITX24. Uses r0 .. r5, r7, r9, r10
c_litv: MOVI2   r9, 0                   ; the bits for LITX24
@k:     ASR3    r10, r6, r9
        MOVI2   r7, 1                   ; the bytes for LIT
@n:     MOVI2   r2, 8
        SUB2    r2, r7
        MOVI2   r3, 3
        LSL2    r2, r3                  ; 64 - 8 * n
        LSL3    r3, r10, r2
        ASR2    r3, r2
        CMP2    r3, r10
        B       EQ, @fits
        INCR    r7
        CMPI2   r7, 3
        B       LS, @n
        ADDI2   r9, 24
        GOTO    @k
@fits:  MOV2    r4, r10
        MOV2    r1, r7
        INCR    r1
        CALL    c_field
        MOVI2   r2, 6
        LSL3    r3, r7, r2              ; $40, $80, $C0
        OR2     r4, r3
@ins:   CALL    c_ins
        CMPI2   r9, 0
        B       EQ, c_ret
        ADDI2   r9, -24
        LSR3    r4, r6, r9
        MOVI2   r1, 4
        CALL    c_field
        LDA     r3, $C7
        OR2     r4, r3
        GOTO    @ins

; ================================================================ the peephole
; The compiler remembers the last thing it put down: a literal or a copied word (G_LITAT .. G_LITEND; G_LITVAL, or G_LITXT its
; xt), a comparison (G_CMPAT .. G_CMPEND), a pop of S of 1 byte (up to G_POPEND). If the next word can be one instruction with it,
; it is taken back: HERE = where it began. Nothing is taken back over a branch's target (G_LABEL) (forth.md, "The peephole").
; p_pop: a push comes next. Does a pop of S end at HERE? The push's DUP would push the very cell that it pops. So the pop is taken
; back and only what leaves S as both would is put down: DROP nothing; NIP MOVR S, T; ADD ADD2 S, T; the others too. r5 = 1 then: no
; DUP is wanted; else 0. G_LITAT = where the push begins, G_LITOP = the pop taken back (0: none). Uses r0 .. r5
p_pop:  MOVI2   r5, 0
        LDR3    r0, r31, U_DP
        STR3    r0, r30, G_LITAT
        STR3    r5, r30, G_LITOP
        LDR3    r2, r30, G_POPEND
        CMP2    r2, r0
        B       NE, c_ret
        LDR3    r2, r30, G_LABEL
        CMP2    r2, r0
        B       EQ, c_ret
        STR3    r5, r30, G_POPEND
        DECR    r0
        STR3    r0, r31, U_DP
        STR3    r0, r30, G_LITAT
        LDR3    r5, r30, G_POPOP
        STR3    r5, r30, G_LITOP
        CMPI2   r5, $03                 ; DROP
        B       EQ, @yes
        LDA     r4, $214C               ; MOVR S, T
        CMPI2   r5, $07
        B       EQ, @ins
        LDA     r4, $202190             ; ADD2 S, T: $10 ADD, $12 SUB: $90, $92
        CMPI2   r5, $18                 ; $18 AND, $19 OR, $1A XOR: $94 .. $96
        B       LO, @op
        ADDI2   r5, -4
@op:    ADD2    r4, r5
        ADDI2   r4, -16
@ins:   CALL    c_ins
@yes:   MOVI2   r5, 1
        RET
; p_back: the literal or word before is taken back; the pop that it had cancelled is there again
p_back: LDR3    r0, r30, G_LITAT
        STR3    r0, r31, U_DP
        LDR3    r4, r30, G_LITOP
        CMPI2   r4, 0
        B       EQ, p_clear
        CALL    c_ins
; p_clear: nothing is remembered
p_clear:
        MOVI2   r0, 0
        STR3    r0, r30, G_LITEND
        STR3    r0, r30, G_CMPEND
        STR3    r0, r30, G_POPEND
        RET
; p_last: Z = 1 if the literal or word before ends at HERE, and no branch goes there
p_last: LDR3    r0, r31, U_DP
        LDR3    r2, r30, G_LABEL
        CMP2    r2, r0
        B       EQ, @no
        LDR3    r2, r30, G_LITEND
        CMP2    r2, r0
        RET
@no:    CMPI2   r0, 0                   ; (HERE is never 0)
        RET
; c_pair: does the word r6 make a pair of p_pairs with the word before? r5 = 1: done
c_pair: MOVI2   r5, 0
        CALL    p_last
        B       NE, c_ret
        LDR3    r3, r30, G_LITXT        ; (0: a literal, which is in no pair)
        LDA     r1, p_pairs
@l:     LDR     r2, r1
        CMPI2   r2, 0
        B       EQ, c_ret
        CMP2    r2, r3
        B       NE, @next
        LDR3    r2, r1, 8
        CMP2    r2, r6
        B       EQ, @found
@next:  ADDI2   r1, 32
        GOTO    @l
@found: LDR3    r12, r1, 16
        LDR3    r7, r1, 24
        CALL    p_back
        MOV2    r6, r12
        CALL    c_inl
        MOVI2   r5, 1
        RET
        .align  8
p_pairs:                                ; the word before, this one, the code for both, its bytes
        .cell   w_over, w_plus, t_oadd, 3
        .cell   w_over, w_minus, t_osub, 3
        .cell   w_over, w_and, t_oand, 3
        .cell   w_over, w_or, t_oor, 3
        .cell   w_over, w_xor, t_oxor, 3
        .cell   w_dup, w_tor, t_push, 1
        .cell   w_rfrom, w_drop, w_rdrop, 1
        .cell   w_swap, w_drop, w_nip, 1
        .cell   w_swap, w_over, w_tuck, 1
        .cell   0
        .align  32
t_oadd: ADD2    T, S                    ; ( a b -- a a+b )
t_osub: SUB2    T, S                    ; ( a b -- a b-a )
t_oand: AND2    T, S
t_oor:  OR2     T, S
t_oxor: XOR2    T, S
t_push: PUSH

; c_peep: is the word r6 in p_ops, and does it fit behind what is before it? r5 = 1: done; 0: not, r6 is kept. The rules get r10 =
; the argument in p_ops; r5 = 1: a literal is before the word, r8 = its value, r9 = 1: it fits into 8 bits
c_peep: MOVI2   r5, 0
        LDRB3   r2, r6, H_PEEP          ; its place in p_ops, from 1 on (COLD put it there)
        CMPI2   r2, 0
        B       EQ, c_ret
        MOVI2   r3, 24
        MOVR    r1, T
        MOV2    r0, S
        MOVR    T, r2
        MOV2    S, r3
        MUL
        MOVR    r2, T
        MOVR    T, r1
        MOV2    S, r0
        LDA     r1, p_ops - 24
        ADD2    r1, r2
        LDR3    r11, r1, 8
        LDR3    r10, r1, 16
        MOVI2   r8, 0
        MOVI2   r9, 0
        CALL    p_last
        B       NE, @rule
        LDR3    r2, r30, G_LITXT
        CMPI2   r2, 0
        B       NE, @rule
        MOVI2   r5, 1
        LDR3    r8, r30, G_LITVAL
        CALL    p_fits
@rule:  PUSHR   r11                     ; on in the rule
        PUSH
        DROP
        RET
p_fits: MOVI2   r2, 56                  ; r9 = 1 if r8 fits into 8 bits
        LSL3    r3, r8, r2
        ASR2    r3, r2
        CMP2    r3, r8
        SETB2   r9, EQ
        RET

.macro SHIFTS pword, pcode              ; LSLI .. RORI as they are with n = 0
        .cell   pword, r_shift, pcode
.endm
        .align  8
p_ops:  .cell   w_plus, r_add, 0        ; the word, its rule, an argument
        .cell   w_minus, r_sub, 0
        .cell   w_and, r_logic, $4D54   ; ANDR T, r13
        .cell   w_or, r_logic, $4D55
        .cell   w_xor, r_logic, $4D56
        SHIFTS  w_lshift, $0058
        SHIFTS  w_rshift, $4058
        SHIFTS  w_arshift, $C058
        SHIFTS  w_lrotate, $0059
        SHIFTS  w_rrotate, $4059
        .cell   w_star, r_power, $0058
        .cell   w_uslash, r_power, $4058
        .cell   w_umod, r_umod, $4D54
        .cell   w_equal, r_cmp, 0       ; the condition
        .cell   w_nequal, r_cmp, 1
        .cell   w_less, r_cmp, 11
        .cell   w_greater, r_cmp, 12
        .cell   w_lesseq, r_cmp, 13
        .cell   w_greatereq, r_cmp, 10
        .cell   w_uless, r_cmp, 3
        .cell   w_ugreater, r_cmp, 8
        .cell   w_ulesseq, r_cmp, 9
        .cell   w_ugreatereq, r_cmp, 2
        .cell   w_zequal, r_zero, 0
        .cell   w_znequal, r_zero, 1
        .cell   w_zless, r_zero, 11
        .cell   w_zgreatereq, r_zero, 10
        .cell   w_zgreater, r_zero, 12
        .cell   w_zlesseq, r_zero, 13
        .cell   0
; n -, n +: INC DEC INCW DECW, ADDI2 T, n, or the wide form; 0: nothing
r_sub:  CMPI2   r5, 0
        B       EQ, c_ret
        MOVI2   r2, 0
        SUB3    r8, r2, r8
        CALL    p_fits
r_add:  CMPI2   r5, 0
        B       EQ, c_ret
        CALL    p_back
        CMPI2   r8, 0
        B       EQ, p_done
        MOVI2   r4, $28                 ; INC
        CMPI2   r8, 1
        B       EQ, p_ins
        MOVI2   r4, $29
        CMPI2   r8, -1
        B       EQ, p_ins
        MOVI2   r4, $2A                 ; INCW
        CMPI2   r8, 8
        B       EQ, p_ins
        MOVI2   r4, $2B
        CMPI2   r8, -8
        B       EQ, p_ins
        LDA     r10, $4D50              ; ADDR T, r13
        LDA     r4, $208A               ; ADDI2 T, n
        CMPI2   r9, 0
        B       EQ, p_wide
        CALL    p_byte
        GOTO    p_ins
; the wide form: MOV2 r13, T, the literal in T, and the operation r10 with r13
p_wide: LDA     r4, $200D8C
        CALL    c_ins
        MOV2    r6, r8
        MOV2    r12, r10
        CALL    c_litv
        MOV2    r4, r12
p_ins:  CALL    c_ins
p_done: MOVI2   r5, 1
        RET
p_byte: MOVI2   r2, 56                  ; r4 with r8 as its byte 2
        LSL3    r2, r8, r2
        MOVI2   r3, 40
        LSR2    r2, r3
        OR2     r4, r2
        RET
; n UMOD, n = 2^k: n - 1 AND
r_umod: CALL    p_power
        B       NE, p_not
        DECR    r8
        CALL    p_fits
; n AND, OR, XOR: MOVI2 r13, n and the operation, or the wide form
r_logic:
        CMPI2   r5, 0
        B       EQ, c_ret
        CALL    p_back
        CMPI2   r9, 0
        B       EQ, p_wide
        LDA     r4, $8D8C               ; MOVI2 r13, n
        CALL    p_byte
        CALL    c_ins
        MOV2    r4, r10
        GOTO    p_ins
; p_power: Z = 1 if there is a literal before, and it is a power of 2
p_power:
        PCNT    r2, r8                  ; (no literal: r8 = 0)
        CMPI2   r2, 1
        RET
p_not:  MOVI2   r5, 0
        RET
; n *, n U/, n = 2^k: LSLI k, LSRI k
r_power:
        CALL    p_power
        B       NE, p_not
        CLZ     r2, r8
        MOVI2   r8, 63
        SUB2    r8, r2
; n LSHIFT ..: LSLI n .., for 0 .. 63
r_shift:
        CMPI2   r5, 0
        B       EQ, c_ret
        CMPI2   r8, 63
        B       HI, p_not
        CALL    p_back
        MOVI2   r2, 8
        LSL3    r4, r8, r2
        OR2     r4, r10
        CMPI2   r8, 0
        B       EQ, p_done
        GOTO    p_ins
; the comparisons: n = with 8 bits: CMPI2 T, n and SET; else as they are. All are remembered for c_cond
r_cmp:  AND2    r5, r9
        B       EQ, @two
        CALL    p_back
        LDR3    r0, r31, U_DP
        STR3    r0, r30, G_CMPAT
        CALL    p_cmpi
        MOVI2   r2, 12
        LSL3    r4, r10, r2
        MOVI2   r2, $4B                 ; SET
        OR2     r4, r2
        CALL    c_ins
        MOVI2   r5, 1
        GOTO    p_compared
@two:   MOVI2   r8, 0
        GOTO    p_word
r_zero: MOVI2   r5, 1                   ; 0= ..: for c_cond as 0 =
        MOVI2   r8, 0
p_word: LDR3    r0, r31, U_DP
        STR3    r0, r30, G_CMPAT
        STR3    r5, r30, G_CMPN
        LDRB3   r7, r6, H_INL
        STR3    r8, r30, G_CMPV
        CALL    c_copy
        GOTO    p_noted
p_compared:
        STR3    r5, r30, G_CMPN
        STR3    r8, r30, G_CMPV
p_noted:
        STR3    r10, r30, G_CMPCC
        LDR3    r0, r31, U_DP
        STR3    r0, r30, G_CMPEND
        GOTO    p_done
p_cmpi: LDA     r4, $608A               ; CMPI2 T, r8
        CALL    p_byte
        GOTO    c_ins

; ---------------------------------------------------------------- short words
; c_short: the word that ; ends, LAST .. HERE without its RET: may its callers get a copy of it? If it has at most INLINE-MAX bytes,
; only instructions that t_plain allows, and no R, RSP, iRSP, FP or PC, then INL = its bytes. A word without a name is called
c_short:
        LDR3    r6, r30, G_LAST
        LDRB3   r2, r6, H_LEN
        CMPI2   r2, 0
        B       EQ, c_ret
        LDR3    r7, r31, U_DP
        SUB2    r7, r6
        CMPI2   r7, 31
        B       HI, c_ret
        LDR3    r2, r30, G_INLMAX
        CMP2    r7, r2
        B       HI, c_ret
        MOV2    r8, r6
        LDR3    r9, r31, U_DP
@i:     CMP2    r8, r9
        B       HS, @yes
        LDRB    r3, r8
        LDA     r1, t_plain
        LDRB3   r4, r1, r3              ; bit 0: allowed; bits 1 .. 3: this byte names a register
        CMPI2   r4, 0
        B       EQ, c_ret
        MOVI2   r2, 6
        LSR2    r3, r2                  ; the bytes behind the opcode
        LDRB    r5, r8
        LDA     r2, $8C
        CMP2    r5, r2
        B       NE, @reg
        LDRSB3  r2, r8, 1
        CMPI2   r2, 0
        B       GE, @reg
        MOVI2   r4, 3                   ; MOVI2: byte 2 is the constant
@reg:   INCR    r8
        MOVI2   r5, 1
@b:     LSR2    r4, r5
        CMPI2   r3, 0
        B       EQ, @i
        DECR    r3
        LDRB    r0, r8
        INCR    r8
        AND3    r2, r4, r5
        B       EQ, @b
        MOVI2   r2, 63
        AND2    r0, r2
        CMPI2   r0, $22
        B       EQ, c_ret
        CMPI2   r0, $26
        B       EQ, c_ret
        CMPI2   r0, $27
        B       EQ, c_ret
        CMPI2   r0, $32
        B       EQ, c_ret
        CMPI2   r0, $3A
        B       NE, @b
        RET
@yes:   STRB3   r7, r6, H_INL
        RET
t_plain:
        .byte   1, 0, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 1, 1                  ; $00
        .byte   1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0                  ; $10
        .byte   1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1                  ; $20
        .byte   0, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0                  ; $30
        .byte   1, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 1, 3, 0, 0, 0                  ; $40
        .byte   3, 3, 3, 3, 3, 3, 3, 3, 1, 1, 1, 1, 0, 0, 0, 0                  ; $50
        .byte   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0                  ; $60
        .byte   0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0                  ; $70
        .byte   1, 0, 0, 0, 7, 7, 0, 1, 0, 7, 3, 3, 7, 0, 0, 0                  ; $80
        .byte   7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7                  ; $90
        .byte   7, 7, 7, 7, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0                  ; $A0
        .byte   7, 7, 7, 7, 7, 7, 7, 7, 0, 0, 0, 0, 0, 0, 0, 0                  ; $B0
        .byte   1, 0, 0, 0, 15, 15, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0                ; $C0
        .byte   15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15  ; $D0
        .byte   15, 15, 15, 15, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0              ; $E0
        .byte   15, 15, 15, 15, 15, 15, 15, 0, 0, 0, 0, 0, 0, 0, 0, 0           ; $F0
; c_label: a branch comes to HERE. r0 = HERE
c_label:
        LDR3    r0, r31, U_DP
        STR3    r0, r30, G_LABEL
        RET
; c_fwd: a branch forward with condition r8 (CBRL), its target still open. r10 = its address
c_fwd:  MOVI2   r1, 4
        CALL    c_room
        MOV2    r10, r0
        LDA     r4, $C1
        MOVI2   r2, 12
        LSL3    r3, r8, r2
        OR2     r4, r3
        GOTO    c_put
; c_resolve: the branch at r10 goes to HERE
c_resolve:
        CALL    c_label
        SUB2    r0, r10
        ADDI2   r0, -4
        LDA     r2, $7FFFF
        CMP2    r0, r2
        B       HI, @far
        LDRB3   r3, r10, 1
        MOVI2   r2, 15
        AND2    r2, r0
        OR2     r3, r2
        STRB3   r3, r10, 1
        MOVI2   r2, 4
        LSR2    r0, r2
        STRB3   r0, r10, 2
        MOVI2   r2, 8
        LSR2    r0, r2
        STRB3   r0, r10, 3
        RET
@far:   MOVI2   r0, -22                 ; (no branch there either)
        GOTO    throw_r0
; c_back: a branch back to r6 with condition r8: CJMPL in the line, CBR, CBRL
c_back: MOVI2   r1, 2
        CALL    c_room
        MOVI2   r2, 5
        XOR3    r3, r0, r6
        LSR2    r3, r2
        B       NE, @cbr
        MOVI2   r2, 4
        LSR3    r4, r6, r2              ; the target's bit 4
        MOVI2   r3, 1
        AND2    r4, r3
        MOVI2   r3, $4E
        OR2     r4, r3
        MOVI2   r3, 15
        AND3    r5, r6, r3
        LSL3    r3, r8, r2
        OR2     r5, r3
        MOVI2   r3, 8
        LSL2    r5, r3
        OR2     r4, r5
        GOTO    c_put
@cbr:   LDA     r5, $81
        MOVI2   r1, 3
        CALL    c_room
        SUB3    r9, r6, r0
        ADDI2   r9, -3
        LDA     r2, -2048
        CMP2    r9, r2
        B       GE, @have
        LDA     r5, $C1
        MOVI2   r1, 4
        CALL    c_room
        SUB3    r9, r6, r0
        ADDI2   r9, -4
        LDA     r2, -$80000
        CMP2    r9, r2
        B       GE, @have
        MOVI2   r0, -22
        GOTO    throw_r0
@have:  MOVI2   r2, 4                   ; {offset above bit 3, the condition, offset bits 3..0}
        ASR3    r4, r9, r2
        LSL2    r4, r2
        OR2     r4, r8
        LSL2    r4, r2
        MOVI2   r3, 15
        AND2    r3, r9
        OR2     r4, r3
        CALL    c_field
        OR2     r4, r5
        GOTO    c_put
; c_cond: the test for IF, WHILE, UNTIL: r8 = the condition under which the flag is 0. A comparison just before is taken back, and the
; branch uses its flags
c_cond: LDR3    r0, r31, U_DP
        LDR3    r2, r30, G_CMPEND
        CMP2    r2, r0
        B       NE, @flag
        LDR3    r2, r30, G_LABEL
        CMP2    r2, r0
        B       EQ, @flag
        LDR3    r0, r30, G_CMPAT
        STR3    r0, r31, U_DP
        CALL    p_clear
        LDR3    r2, r30, G_CMPN
        CMPI2   r2, 0
        B       EQ, @two
        LDR3    r8, r30, G_CMPV         ; T with a constant
        CALL    p_cmpi
        GOTO    @drop
@two:   MOVI2   r4, $1E                 ; S and T: CMP DROP DROP
        CALL    c_ins
        MOVI2   r4, $03
        CALL    c_ins
@drop:  MOVI2   r4, $03
        CALL    c_ins
        LDR3    r8, r30, G_CMPCC
        MOVI2   r2, 1                   ; the opposite condition
        XOR2    r8, r2
        RET
@flag:  MOVI2   r8, 0                   ; EQ
        CALL    p_cmpi
        MOVI2   r4, $03
        GOTO    c_ins
; the LEAVE stack: the branches out of the loops that are being compiled; a 0 begins each loop
c_lpush:                                ; r10 onto it
        LDR3    r0, r30, G_LSP
        LDA     r1, LEAVES + 504
        CMP2    r0, r1
        B       HI, @full
        STR     r10, r0
        INCWR   r0
        STR3    r0, r30, G_LSP
        RET
@full:  MOVI2   r0, -7
        GOTO    throw_r0
c_leaves:                               ; those of the last loop go to HERE
@l:     LDR3    r0, r30, G_LSP
        LDA     r1, LEAVES
        CMP2    r0, r1
        B       LS, @none
        DECWR   r0
        STR3    r0, r30, G_LSP
        LDR     r10, r0
        CMPI2   r10, 0
        B       EQ, c_ret
        CALL    c_resolve
        GOTO    @l
@none:  MOVI2   r0, -22
        GOTO    throw_r0

; ---- what the control structures put down, each inside a line
        .align  32
t_do:   SWAP                            ; ( limit index -- ) ( R: -- limit index )
        PUSH
        DROP
        PUSH
        DROP
t_do_end:
        .align  32
t_qdo:  CMP
        SWAP
        PUSH
        DROP
        PUSH
        DROP
t_qdo_end:
        .align  32
t_loop: LDR3    r0, RSP, 8              ; the limit
        INCR    R
        CMP2    R, r0
t_loop_end:
        .align  32
t_ploop:                                ; ( n -- ): between limit - 1 and limit when both the sign of
        LDR3    r0, RSP, 8              ; index - limit changes, and n had the other sign before
        SUB3    r1, R, r0
        ADD2    R, T
        SUB3    r2, R, r0
        XORR    T, r1
        XOR2    r2, r1
        ANDR    T, r2
        DROP
t_ploop_end:

; ================================================================ defining words
; lay_header: HERE to where the name goes so that the xt is at a line: r1 = its length. r2 = HERE, r4 = 0
lay_pad:
        LDR3    r2, r31, U_DP
        MOVI2   r4, 0
@p:     ADD3    r3, r2, r1
        ADDI2   r3, 8
        MOVI2   r5, 31
        AND2    r3, r5
        B       EQ, c_ret
        STRB    r4, r2
        INCR    r2
        GOTO    @p
; lay_cell: the header cell: LINK r7, LEN r1, INL 0, FLAGS 0. r2 = the xt = HERE, LAST
lay_cell:
        STRW    r7, r2
        STRB3   r1, r2, 4
        STRB3   r4, r2, 5
        STRB3   r4, r2, 6
        STRB3   r4, r2, 7
        INCWR   r2
        STR3    r2, r30, G_LAST
        STR3    r2, r31, U_DP
; c_begin: nothing of the code before counts any more
c_begin:
        MOVI2   r0, 0
        STR3    r0, r30, G_CALLAT
        STR3    r0, r30, G_LABEL
        GOTO    p_clear
        .chain  SYSTEM
; HEADER ( a n -- ): a header for this name, in CURRENT; HERE = its xt
        HEAD    w_header, "HEADER", 0, 0
        POPR    r1
        POPR    r0
        CMPI2   r1, 0
        B       EQ, @noname
        CMPI2   r1, NAME_MAX
        B       HI, @long
        CALL    find_name               ; the capitals, the thread
        CALL    lay_pad
        MOV2    r5, r1
        DECR    r5
@n:     LDRB    r3, r15
        STRB    r3, r2
        INCR    r15
        INCR    r2
        NEXT    r5, @n
        LDR3    r6, r31, U_CURRENT
        ADD2    r6, r14
        LDR     r7, r6
        CALL    lay_cell
        STR     r2, r6                  ; the newest word of its thread
        RET
@noname:
        MOVI2   r0, -16
        GOTO    throw_r0
@long:  MOVI2   r0, -19
        GOTO    throw_r0
        .chain  FORTH
; flag_last: r1 is added to the flags of the newest word
flag_last:
        LDR3    r0, r30, G_LAST
        LDRB3   r2, r0, H_FLAGS
        OR2     r2, r1
        STRB3   r2, r0, H_FLAGS
        RET
        HEAD    w_colon, ":", 0, 0
        CALL    w_parsename
        CALL    w_header
        MOVI2   r1, F_HIDDEN            ; until ;
        CALL    flag_last
colon:  MOVI2   r0, -1
        STR3    r0, r31, U_STATE
        LDA     r0, LEAVES
        STR3    r0, r30, G_LSP
        RET
        HEAD    w_noname, ":NONAME", 0, 0
        MOVI2   r1, 0                   ; ( -- xt ): a header cell of 0, in no word list
        CALL    lay_pad
        MOVI2   r7, 0
        CALL    lay_cell
        PUSHR   r2
        GOTO    colon
        HEAD    w_semicolon, ";", F_IC, 0
        CALL    c_tail
        CMPI2   r5, 0
        B       NE, @end
        CALL    c_short                 ; its callers may get a copy of it
        CALL    c_return
@end:   CALL    p_clear
        LDR3    r0, r30, G_LAST         ; it can be found now
        LDRB3   r1, r0, H_FLAGS
        MOVI2   r2, -1 - F_HIDDEN
        AND2    r1, r2
        STRB3   r1, r0, H_FLAGS
        MOVI2   r0, 0
        STR3    r0, r31, U_STATE
        RET
        HEAD    w_exit, "EXIT", F_IC, 0
        CALL    c_tail                  ; behind a call: a jump instead
        CMPI2   r5, 0
        B       NE, c_begin1
c_return:
        MOVI2   r4, $01                 ; RET
        CALL    c_ins
c_begin1:
        MOVI2   r0, 0
        STR3    r0, r30, G_CALLAT
        RET
        HEAD    w_immediate, "IMMEDIATE", 0, 0
        MOVI2   r1, F_IMMEDIATE
        GOTO    flag_last
        HEAD    w_componly, "COMPILE-ONLY", 0, 0
        MOVI2   r1, F_COMPILE
        GOTO    flag_last
; lay_lit: the newest word's code: DUP LIT r6 RET, INL = the bytes in front of the RET
lay_lit:
        CALL    c_lit
        LDR3    r0, r30, G_LAST
        LDR3    r1, r31, U_DP
        SUB2    r1, r0
        STRB3   r1, r0, H_INL
        MOVI2   r4, $01
        GOTO    c_ins
        HEAD    w_create, "CREATE", 0, 0
        CALL    w_variable0
        LDR3    r0, r30, G_LAST         ; a call: DOES> may change its code
        MOVI2   r1, 0
        STRB3   r1, r0, H_INL
        RET
w_variable0:                            ; a word that gives the address of its body, HERE = there
        CALL    w_parsename
        CALL    w_header
        MOVI2   r1, F_CREATED
        CALL    flag_last
        LDR3    r6, r30, G_LAST
        ADDI2   r6, 32
        CALL    lay_lit
        STR3    r6, r31, U_DP
        RET
        HEAD    w_variable, "VARIABLE", 0, 0
        CALL    w_variable0
        PUSHL   0
        GOTO    w_comma
        HEAD    w_constant, "CONSTANT", 0, 0
        CALL    w_parsename             ; ( x "name" -- )
        CALL    w_header
        POPR    r6
        GOTO    lay_lit
        HEAD    w_does, "DOES>", F_IC, 0
        LDA     r6, w_pdoes             ; (DOES>), then at the next line the code of DOES>
        CALL    c_call
        MOVI2   r2, 31
        LDR3    r0, r31, U_DP
        AND2    r2, r0
        B       EQ, @l
        CALL    c_line
@l:     GOTO    c_begin
; (DOES>): the newest word goes on with the code at the line behind this call: the RET of its DUP LIT becomes a JMPM. Then back to
; the caller of the defining word
        .chain  SYSTEM
        HEAD    w_pdoes, "(DOES>)", 0, 0
        LDR3    r0, r30, G_LAST
        LDRB3   r1, r0, H_FLAGS
        MOVI2   r2, F_CREATED
        AND2    r1, r2
        B       EQ, @no
        MOVI2   r2, 5
        MOV2    r4, R
        ADDI2   r4, 31
        LSR2    r4, r2                  ; the code's line
        LSR3    r3, r0, r2
        SUB2    r4, r3
        MOVI2   r1, 4
        CALL    c_field
        LDA     r3, $CB                 ; JMPM
        OR2     r4, r3
        LDRB3   r1, r0, 1               ; behind DUP LIT24, or DUP LIT8 LITX24
        ADDI2   r0, 5
        CMPI2   r1, $40
        B       NE, @w
        ADDI2   r0, 2
@w:     MOVI2   r1, 3
        MOVI2   r2, 8
@l:     STRB    r4, r0
        INCR    r0
        LSR2    r4, r2
        NEXT    r1, @l
        RDROP
        RET
@no:    MOVI2   r0, -31
        GOTO    throw_r0
        .chain  FORTH

; ================================================================ compiling
        HEAD    w_lbracket, "[", F_IMMEDIATE, 0
        MOVI2   r0, 0
        STR3    r0, r31, U_STATE
        RET
        HEAD    w_rbracket, "]", 0, 0
        MOVI2   r0, -1
        STR3    r0, r31, U_STATE
        GOTO    p_clear                 ; the peephole does not look over [ ... ]
        HEAD    w_compilecomma, "COMPILE,", 0, 0
        POPR    r6                      ; ( xt -- ): a call, or its code copied
        LDRB3   r7, r6, H_INL
        CMPI2   r7, 0
        B       EQ, c_call
        LDRB    r2, r6                  ; only DUP and a literal (CONSTANT, VARIABLE, TRUE ..): that literal
        CMPI2   r2, $02
        B       NE, @peep
        ADD3    r8, r6, r7              ; its end
        MOV2    r9, r6
        INCR    r9
        LDRB    r3, r9
        MOVI2   r2, 63
        AND2    r2, r3
        B       NE, @peep               ; $40, $80, $C0: LIT8, LIT16, LIT24
        MOVI2   r2, 6
        LSR2    r3, r2                  ; the bytes behind it
        B       EQ, @peep
        MOVI2   r10, 0
@l:     ADD2    r9, r3                  ; r10 = r10 shifted, and these bytes
        MOV2    r1, r9
        MOVI2   r2, 8
        MOV2    r4, r3
@b:     LSL2    r10, r2
        LDRB    r0, r1
        OR2     r10, r0
        DECR    r1
        DECR    r4
        B       NE, @b
        LDRB3   r0, r6, 1               ; the first ones: their sign
        SUB3    r1, r9, r6
        MOVI2   r2, 6
        LSR2    r0, r2
        INCR    r0
        CMP2    r1, r0
        B       NE, @more
        MOVI2   r2, 8
        SUB2    r2, r3
        MOVI2   r1, 3
        LSL2    r2, r1
        LSL2    r10, r2
        ASR2    r10, r2
@more:  INCR    r9
        CMP2    r9, r8
        B       HS, @lit
        LDRB    r2, r9
        LDA     r3, $C7                 ; LITX24
        CMP2    r2, r3
        B       NE, @peep
        MOVI2   r3, 3
        GOTO    @l
@lit:   MOV2    r6, r10
        GOTO    c_lit
@peep:  CALL    c_pair                  ; one instruction with what is before it?
        CMPI2   r5, 0
        B       NE, c_ret
        CALL    c_peep
        CMPI2   r5, 0
        B       NE, c_ret
        LDRB3   r7, r6, H_INL
        GOTO    c_inl
        HEAD    w_literal, "LITERAL", F_IC, 0
        POPR    r6
        GOTO    c_lit
        HEAD    w_2literal, "2LITERAL", F_IC, 0
        SWAP
        CALL    w_literal
        GOTO    w_literal
        HEAD    w_recurse, "RECURSE", F_IC, 0
        LDR3    r6, r30, G_LAST
        GOTO    c_call
        HEAD    w_bracktick, "[']", F_IC, 0
        CALL    w_tick
        GOTO    w_literal
        HEAD    w_brackchar, "[CHAR]", F_IC, 0
        CALL    w_char
        GOTO    w_literal
        HEAD    w_postpone, "POSTPONE", F_IC, 0
        CALL    w_parsename
        CALL    w_pfind
        CMPI2   T, 0
        B       EQ, undefined
        DROP                            ; ( xt flags )
        LSRI    1                       ; C = F_IMMEDIATE
        DROP
        POPR    r6
        B       CS, c_call              ; immediate: a call of it
        CALL    c_lit                   ; else: code that compiles it
        LDA     r6, w_compilecomma
        GOTO    c_call

; ---------------------------------------------------------------- control structures
        HEAD    w_if, "IF", F_IC, 0
        CALL    c_cond                  ; ( -- orig )
fwd:    CALL    c_fwd
        PUSHR   r10
        RET
        HEAD    w_ahead, "AHEAD", F_IC, 0
        MOVI2   r8, 14                  ; A: always
        GOTO    fwd
        HEAD    w_then, "THEN", F_IC, 0
        POPR    r10                     ; ( orig -- )
        GOTO    c_resolve
        HEAD    w_else, "ELSE", F_IC, 0
        CALL    w_ahead                 ; ( orig -- orig' )
        SWAP
        GOTO    w_then
        HEAD    w_begin, "BEGIN", F_IC, 0
dest:   CALL    c_label                 ; ( -- dest )
        PUSHR   r0
        RET
        HEAD    w_until, "UNTIL", F_IC, 0
        CALL    c_cond                  ; ( dest -- )
back:   POPR    r6
        GOTO    c_back
        HEAD    w_again, "AGAIN", F_IC, 0
        MOVI2   r8, 14
        GOTO    back
        HEAD    w_while, "WHILE", F_IC, 0
        CALL    w_if                    ; ( dest -- orig dest )
        SWAP
        RET
        HEAD    w_repeat, "REPEAT", F_IC, 0
        CALL    w_again                 ; ( orig dest -- )
        GOTO    w_then
        HEAD    w_do, "DO", F_IC, 0
        LDA     r6, t_do                ; ( -- dest )
        MOVI2   r7, t_do_end - t_do
        CALL    c_copy
        MOVI2   r10, 0
        CALL    c_lpush
        GOTO    dest
        HEAD    w_qdo, "?DO", F_IC, 0
        LDA     r6, t_qdo
        MOVI2   r7, t_qdo_end - t_qdo
        CALL    c_copy
        MOVI2   r10, 0
        CALL    c_lpush
        MOVI2   r8, 0                   ; EQ: the loop is skipped
        CALL    c_fwd
        CALL    c_lpush
        GOTO    dest
        HEAD    w_leave, "LEAVE", F_IC, 0
        MOVI2   r8, 14
        CALL    c_fwd
        GOTO    c_lpush
        HEAD    w_loop, "LOOP", F_IC, 0
        LDA     r6, t_loop              ; ( dest -- )
        MOVI2   r7, t_loop_end - t_loop
        CALL    c_copy
        MOVI2   r8, 1                   ; NE: not at the limit
loop_end:
        POPR    r6
        CALL    c_back
        CALL    c_leaves
        LDA     r6, w_unloop
        MOVI2   r7, 7
        CALL    c_copy
        GOTO    c_label                 ; (a loop's end counts as a branch's target)
        HEAD    w_ploop, "+LOOP", F_IC, 0
        LDA     r6, t_ploop
        MOVI2   r7, t_ploop_end - t_ploop
        CALL    c_copy
        MOVI2   r8, 5                   ; PL: not over the border
        GOTO    loop_end
        HEAD    w_unloop, "UNLOOP", F_COMPILE, 7
        LDR3    R, RSP, 16
        ADDI2   RSP, 16
        RET
        HEAD    w_i, "I", F_COMPILE, 3
        DUP
        MOVR    T, R
        RET
        HEAD    w_j, "J", F_COMPILE, 5
        DUP
        LDR3    T, RSP, 16
        RET
        HEAD    w_for, "FOR", F_IC, 0
        LDA     r6, w_tor               ; ( -- dest ): the loop runs n + 1 times
        MOVI2   r7, 2
        CALL    c_copy
        GOTO    dest
        HEAD    w_next, "NEXT", F_IC, 0
        POPR    r6                      ; ( dest -- ): UNEXT in the line, or NEXT2 R, NEXT3 R
        MOVI2   r1, 2
        CALL    c_room
        XOR3    r3, r0, r6
        MOVI2   r2, 5
        LSR2    r3, r2
        B       NE, @far
        MOVI2   r2, 31
        AND3    r4, r6, r2
        MOVI2   r2, 8
        LSL2    r4, r2
        MOVI2   r2, $48
        OR2     r4, r2
        GOTO    c_put
@far:   LDA     r5, $2288
        MOVI2   r1, 3
        CALL    c_room
        SUB3    r4, r6, r0
        ADDI2   r4, -3
        MOVI2   r2, -128
        CMP2    r4, r2
        B       GE, @have
        LDA     r5, $22C8
        MOVI2   r1, 4
        CALL    c_room
        SUB3    r4, r6, r0
        ADDI2   r4, -4
        LDA     r2, -32768
        CMP2    r4, r2
        B       GE, @have
        MOVI2   r0, -22
        GOTO    throw_r0
@have:  DECR    r1                      ; the offset behind two bytes
        CALL    c_field
        INCR    r1
        MOVI2   r2, 8
        LSL2    r4, r2
        OR2     r4, r5
        GOTO    c_put

; ---------------------------------------------------------------- texts
; c_string ( a n -- ): a counted text at HERE, behind a call
c_string:
        POPR    r2
        POPR    r0
        LDA     r1, 255
        CMP2    r2, r1
        B       HI, @long
        LDR3    r1, r31, U_DP
        STRB    r2, r1
        INCR    r1
        ADD3    r3, r1, r2
        STR3    r3, r31, U_DP
        MOVI2   r3, 0
        STR3    r3, r30, G_CALLAT       ; no tail call
        GOTO    cmove_up
@long:  MOVI2   r0, -18
        GOTO    throw_r0
; S" while interpreting: into one of two buffers, in turn
        HEAD    w_squote, "S\"", F_IMMEDIATE, 0
        PUSHL   '"'                     ; ( "ccc" -- a n )
        CALL    w_parse
        LDR3    r0, r31, U_STATE
        CMPI2   r0, 0
        B       EQ, @interp
        LDA     r6, w_psquote
@comp:  CALL    c_call
        GOTO    c_string
@interp:
        LDA     r1, 512
        CMPR    T, r1
        B       HI, @long
        MOVR    r2, T
        MOV2    r0, S
        LDR3    r3, r30, G_SBUF
        XOR2    r3, r1
        STR3    r3, r30, G_SBUF
        LDA     r1, SBUF
        ADD2    r1, r3
        MOV2    S, r1
        GOTO    cmove_up
@long:  MOVI2   r0, -18
        GOTO    throw_r0
        HEAD    w_dotquote, ".\"", F_IC, 0
        PUSHL   '"'
        CALL    w_parse
        LDA     r6, w_pdotquote
        CALL    c_call
        GOTO    c_string
        HEAD    w_abortq, "ABORT\"", F_IC, 0
        PUSHL   '"'
        CALL    w_parse
        LDA     r6, w_pabortq
        CALL    c_call
        GOTO    c_string
        .chain  SYSTEM
        HEAD    w_psquote, "(S\")", 0, 0
        DUP                             ; ( -- a n ): the text behind the call
        MOVR    T, R
        LDRB    r0, T
        INC
        PUSHR   r0
        ADD3    R, S, T                 ; back behind it
        RET
        HEAD    w_pdotquote, "(.\")", 0, 0
        DUP
        MOVR    T, R
        LDRB    r0, T
        INC
        PUSHR   r0
        ADD3    R, S, T
        GOTO    w_type
        HEAD    w_pabortq, "(ABORT\")", 0, 0
        MOV2    r1, R                   ; ( f -- ): THROW -2 if f
        LDRB    r0, r1
        ADD3    R, r1, r0
        INCR    R
        CMPI2   T, 0
        DROP
        B       NE, @abort
        RET
@abort: STR3    r1, r30, G_ABORTMSG
        MOVI2   r0, -2
        GOTO    throw_r0
        .chain  FORTH

; ================================================================ tables
.macro ERROR pn, pname
        .cell   pn, pname
.endm
        .align  8
errtab: ERROR   -3, msg_3
        ERROR   -4, msg_4
        ERROR   -5, msg_5
        ERROR   -6, msg_6
        ERROR   -7, msg_7
        ERROR   -8, msg_8
        ERROR   -9, msg_9
        ERROR   -10, msg_10
        ERROR   -11, msg_11
        ERROR   -16, msg_16
        ERROR   -18, msg_18
        ERROR   -19, msg_19
        ERROR   -22, msg_22
        ERROR   -23, msg_23
        ERROR   -24, msg_24
        ERROR   -31, msg_31
        ERROR   -33, msg_33
        ERROR   -34, msg_34
        ERROR   -35, msg_35
        ERROR   -41, msg_41
        ERROR   -42, msg_42
        ERROR   -43, msg_43
        ERROR   -46, msg_46
        ERROR   -49, msg_49
        ERROR   -50, msg_50
        ERROR   -54, msg_54
        ERROR   -256, msg_256
        ERROR   -257, msg_257
        ERROR   -258, msg_258
        ERROR   -259, msg_259
        ERROR   -260, msg_260
        ERROR   -261, msg_261
        ERROR   -262, msg_262
        ERROR   -263, msg_263
        ERROR   -264, msg_264
        ERROR   -265, msg_265
        ERROR   -266, msg_266
        ERROR   -267, msg_267
        ERROR   -268, msg_268
        ERROR   -269, msg_269
        ERROR   -270, msg_270
        ERROR   -271, msg_271
        ERROR   -272, msg_272
        ERROR   -273, msg_273
        ERROR   -275, msg_275
        ERROR   -276, msg_276
        ERROR   -277, msg_277
        ERROR   -278, msg_278
        ERROR   -280, msg_280
        ERROR   -281, msg_281
        ERROR   -282, msg_282
        .cell   0
msg_3:   .ascii "stack overflow", 0
msg_4:   .ascii "stack underflow", 0
msg_5:   .ascii "return stack overflow", 0
msg_6:   .ascii "return stack underflow", 0
msg_7:   .ascii "loops nested too deep", 0
msg_8:   .ascii "dictionary full", 0
msg_9:   .ascii "no such address", 0
msg_10:  .ascii "division by zero", 0
msg_11:  .ascii "result out of range", 0
msg_16:  .ascii "a name is missing", 0
msg_18:  .ascii "text too long", 0
msg_19:  .ascii "name too long", 0
msg_22:  .ascii "control structure mismatch", 0
msg_23:  .ascii "address not aligned", 0
msg_24:  .ascii "invalid numeric argument", 0
msg_33:  .ascii "block read error (no card?)", 0
msg_34:  .ascii "block write error", 0
msg_35:  .ascii "invalid block number", 0
msg_31:  .ascii "not a CREATEd word", 0
msg_41:  .ascii "float: rounded", 0
msg_42:  .ascii "float: division by zero", 0
msg_43:  .ascii "float: too big", 0
msg_46:  .ascii "float: invalid operation", 0
msg_49:  .ascii "search order: more than 8 word lists", 0
msg_50:  .ascii "search order: none left", 0
msg_54:  .ascii "float: too small", 0
msg_256: .ascii "undefined opcode", 0
msg_257: .ascii "heap full", 0
msg_258: .ascii "unexpected interrupt", 0
msg_259: .ascii "not a source block", 0
msg_260: .ascii "no such range", 0
msg_261: .ascii "block damaged (its CRC)", 0
msg_262: .ascii "no volume (NEW-VOLUME makes one)", 0
msg_263: .ascii "bad image", 0
msg_264: .ascii "no shadow block", 0
msg_265: .ascii "a directory block (DIR shows it)", 0
msg_266: .ascii "no such file or directory", 0
msg_267: .ascii "no free directory block (the range DIR)", 0
msg_268: .ascii "that name is there already", 0
msg_269: .ascii "a directory (RMDIR removes it)", 0
msg_270: .ascii "directory not empty", 0
msg_271: .ascii "no room for it in the range", 0
msg_272: .ascii "not a program", 0
msg_273: .ascii "not a file for this word", 0
msg_275: .ascii "LOADs nested too deep", 0
msg_278: .ascii "a Scheme block", 0
msg_276: .ascii "Lisp stack overflow", 0
msg_277: .ascii "Lisp stack underflow", 0
msg_280: .ascii "jump to nowhere", 0
msg_281: .ascii "a kind of JPEG that is not decoded (progressive?)", 0
msg_282: .ascii "a damaged picture", 0

        .align  8
wl_init:                                ; the word lists, in the order of WL_FORTH ..
        .threads FORTH
        .threads COMPUTER
        .threads SYSTEM
        .threads ROOT

fs_text:
        .incbin "core.fs"
fs_end:
tasks_text:
        .incbin "tasks.fs"
tasks_end:
screen_text:
        .incbin "wordlists.fs"
        .incbin "asm.fs"
        .incbin "float.fs"
        .incbin "perf.fs"
        .incbin "screen.fs"
        .incbin "graphics.fs"
        .incbin "sound.fs"
        .incbin "keyboard.fs"
        .incbin "mouse.fs"
screen_end:
blocks_text:
        .incbin "blocks.fs"
        .incbin "devices.fs"
        .incbin "picture.fs"
        .incbin "net.fs"
        .incbin "inet.fs"
        .incbin "editor.fs"
blocks_end:
.ifdef TEST
        .align  8
test_done:
        .cell   0
test_text:
.ifdef BENCH
        .incbin "bench.fs"
.else
        .incbin "tester.fs"
.ifdef FUZZ
        .incbin "build/fuzz.fs"
.else
.ifdef TASKTEST
        .incbin "tasktest.fs"
.else
.ifdef CARDTEST
        .incbin "cardtest.fs"
.else
.ifdef LOADTEST
        .incbin "loadtest.fs"
.else
.ifdef SCREENTEST
        .incbin "screentest.fs"
.else
.ifdef FILETEST
        .incbin "filetest.fs"
.else
.ifdef ASMTEST
        .incbin "asmtest.fs"
        .incbin "build/asmcheck.fs"
.else
.ifdef EDITTEST
        .incbin "edittester.fs"
        .incbin "edittest.fs"
.else
.ifdef PAIRTEST
        .incbin "edittester.fs"
        .incbin "pairtest.fs"
.else
.ifdef GFXTEST
        .incbin "gfxtest.fs"
.else
.ifdef SOUNDTEST
        .incbin "soundtest.fs"
.else
.ifdef PLAYTEST
        .incbin "playtest.fs"
.else
.ifdef MOUSETEST
        .incbin "edittester.fs"
        .incbin "mousetest.fs"
.else
.ifdef NETTEST
        .incbin "build/netframes.fs"
        .incbin "nettest.fs"
.else
.ifdef INETTEST
        .incbin "build/inetframes.fs"
        .incbin "inettest.fs"
.else
.ifdef DEVTEST
        .incbin "devtest.fs"
.else
.ifdef FUNCTEST
        .incbin "build/funccheck.fs"
.else
.ifdef FLOATTEST
        .incbin "floattest.fs"
        .incbin "build/floatcheck.fs"
.else
.ifdef ROOMTEST
        .incbin "roomtest.fs"
.else
.ifdef PICTEST
        .incbin "build/picsums.fs"
        .incbin "pictest.fs"
.else
.ifdef DIRTEST
        .incbin "dirtest.fs"
.else
        .incbin "test.fs"
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
.endif
test_end:
.endif
        .align  32
kernel_end:
        .cell   0
