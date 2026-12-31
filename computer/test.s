; test.s: the first program in the boot RAM. It says hello on UART0, tests the processor, the boot RAM and
; the DDR3 with its caches, runs its tests again out of the DDR3, and then sends back what it receives. computer.md, "The test program".
;
; r30 = UART0    r29 = how many tests failed    r28 = a test's answer: 0 is good
; r27, r26 = what the exceptions' handlers leave    r0 .. r9: for everyone    r10 .. r12: the DDR3's tests
; r20 .. r25: the interrupts' handlers. key_int, at the very end, takes r1 .. r7, too

BOARD   = $7000_0000
UART0   = $7001_0000
MEMORY  = $7000_3000            ; the memory's registers
RAM     = $2C00                 ; the memory test: RAM .. RAM_END - 1
RAM_END = $3000
PSTACK  = $37F8                 ; the stacks' first cells
RSTACK  = $3FF8
IPSTACK = $33F8                 ; the interrupts' stacks
IRSTACK = $3BF8
IRQC    = $7000_1000            ; the interrupt controller
TIMER   = $7000_2000            ; the timers
PERF    = $7000_4000            ; the performance counters
KEYBD   = $7000_6000            ; the keyboard and the mouse
SDCARD  = $7000_7000            ; the microSD card
SPI0    = $7000_8000            ; SPI bus 0
SPI1    = $7000_9000            ; SPI bus 1
I2C0    = $7000_A000            ; I2C bus 0
I2C1    = $7000_B000            ; I2C bus 1
XINTS   = $7000_C000            ; the interrupt inputs
INSIDE  = $FFFC_0000_FFFF_FFFF  ; IRQ_FLAGS without the interrupt inputs: outside anything may be
FLASH   = $7000_D000            ; the SPI flash
COPY    = $0002_0000            ; in the DDR3: this program once more,
CELLS   = $0010_0000            ; 48 KB, more than the D-cache holds,
CODE    = $0003_4000            ; code that is written there,
STACKS  = $0020_0000            ; the stacks
PIXELS  = $3C10_0000            ; the test's graphics
VIDEO   = $7010_0000            ; the video unit
BLIT    = $7000_F000            ; the blitter
SOUND   = $7000_5000            ; the sound
MP3     = $7004_0000            ; the MP3 decoder
JPEG    = $7005_0000            ; the picture decoder
BANKS   = $7003_0000            ; its two banks
ETH     = $7000_E000            ; Ethernet
ETHRX   = $7002_0000            ; its receive window
ETHTX   = $7002_1000            ; its send window
DRAWN   = $3C20_0000            ; where the test of it draws
WT      = $3C00_0000            ; the write-through region
HARMONIC = $400CC82BBAB7A28B ; 1/20 + 1/19 + .. + 1, as a float

; ---------------------------------------------------------------- the vector table
        .org    0
        GOTO    start
        .org    8               ; an undefined opcode of 2 bytes: go on behind it
        GOTO    exc1
        .org    16              ; misaligned, by a load of 3 bytes
        GOTO    exc2
        .org    56              ; no room: RTI runs the store again
        INCR    r26
        RTI

        .org    24
        LIT     3
        GOTO    unexpected
        .org    32
        LIT     4
        GOTO    unexpected
        .org    40
        LIT     5
        GOTO    unexpected
        .org    48              ; a division by 0, by an instruction of 4 bytes
        GOTO    exc6
        .rept   6
        .org    8 * (# + 8)
        LIT     # + 8
        GOTO    unexpected
        .endr
        .org    8 * 14          ; the blitter's queue is full: RTI runs the store again
        INCR    r25
        RTI
        .rept   4
        .org    8 * (# + 15)
        LIT     # + 15
        GOTO    unexpected
        .endr
        .org    8 * 19          ; a float divided by 0, by one of 4 bytes
        GOTO    exc19
        .rept   46
        .org    8 * (# + 20)
        LIT     # + 20
        GOTO    unexpected
        .endr
        .org    8 * 66          ; timer 0
        GOTO    timer_int
        .rept   5
        .org    8 * (# + 67)
        LIT     # + 67
        GOTO    unexpected
        .endr
        .org    8 * 72          ; the keyboard and the mouse
        GOTO    key_int
        .rept   5
        .org    8 * (# + 73)
        LIT     # + 73
        GOTO    unexpected
        .endr
        .org    8 * 78          ; UART0
        GOTO    uart_int
        .rept   47
        .org    8 * (# + 79)
        LIT     # + 79
        GOTO    unexpected
        .endr
        .org    8 * 126         ; the software interrupts
        GOTO    soft62
        .org    8 * 127
        GOTO    soft63
        .rept   128
        .org    8 * (# + 128)
        LIT     # + 128
        GOTO    unexpected
        .endr

        .org    $800
exc1:   MOVI2   r27, 1
        ADDI2   R, 2
        RTI
exc6:   MOVI2   r27, 6
        ADDI2   R, 4
        RTI
exc19:  MOVI2   r27, 19
        ADDI2   R, 4
        RTI
exc2:   MOV2    r27, EADDR
        ADDI2   R, 3
        RTI

; The software interrupts write down that they came, digit by digit, in r25. 63 comes first and calls
; for both again: 62 is more urgent and comes in between, 63 only when this one has ended.
soft63: DUP
        LIT     1 << 63
        STR3    T, r22, 0               ; IRQ_FLAGS: this one is served
        MOVR    T, r25
        LSLI    4
        ADDI2   T, 3
        MOVR    r25, T
        CMPI2   T, 3
        B       NE, soft9
        SETE
        LIT     3 << 62
        STR3    T, r22, $18             ; IRQ_SET
        MOVI2   r24, 20                 ; it comes within a few ticks
soft1:  NEXT2   r24, soft1
        MOVR    T, r25
        LSLI    4
        ADDI2   T, 1
        MOVR    r25, T
soft9:  DROP
        RTI
soft62: DUP
        LIT     1 << 62
        STR3    T, r22, 0
        MOVR    T, r25
        LSLI    4
        ADDI2   T, 2
        MOVR    r25, T
        DROP
        RTI

; Timer 0: counts r20 down; the first time leaves TICKS in r25, each time in r24. At 0 it stops the timer.
timer_int:
        DUP
        LIT     1
        STRW3   T, r21, 12              ; FLAGS: F
        LDR3    r24, r21, $40
        CMPI2   r25, 0
        B       NE, timer1
        MOV2    r25, r24
timer1: ADDI2   r20, -1
        B       NE, timer9
        LIT     0
        STRW3   T, r21, 0
timer9: DROP
        RTI

; UART0: sends the text at r23, if there is one (r23 = 0 at its end), and sends back what came in
uart_int:
        DUP
        CMPI2   r23, 0
        B       EQ, uart3
uart1:  LDRW3   T, r30, 4               ; as long as there is room
        LSRI    2
        B       CS, uart3
        LDRB    r24, r23
        INCR    r23
        CMPI2   r24, 0
        B       EQ, uart2
        STRW3   r24, r30, 0
        GOTO    uart1
uart2:  MOVI2   r23, 0
        MOVI2   r24, 1                  ; from now on only for what comes in
        STRW3   r24, r30, 12
uart3:  LDRW3   T, r30, 0
        MOVR    r24, T
        LSRI    9                       ; C = VALID
        B       CC, uart9
        LIT     255
        ANDR    r24, T
uart4:  LDRW3   T, r30, 4
        LSRI    2
        B       CS, uart4
        STRW3   r24, r30, 0
        CMPI2   r24, 13
        B       NE, uart3
        MOVI2   r24, 10
        GOTO    uart4
uart9:  DROP
        RTI

; The keyboard and the mouse: shows KEYS and MOUSE as they come. The three left modifiers Ctrl, Shift and Alt light
; Num, Caps and Scroll. Only when all tests are done: it changes r1 .. r7.
key_int:
        DUP
        LIT     KEYBD
        MOVR    r6, T
key1:   LDR3    r7, r6, 0               ; KEYS; 0: none is left
        CMPI2   r7, 0
        B       EQ, key2
        LIT     7
        ANDR    T, r7
        STRW3   T, r6, $18              ; LEDS
        LIT     t_keys
        CALL    show
        GOTO    key1
key2:   LDRW3   T, r6, $10
        LSRI    2                       ; C = MOUSE
        B       CC, key3
        LDR3    r7, r6, 8
        LIT     t_mouse
        CALL    show
key3:   LDRW3   T, r30, 4               ; room for one byte: uart_int may have been about to send it
        LSRI    2
        B       CS, key3
        DROP
        RTI
show:   CALL    puts                    ; the text at T, r7 with 16 digits
        MOVR    T, r7
        LSRI    32
        MOVR    r3, T
        CALL    hex8
        MOV2    r3, r7
        CALL    hex8
        GOTO    crlf

unexpected:                     ; T = its number, R = where
        MOVR    r8, T
        MOV2    r9, R
        LIT     UART0
        MOVR    r30, T
        LIT     t_unexp
        CALL    puts
        MOV2    r3, r8
        CALL    hex8
        LIT     t_at
        CALL    puts
        MOV2    r3, r9
        CALL    hex8
        CALL    crlf
stop:   GOTO    stop

; ---------------------------------------------------------------- the start
start:  LIT     PSTACK
        MOVR    PSP, T
        LIT     RSTACK
        MOVR    RSP, T
        LIT     IPSTACK
        MOVR    IPSP, T
        LIT     IRSTACK
        MOVR    IRSP, T
        LIT     IRQC
        MOVR    r22, T
        MOVI2   r23, 0
        LIT     UART0
        MOVR    r30, T
        MOVI2   r29, 0
        LIT     t_hello
        CALL    puts
        LIT     BOARD
        MOVR    r7, T
        LDRW3   r3, r7, 0
        CALL    hex8
        LIT     t_clock
        CALL    puts
        LDRW3   r3, r7, 4
        CALL    hex8
        CALL    crlf

        LIT     n_arith
        CALL    puts
        CALL    arith
        CALL    result
        LIT     n_mul
        CALL    puts
        CALL    mul
        CALL    result
        LIT     n_divide
        CALL    puts
        CALL    divide
        CALL    result
        LIT     n_float
        CALL    puts
        CALL    float
        CALL    result
        LIT     n_stack
        CALL    puts
        CALL    stack
        CALL    result
        LIT     n_calls
        CALL    puts
        CALL    calls
        CALL    result
        LIT     n_ram
        CALL    puts
        CALL    ram
        CALL    result
        LIT     n_bytes
        CALL    puts
        CALL    bytes
        CALL    result
        LIT     n_code
        CALL    puts
        CALL    code
        CALL    result
        LIT     n_exc
        CALL    puts
        CALL    exc
        CALL    result
        CALL    full            ; prints its name itself
        CALL    result

        LIT     n_irqs
        CALL    puts
        CALL    irqs
        CALL    result
        CALL    sends           ; prints its name itself
        CALL    result
        LIT     n_timers
        CALL    puts
        CALL    timers
        CALL    result
        LIT     n_spi
        CALL    puts
        LIT     1 << 10                 ; its interrupt
        MOVR    r7, T
        LIT     SPI0
        CALL    spibus
        CALL    result
        LIT     n_spi1
        CALL    puts
        LIT     1 << 11
        MOVR    r7, T
        LIT     SPI1
        CALL    spibus
        CALL    result
        LIT     n_i2c0
        CALL    puts
        LIT     1 << 12
        MOVR    r7, T
        LIT     I2C0
        CALL    scan
        CALL    result
        LIT     n_i2c1
        CALL    puts
        LIT     1 << 13
        MOVR    r7, T
        LIT     I2C1
        CALL    scan
        CALL    result
        LIT     n_uarts
        CALL    puts
        CALL    uarts
        CALL    result
        LIT     n_xint
        CALL    puts
        CALL    xints
        CALL    result
        LIT     n_card
        CALL    puts
        CALL    card
        LIT     t_none                  ; no card: not a failure
        CMPI2   r28, 2
        B       EQ, nocard
        CALL    result
        GOTO    cardend
nocard: CALL    puts
cardend:
        LIT     n_flash
        CALL    puts
        CALL    flash
        CALL    result
        LIT     n_keys
        CALL    puts
        CALL    keys
        CALL    result
        LIT     n_eth
        CALL    puts
        CALL    ether
        LIT     t_nomod                 ; no module: not a failure
        CMPI2   r28, 2
        B       EQ, nomod
        CALL    result
        GOTO    ethend
nomod:  CALL    puts
ethend:
        LIT     n_mp3
        CALL    puts
        CALL    mp3s
        CALL    result
        LIT     n_sound
        CALL    puts
        CALL    sounds
        CALL    result

        LIT     n_ready         ; the DDR3. Not ready: none of its tests, a load would wait for ever
        CALL    puts
        CALL    ready
        CALL    result
        CMPI2   r28, 0
        B       NE, end0
        LIT     n_lines
        CALL    puts
        CALL    lines
        CALL    result
        LIT     n_cells
        CALL    puts
        CALL    cells
        CALL    result
        LIT     n_wt
        CALL    puts
        CALL    through
        CALL    result
        LIT     n_video
        CALL    puts
        CALL    video
        CALL    result
        LIT     n_blit
        CALL    puts
        CALL    blits
        CALL    result
        LIT     n_jpeg
        CALL    puts
        CALL    jpegs
        CALL    result
        LIT     n_dcode
        CALL    puts
        LIT     CODE
        CALL    code1
        CALL    result
        CALL    copy            ; the program into the DDR3, the stacks too
        LIT     STACKS - 8
        MOVR    PSP, T
        LIT     STACKS + $FFF8
        MOVR    RSP, T
        LIT     n_again
        CALL    puts
        MOVI2   r12, 0          ; how many of them fail
        LIT     arith
        CALL    again
        LIT     mul
        CALL    again
        LIT     divide
        CALL    again
        LIT     float
        CALL    again
        LIT     stack
        CALL    again
        LIT     calls
        CALL    again
        LIT     bytes
        CALL    again
        LIT     exc
        CALL    again
        LIT     irqs
        CALL    again
        MOV2    r28, r12
        CALL    result
end0:
        LIT     n_perf
        CALL    puts
        CALL    perfs
        CALL    result

        LIT     t_good
        CMPI2   r29, 0
        B       EQ, end1
        LIT     t_bad
        CALL    puts
        GOTO    end2
end1:   CALL    puts
        LIT     BOARD                   ; all good: the green LED on; it must read back
        MOVR    r6, T
        MOVI2   r3, 1
        STRW3   r3, r6, $14
        LDRW3   r3, r6, $14
        CMPI2   r3, 1
        B       EQ, end2
        LIT     t_failed
        CALL    puts
end2:

; ---------------------------------------------------------------- what comes in goes out: uart_int, key_int
        MOVI2   r3, 1                   ; RXIE
        STRW3   r3, r30, 12
        LIT     KEYBD
        MOVR    r6, T
        MOVI2   r3, 7                   ; KIE, MIE, TXEN
        STRW3   r3, r6, $14
        LIT     1 << 14 | 1 << 8
        STR3    T, r22, $28
        SETE
echo:   WAIT
        GOTO    echo

; ---------------------------------------------------------------- output
; putc: the byte in r2. puts: the text at T, up to a 0. hex8: r3 with 8 digits. They change r1 .. r5, T.
putc:   LDRW3   T, r30, 4       ; STATUS
        LSRI    2               ; C = TXF
        B       CS, putc
        STRW3   r2, r30, 0
        RET

puts:   MOVR    r1, T
puts1:  LDRB    r2, r1
        CMPI2   r2, 0
        B       EQ, puts2
        CALL    putc
        INCR    r1
        GOTO    puts1
puts2:  RET

crlf:   LIT     t_crlf
        GOTO    puts

twohex: LSLI    24                      ; T with 2 digits
        MOVR    r3, T
        MOVI2   r4, 1
        GOTO    hex0
hex8:   MOVI2   r4, 7
hex0:   MOVI2   r5, 15
hex1:   MOVR    T, r3
        LSRI    28
        ANDR    T, r5
        MOVR    r2, T
        ADDI2   r2, '0'
        CMPI2   r2, '9'
        B       LS, hex2
        ADDI2   r2, 7
hex2:   CALL    putc
        MOVR    T, r3
        LSLI    4
        MOVR    r3, T
        NEXT2   r4, hex1
        RET

result: LIT     t_ok
        CMPI2   r28, 0
        B       EQ, res1
        INCR    r29
        LIT     t_failed
res1:   GOTO    puts

; ---------------------------------------------------------------- the tests: r28 = 0 if all is right
good:   MOVI2   r28, 0
        RET
bad:    MOVI2   r28, 1
        RET

A = $1234_5678_9ABC_DEF0
BB = $FEDC_BA98_7654_3211

arith:  LIT     A
        MOVR    r5, T
        LIT     BB
        MOVR    r6, T
        ADD3    r7, r5, r6              ; with a carry
        B       CC, bad
        LIT     A + BB
        CMPR    T, r7
        B       NE, bad
        SUB3    r7, r5, r6
        LIT     A - BB
        CMPR    T, r7
        B       NE, bad
        XOR3    r7, r5, r6
        LIT     A ^ BB
        CMPR    T, r7
        B       NE, bad
        MOVI2   r4, 13
        ROL3    r7, r5, r4
        LIT     (A << 13) | (A >> 51)
        CMPR    T, r7
        B       NE, bad
        ASR3    r7, r6, r4
        LIT     (BB - (1 << 64)) >> 13
        CMPR    T, r7
        B       NE, bad
        CLZ     r7, r5
        CMPI2   r7, 3
        B       NE, bad
        PCNT    r7, r5
        CMPI2   r7, 32
        B       NE, bad
        GOTO    good

mul:    DUP
        DUP
        LIT     A
        MOVR    S, T
        LIT     BB
        MUL                             ; {S, T}
        MOVR    r5, T
        MOV2    r6, S
        DROP
        LIT     A * BB
        CMPR    T, r5
        B       NE, mul9
        LIT     (A * BB) >> 64
        CMPR    T, r6
        B       NE, mul9
        DROP
        GOTO    good
mul9:   DROP
        GOTO    bad

stack:  MOV2    r6, PSP                 ; 100 numbers onto the stack, far more than its cache holds
        MOVI2   r4, 99
stack1: DUP
        MOVR    T, r4
        NEXT2   r4, stack1
        MOVI2   r4, 98
stack2: ADD
        NEXT2   r4, stack2
        MOVR    r5, T
        DROP
        MOV2    r7, PSP
        CMP2    r6, r7
        B       NE, bad
        LIT     4950
        CMPR    T, r5
        B       NE, bad
        GOTO    good

calls:  MOVI2   r4, 60                  ; a call in a call in a call ..
        MOVI2   r5, 0
        MOV2    r6, RSP
        CALL    deeper
        MOV2    r7, RSP
        CMP2    r6, r7
        B       NE, bad
        CMPI2   r5, 60
        B       NE, bad
        GOTO    good
deeper: CMPI2   r4, 0
        B       EQ, deep1
        DECR    r4
        CALL    deeper
        INCR    r5
deep1:  RET

ram:    LIT     $9E37_79B9_7F4A_7C15    ; every cell gets another value
        MOVR    r5, T
        LIT     RAM
        MOVR    r4, T
        MOVI2   r7, 0
        LIT     (RAM_END - RAM) // 8 - 1
        MOVR    r6, T
ram1:   STR     r7, r4
        ADD2    r7, r5
        INCWR   r4
        NEXT2   r6, ram1
        LIT     RAM
        MOVR    r4, T
        MOVI2   r7, 0
        LIT     (RAM_END - RAM) // 8 - 1
        MOVR    r6, T
ram2:   LDR     r8, r4
        CMP2    r8, r7
        B       NE, bad
        ADD2    r7, r5
        INCWR   r4
        NEXT2   r6, ram2
        GOTO    good

bytes:  LIT     RAM
        MOVR    r4, T
        LIT     $8182_8384_8586_8788
        STR3    T, r4, 0
        MOVI2   r5, $5A
        STRB3   r5, r4, 3
        LIT     $CDEF
        STRH3   T, r4, 6
        LDR3    r6, r4, 0
        LIT     $CDEF_8384_5A86_8788
        CMPR    T, r6
        B       NE, bad
        LDRB3   r6, r4, 5
        LIT     $83
        CMPR    T, r6
        B       NE, bad
        LDRSB3  r6, r4, 5
        CMPI2   r6, $83 - 256
        B       NE, bad
        LDRSH3  r6, r4, 6
        LIT     $CDEF - $1_0000
        CMPR    T, r6
        B       NE, bad
        LDRSW3  r6, r4, 4
        LIT     $CDEF_8384 - $1_0000_0000
        CMPR    T, r6
        B       NE, bad
        GOTO    good

code:   LIT     RAM + 64                ; writes  LIT8 42, RET  and calls it; then with 43
code1:  MOVR    r4, T
        LIT     $01_2A_40
        MOVR    r5, T
        STRW    r5, r4
        MOVR    T, r4
        PUSH
        EXEC
        CMPI2   T, 42
        B       NE, bad
        MOVI2   r5, 43
        STRB3   r5, r4, 1
        MOVR    T, r4
        PUSH
        EXEC
        CMPI2   T, 43
        B       NE, bad
        GOTO    good

exc:    MOVI2   r27, 0                  ; an undefined opcode, a misaligned load
        .byte   $41, 0
        CMPI2   r27, 1
        B       NE, bad
        LIT     RAM + 3
        MOVR    r4, T
        LDR     r5, r4
        CMPR    T, r27
        B       NE, bad
        GOTO    good

divide: MOVI2   r1, -100                ; whole divisions, towards 0 and down
        MOVI2   r2, 7
        DIV3    r3, r1, r2
        MOD3    r4, r1, r2
        DIVD3   r5, r1, r2
        MODD3   r6, r1, r2
        CMPI2   r3, -14
        B       NE, bad
        CMPI2   r4, -2
        B       NE, bad
        CMPI2   r5, -15
        B       NE, bad
        CMPI2   r6, 5
        B       NE, bad
        LIT     $FEDC_BA98_7654_3210    ; q * b + r = a, unsigned
        MOVR    r1, T
        LIT     $1_2345_6789
        MOVR    r2, T
        MOV2    S, r1
        UDIVMOD                         ; S = the remainder, T = the quotient
        MOV2    r3, S
        MOV2    S, r2
        MUL
        ADDR    T, r3
        CMPR    T, r1
        B       NE, bad
        CMP2    r3, r2
        B       CS, bad
        MOVI2   r27, 0                  ; by 0: exception 6, and nothing has changed
        MOVI2   r2, 0
        MOVI2   r3, 77
        DIV3    r3, r1, r2
        CMPI2   r27, 6
        B       NE, bad
        CMPI2   r3, 77
        B       NE, bad
        GOTO    good

float:  MOVI2   FST, 0
        LIT     F(3.0)
        MOVR    r1, T
        LIT     F(4.0)
        MOVR    r2, T
        FMUL3   r3, r1, r1              ; the root of 3 * 3 + 4 * 4, + 3 / 4
        FMA3    r3, r2, r2
        FSQRT2  r3, r3
        FDIV3   r4, r1, r2
        FADD2   r3, r4
        LIT     F(5.75)
        CMPR    T, r3
        B       NE, bad
        CMPI2   FST, 0                  ; all of it was exact
        B       NE, bad
        LIT     F(1.0)
        MOVR    r1, T
        MOVI2   r3, 0
        MOVI2   r5, 20                  ; 1/20 + 1/19 + .. + 1
float1: ITOF2   r4, r5
        FDIV3   r4, r1, r4
        FADD2   r3, r4
        DECR    r5
        CMPI2   r5, 0
        B       NE, float1
        LIT     HARMONIC
        CMPR    T, r3
        B       NE, bad
        CMPI2   FST, 1                  ; NX: rounded
        B       NE, bad
        LIT     F(-2.5)                 ; to whole numbers: -2 and -3
        MOVR    r1, T
        FTOI2   r2, r1
        FTOID2  r3, r1
        CMPI2   r2, -2
        B       NE, bad
        CMPI2   r3, -3
        B       NE, bad
        FNARROW2 r2, r1                 ; 32 bits and back
        FWIDE2  r2, r2
        FCMP2   r2, r1
        B       FNE, bad
        MOVI2   r2, 0                   ; - 2.5 / 0 = - infinity, and DZ
        FDIV3   r3, r1, r2
        CMPI2   FST, 9
        B       NE, bad
        FCMP2   r3, r1
        B       FGE, bad
        LIT     1 << 11                 ; with DZ enabled exception 19, and nothing has changed
        MOVR    FST, T
        MOVI2   r27, 0
        MOVI2   r3, 77
        FDIV3   r3, r1, r2
        CMPI2   r27, 19
        B       NE, bad
        CMPI2   r3, 77
        B       NE, bad
        LIT     1 << 11
        CMPR    T, FST
        B       NE, bad
        MOVI2   FST, 0
        GOTO    good

full:   MOVI2   r26, 0                  ; a text without a look at TXF: exception 7 waits
        LIT     n_full
        MOVR    r1, T
full1:  LDRB    r2, r1
        CMPI2   r2, 0
        B       EQ, full2
        STRW3   r2, r30, 0
        INCR    r1
        GOTO    full1
full2:  CMPI2   r26, 0
        B       EQ, bad
        GOTO    good

; ---------------------------------------------------------------- the interrupts
irqs:   MOVI2   r25, 0
        LIT     1 << 63
        MOVR    r5, T
        STR3    r5, r22, $28            ; IRQ_ON 63
        STR3    r5, r22, $18            ; it asks, but E = 0
        LDR3    r6, r22, $20            ; IRQ_NUMBER
        CMPI2   r6, 63
        B       NE, irqs9
        CMPI2   r25, 0
        B       NE, irqs9
        STR3    r5, r22, $30            ; IRQ_OFF: with E = 1 it does not come either
        SETE
        MOVI2   r4, 20
irqs1:  NEXT2   r4, irqs1
        CLRE
        CMPI2   r25, 0
        B       NE, irqs9
        CALL    asks6                    ; but its flag is there
        CMP2    r6, r5
        B       NE, irqs9
        LIT     3 << 62
        STR3    T, r22, $28             ; now both
        SETE
        MOVI2   r4, 100
irqs2:  NEXT2   r4, irqs2
        CLRE
        LIT     3 << 62
        STR3    T, r22, $30
        LIT     $3213                   ; 63, in it 62, the rest of 63, 63 again
        CMPR    T, r25
        B       NE, irqs9
        CALL    asks6                    ; and all is served
        CMPI2   r6, 0
        B       NE, irqs9
        MOV2    r6, ST                  ; E, I, LEVEL are 0 again
        LIT     $1FF0
        ANDR    T, r6
        CMPI2   T, 0
        B       NE, irqs9
        GOTO    good
irqs9:  CLRE
        GOTO    bad

sends:  LIT     n_sends                 ; uart_int sends this text, and the program sleeps
        MOVR    r23, T
        MOVI2   r26, 0                  ; how often it was awake
        MOVI2   r3, 2                   ; TXIE
        STRW3   r3, r30, 12
        LIT     1 << 14
        STR3    T, r22, $28
        SETE
sends1: CLRE
        CMPI2   r23, 0
        B       EQ, sends2
        WAIT
        INCR    r26
        SETE
        GOTO    sends1
sends2: LIT     1 << 14
        STR3    T, r22, $30
        CMPI2   r26, 0                  ; more than 16 characters: not all at once
        B       EQ, bad
        GOTO    good

; ---------------------------------------------------------------- the timers
timers: LIT     TIMER
        MOVR    r21, T
        MOVR    r3, T                   ; the registers of timer r4
        MOVI2   r4, 0
        LIT     $1817_0302              ; their interrupts: 2, 3, 23, 24
        MOVR    r9, T
tim1:   LIT     63
        ANDR    T, r9
        MOVR    r5, T
        MOVI2   r6, 1
        LSL3    r5, r6, r5              ; its bit in IRQ_FLAGS
        LDR3    r8, r21, $40            ; TICKS
        LIT     1000
        STRW3   T, r3, 4                ; PERIOD: 1000 ticks
        LIT     7
        STRW3   T, r3, 0                ; EN, IE, ONESHOT
        LIT     1000                    ; it asks at most 1001 times
        MOVR    r7, T
tim2:   LDRW3   r6, r3, 12
        CMPI2   r6, 0
        B       NE, tim3
        NEXT2   r7, tim2
        GOTO    bad
tim3:   LDR3    r7, r21, $40
        SUB2    r7, r8                  ; 1000 ticks, and at most 100 for the program
        LIT     1000
        CMPR    T, r7
        B       HI, bad
        LIT     1100
        CMPR    T, r7
        B       LO, bad
        CMPI2   r6, 1                   ; F, not OVR
        B       NE, bad
        LDRW3   r6, r3, 0               ; it has stopped
        CMPI2   r6, 6
        B       NE, bad
        LDRW3   r6, r3, 8
        CMPI2   r6, 0
        B       NE, bad
        CALL    asks6                    ; IRQ_FLAGS: its line and no other
        CMP2    r6, r5
        B       NE, bad
        MOVI2   r6, 1
        STRW3   r6, r3, 12
        CALL    asks6
        CMPI2   r6, 0
        B       NE, bad
        MOVI2   r6, 0
        STRW3   r6, r3, 0
        ADDI2   r3, 16
        MOVR    T, r9
        LSRI    8
        MOVR    r9, T
        INCR    r4
        CMPI2   r4, 4
        B       NE, tim1

        MOVI2   r20, 11                 ; 11 interrupts of timer 0, while the program sleeps: 10 periods
        MOVI2   r25, 0
        LIT     1000
        STRW3   T, r21, 4
        LIT     1 << 2
        STR3    T, r22, $28             ; IRQ_ON
        LIT     3
        STRW3   T, r21, 0               ; EN, IE
        SETE
tim4:   CLRE
        CMPI2   r20, 0
        B       EQ, tim5
        WAIT
        SETE
        GOTO    tim4
tim5:   LIT     1 << 2
        STR3    T, r22, $30
        SUB2    r24, r25                ; 10,000 ticks, but for the few that an interrupt may wait
        LIT     9_950
        CMPR    T, r24
        B       HI, bad
        LIT     10_050
        CMPR    T, r24
        B       LO, bad
        GOTO    good

; ---------------------------------------------------------------- the DDR3
ready:  LIT     MEMORY                  ; bit 0 of MEM_STATUS, for 2 seconds at most
        MOVR    r4, T
        LIT     8_000_000
        MOVR    r5, T
ready1: LDRW3   T, r4, 0
        LSRI    1
        B       CS, good
        NEXT2   r5, ready1
        GOTO    bad

lines:  MOVI2   r4, 16                  ; each address line: a cell at 2^16 .. 2^29 holds its number
        MOVI2   r5, 1
lines1: LSL3    r6, r5, r4
        STR     r4, r6
        INCR    r4
        CMPI2   r4, 30
        B       NE, lines1
        MOVI2   r4, 16
lines2: LSL3    r6, r5, r4
        LDR     r7, r6
        CMP2    r7, r4
        B       NE, bad
        INCR    r4
        CMPI2   r4, 30
        B       NE, lines2
        GOTO    good

cells:  LIT     $9E37_79B9_7F4A_7C15    ; as ram: every cell another value
        MOVR    r5, T
        LIT     CELLS
        MOVR    r4, T
        MOVI2   r7, 0
        LIT     48 * 1024 // 8 - 1
        MOVR    r6, T
cells1: STR     r7, r4
        ADD2    r7, r5
        INCWR   r4
        NEXT2   r6, cells1
        LIT     CELLS
        MOVR    r4, T
        MOVI2   r7, 0
        LIT     48 * 1024 // 8 - 1
        MOVR    r6, T
cells2: LDR     r8, r4
        CMP2    r8, r7
        B       NE, bad
        ADD2    r7, r5
        INCWR   r4
        NEXT2   r6, cells2
        GOTO    good

through:                                ; 80 bytes, one by one, not from the start of a line; read as cells
        LIT     WT + 5
        MOVR    r4, T
        MOVI2   r5, 79
wt1:    STRB    r5, r4
        INCR    r4
        NEXT2   r5, wt1
        LIT     WT + 8
        MOVR    r4, T
        LDR3    r6, r4, 0               ; the bytes 76, 75 .. 69
        LIT     $4546_4748_494A_4B4C
        CMPR    T, r6
        B       NE, bad
        LDR3    r6, r4, 64              ; 12, 11 .. 5
        LIT     $0506_0708_090A_0B0C
        CMPR    T, r6
        B       NE, bad
        STRW3   r6, r4, 4               ; a store into a line that was read
        LDR3    r6, r4, 0
        LIT     $090A_0B0C_494A_4B4C
        CMPR    T, r6
        B       NE, bad
        GOTO    good

; a screen of text, 80 x 45 cells at WT: a line of text, the 256 characters, the 256 colours, and cells that flash; and behind it, where the
; cells have the flag GFX (all that are not written), graphics: x XOR y in 256 colours, 256 x 64, again and again. Then the first
; vertical blank must hand the registers over. A new mode starts the picture anew, so that comes soon. r8 = VIDEO, r5 = the cell
video:  LIT     VIDEO
        MOVR    r8, T
        LDRW3   r4, r8, 0               ; ID
        CMPI2   r4, 4
        B       NE, bad
        LIT     WT
        MOVR    r5, T
        LIT     $F020_2020              ; blanks, white on dark grey, with GFX
        MOVR    r4, T
        LIT     80 * 45 - 1
        MOVR    r6, T
video1: STRW3   r4, r5, 0
        ADDI2   r5, 4
        NEXT2   r6, video1
        LIT     WT
        MOVR    r5, T
        LIT     $F020_0000
        MOVR    r7, T
        LIT     t_screen
        MOVR    r1, T
video2: LDRB    r2, r1
        CMPI2   r2, 0
        B       EQ, video3
        MOVR    T, r2
        ORR     T, r7
        STRW3   T, r5, 0
        ADDI2   r5, 4
        INCR    r1
        GOTO    video2
video3: LIT     WT + 2 * 320            ; rows 2 .. 5: the characters, 64 a row
        MOVR    r5, T
        LIT     WT + 8 * 320            ; rows 8 .. 11: the colours, as the paper of blanks
        MOVR    r6, T
        LIT     WT + 14 * 320           ; row 14: half of 64 characters flash, half blink
        MOVR    r3, T
        MOVI2   r4, 0
video4: MOVR    T, r4
        ORR     T, r7
        STRW3   T, r5, 0
        MOVR    T, r4
        LSLI    16
        STRW3   T, r6, 0
        MOVR    T, r4
        CMPI2   T, 64
        B       CS, video6
        MOVI2   r9, 32
        ANDR    T, r9
        LSLI    9                       ; FLASH, bit 14
        CMPI2   T, 0
        B       NE, video5
        LIT     $8000                   ; BLINK
video5: ADDI2   T, 32                   ; from the blank on
        ADDR    T, r4
        ORR     T, r7
        STRW3   T, r3, 0
        ADDI2   r3, 4
video6: ADDI2   r5, 4
        ADDI2   r6, 4
        INCR    r4
        MOVR    T, r4
        MOVI2   r9, 63
        ANDR    T, r9
        CMPI2   T, 0
        B       NE, video7
        ADDI2   r5, 64                  ; 16 cells to the next row
        ADDI2   r6, 64
video7: MOVR    T, r4
        LSRI    8
        CMPI2   T, 0
        B       EQ, video4
        LIT     PIXELS                  ; 8 pixels a store
        MOVR    r5, T
        LIT     $0706_0504_0302_0100    ; x = 0 .. 7
        MOVR    r3, T
        MOVI2   r4, 0                   ; r4 = the store's number: y * 32 + x / 8
video10: MOVR   T, r4
        MOVI2   r9, 31
        ANDR    T, r9
        LSLI    3
        MOVR    r6, T                   ; x
        MOVR    T, r4
        LSRI    5
        XORR    T, r6                   ; x XOR y, in all 8 bytes
        MOVR    r6, T
        LSLI    8
        ORR     T, r6
        MOVR    r6, T
        LSLI    16
        ORR     T, r6
        MOVR    r6, T
        LSLI    32
        ORR     T, r6
        XORR    T, r3
        STR     T, r5
        INCWR   r5
        INCR    r4
        MOVR    T, r4
        LSRI    11
        CMPI2   T, 0
        B       EQ, video10
        LIT     $FF07                   ; GFX_CTRL: on, 8 bits, ALPHA 255
        STRW3   T, r8, $80
        LIT     PIXELS
        STRW3   T, r8, $84              ; GFX_BASE
        LIT     256
        STRW3   T, r8, $88              ; GFX_STRIDE
        LIT     $0040_0100
        STRW3   T, r8, $8C              ; GFX_VSIZE: 256 x 64
        LIT     VIDEO + $800            ; 8 sprites, one half over the other: the graphics' first 32 x 32 pixels in 8 colours
        MOVR    r5, T
        LIT     $0002_0208              ; Y = 2, X = 520
        MOVR    r6, T
        LIT     $C000_0003              ; on, 32 x 32, 8 bits, PAL_OFS 0, ALPHA 192
        MOVR    r7, T
        MOVI2   r4, 7
video11: STRW3  r6, r5, 0
        LIT     PIXELS
        STRW3   T, r5, 4                ; PATTERN
        STRW3   r7, r5, 8
        LIT     256
        STRW3   T, r5, 12               ; PSTRIDE
        LIT     $0002_000C              ; the next one: 2 lines down, 12 pixels to the right
        ADDR    T, r6
        MOVR    r6, T
        LIT     $0020_0000              ; and 32 colours on
        ADDR    T, r7
        MOVR    r7, T
        ADDI2   r5, 16
        NEXT2   r4, video11
        LIT     VIDEO + $870            ; the last one's place can be read
        MOVR    r5, T
        LDRW3   r7, r5, 0
        LIT     $0010_025C
        XORR    T, r7
        CMPI2   T, 0
        B       NE, videox
        LIT     VIDEO + $2000           ; the copper: every 8 lines another colour 32, the text's paper
        MOVR    r5, T
        LIT     $FF00_0010
        MOVR    r6, T
        LIT     $4000_0007              ; WAIT for line 7
        MOVR    r7, T
        MOVI2   r4, 89
video12: STRW3  r6, r5, 0               ; MOVE into the palette's entry 32
        LIT     $480
        STRW3   T, r5, 4
        STRW3   r7, r5, 12
        LIT     $0001_0002
        ADDR    T, r6
        MOVR    r6, T
        MOVR    T, r7
        ADDI2   T, 8
        MOVR    r7, T
        ADDI2   r5, 16
        NEXT2   r4, video12
        LIT     $C000_0000              ; END
        STRW3   T, r5, 4
        LDRW3   r7, r5, -4              ; the last WAIT can be read
        LIT     $4000_02CF
        XORR    T, r7
        CMPI2   T, 0
        B       NE, videox
        LIT     VIDEO + $100            ; COP_CTRL: on
        MOVR    r5, T
        MOVI2   r4, 1
        STRW3   r4, r5, 0
        MOVI2   r4, 1                   ; SPR_CTRL: on
        STRW3   r4, r8, $C0
        MOVI2   r4, 1                   ; TXT_CTRL: on; its place and size are right after the reset
        STRW3   r4, r8, $40
        LDRW3   T, r8, 8                ; STATUS: PENDING
        MOVI2   r9, 2
        ANDR    T, r9
        CMPI2   T, 0
        B       EQ, videox
        LIT     $110                    ; MODE 0 and at once 3 again
        STRW3   T, r8, 4
        LIT     $113
        STRW3   T, r8, 4
        MOVI2   r4, 15
        STRW3   r4, r8, $28             ; IRQ_STATUS
        LIT     1_000_000               ; the PLL takes 20 ms
        MOVR    r6, T
video8: LDRW3   T, r8, $28
        MOVI2   r9, 2              ; the frame interrupt's bit
        ANDR    T, r9
        CMPI2   T, 0
        B       NE, video9
        NEXT2   r6, video8
videox: GOTO    bad
video9: LDRW3   T, r8, 8                ; not PENDING any more
        MOVI2   r9, 2
        ANDR    T, r9
        CMPI2   T, 0
        B       NE, videox
        GOTO    good

; Ethernet, with a LAN8720 module, but without a cable. Its number is shown (registers 2 and 3). Then the chip is told to send back what it
; gets, and two frames go to our own address, one of 62 bytes and one of 302: interrupt 6, RXSTAT and every byte. At the end it negotiates
; again. r28 = 2: no module. r8 = ETH, r10 = the chip's address on MDIO, r11 = the frame's length
ether:  LIT     ETH
        MOVR    r8, T
        LDRW3   r4, r8, 4               ; STATUS: CLKOK
        MOVI2   r5, $10
        MOVR    T, r4
        ANDR    T, r5
        CMPI2   T, 0
        B       NE, eth1
        MOVI2   r28, 2
        RET
eth1:   MOVI2   r10, 0                  ; at 0 or at 1
        LIT     $0002_0000              ; read register 2
        CALL    mdio
        CMPI2   r4, 7
        B       EQ, eth2
        MOVI2   r10, 1
        LIT     $0002_0000
        CALL    mdio
eth2:   MOVR    T, r4
        LSLI    16
        MOVR    r7, T
        LIT     $0003_0000
        CALL    mdio
        MOVR    T, r7
        ORR     T, r4
        MOVR    r7, T
        MOV2    r3, r7
        CALL    hex8
        MOVI2   r2, ' '
        CALL    putc
        MOVR    T, r7
        LSRI    16
        CMPI2   T, 7
        B       NE, ethx
        LIT     $0400_6100              ; register 0: loopback, 100 Mbit/s, full duplex
        CALL    mdio
        MOVI2   r4, 0
        STRW3   r4, r8, 0               ; CTRL 0, then the address
        LIT     $0200_1234_5678
        STR3    T, r8, $10
        LIT     $105                    ; RXIE, SPEED100, RXEN
        STRW3   T, r8, 0
        MOVI2   r11, 62
        MOVI2   r14, 99                 ; the chip needs a moment for the loopback: 100 tries of 3 ms
eth3:   CALL    eloop
        CMPI2   r28, 0
        B       EQ, eth4
        NEXT2   r14, eth3
        GOTO    ethx
eth4:   LIT     302
        MOVR    r11, T
        CALL    eloop
        CMPI2   r28, 0
        B       NE, ethx
        LDRW3   r4, r8, 4               ; STATUS: CLKOK, TXIDLE, TXDONE, TXREADY, nothing waits
        CMPI2   r4, $1E
        B       NE, ethx
        CALL    ethoff
        GOTO    good
ethx:   CALL    ethoff
        GOTO    bad

ethoff: MOVI2   r4, 4
        STRW3   r4, r8, 0               ; CTRL as after reset
        STRW3   r4, r8, 4               ; TXDONE away
        LIT     1 << 6
        STR3    T, r22, 0               ; the interrupt's flag, too
        LIT     $0400_3300              ; register 0: negotiate
        GOTO    mdio

; T = what goes into MDIO, but for the chip's address. r4 = what is in there at the end, 16 bits. Uses r5, r9
mdio:   MOVR    r5, T
        MOVR    T, r10
        LSLI    21
        ORR     T, r5
        STRW3   T, r8, $1C
mdio1:  LDRW3   r4, r8, $1C
        MOVR    T, r4
        LSRI    32
        B       CS, mdio1               ; BUSY
        LIT     $FFFF
        ANDR    T, r4
        MOVR    r4, T
        RET

; a frame of r11 bytes to ourselves, so many that the last cell is full: the address, then cells that count. It must come back
eloop:  STRW3   r4, r8, 12              ; RXNEXT: nothing old
        LIT     ETHTX
        MOVR    r5, T
        LIT     $7856_3412_0002_0000    ; from byte 2 on: 02 00 12 34 56 78
        STR3    T, r5, 0
        CALL    elon
elo1:  ADDI2   r5, 8
        STR3    r12, r5, 0
        ADD2    r12, r13
        NEXT2   r6, elo1
        STRW3   r11, r8, $18            ; TXGO
        LIT     20_000                  ; 3 ms
        MOVR    r6, T
elo2:  LDRW3   T, r8, 4                ; RXAVAIL
        LSRI    1
        B       CS, elo3
        NEXT2   r6, elo2
        GOTO    bad
elo3:  CALL    asks4                   ; interrupt 6
        CMPI2   r4, $40
        B       NE, elox
        LDRW3   r4, r8, 8               ; RXSTAT: a frame, to us alone, its length
        LIT     $8000_0000
        ORR     T, r11
        CMPR    T, r4
        B       NE, elox
        LIT     ETHRX
        MOVR    r5, T
        LDR3    T, r5, 0
        LSRI    16
        MOVR    r4, T
        LIT     $7856_3412_0002
        CMPR    T, r4
        B       NE, elox
        CALL    elon
elo4:  ADDI2   r5, 8
        LDR3    r4, r5, 0
        CMP2    r4, r12
        B       NE, elox
        ADD2    r12, r13
        NEXT2   r6, elo4
        STRW3   r4, r8, 12              ; RXNEXT
        GOTO    good
elox:  GOTO    bad

elon:  MOVR    T, r11                  ; r6 = the cells behind the first one, less 1; r12, r13 what is in them
        LSRI    3
        ADDI2   T, -1
        MOVR    r6, T
        LIT     $0123_4567_89AB_CDEF
        MOVR    r12, T
        MOVR    r13, T
        RET

; the MP3 decoder: 4 frames of noise (test.mp3, by ../audio/mp3random.py: random.Random(3933)). First its 2,304 samples are read; their sum must be
; that of ../audio/mp3model.c. Then it is played for 1 ms: the bench looks at the samples; on the board the speaker is still off. r8 = MP3
mp3s:   LIT     MP3
        MOVR    r8, T
        MOVI2   r4, $11
        STRW3   r4, r8, 0               ; CTRL: ON, interrupt for IN
        CALL    asks4                   ; interrupt 26
        LIT     1 << 26
        CMPR    T, r4
        B       NE, mp3x
        MOVI2   r4, $29                 ; ON, END, interrupt for OUT
        CALL    mp3in
        MOVI2   r5, 0                   ; how many samples
        MOVI2   r7, 0                   ; their sum
        LIT     1_000_000               ; not for ever
        MOVR    r6, T
mp31:   LDRW3   r4, r8, $1C             ; COUNT
        CMPI2   r4, 0
        B       EQ, mp32
        LDRW3   T, r8, $20              ; SAMPLE
        ADDR    T, r7
        ROLI    7
        MOVR    r7, T
        INCR    r5
        GOTO    mp31
mp32:   LDRW3   T, r8, 4                ; STATUS: EMPTY?
        LSRI    7
        B       CS, mp33
        NEXT2   r6, mp31
        GOTO    mp3x
mp33:   LIT     2304
        CMPR    T, r5
        B       NE, mp3x
        LIT     $4EF6_03F8_9FC3_F889
        CMPR    T, r7
        B       NE, mp3x
        LDRW3   r4, r8, $10             ; FRAMES
        CMPI2   r4, 4
        B       NE, mp3x
        LDRW3   r4, r8, 12              ; FORMAT: 24,000, stereo, MPEG-2, 8 kbit/s
        LIT     8 << 19 | 3 << 17 | 24_000
        CMPR    T, r4
        B       NE, mp3x
        LIT     $101
        STRW3   T, r8, 0                ; CTRL: CLEAR
        LIT     1 << 26
        STR3    T, r22, 0               ; the interrupt's flag
        MOVI2   r4, $0D                 ; ON, PLAY, END
        CALL    mp3in
        LIT     1_000_000
        MOVR    r6, T
mp34:   LDRW3   r4, r8, $1C             ; COUNT: the first ones are there
        CMPI2   r4, 0
        B       NE, mp35
        NEXT2   r6, mp34
        GOTO    mp3x
mp35:   LIT     25_000                  ; 1 ms
        MOVR    r6, T
mp36:   NEXT2   r6, mp36
        MOVI2   r4, 0
        STRW3   r4, r8, 0
        GOTO    good
mp3x:   MOVI2   r4, 0
        STRW3   r4, r8, 0
        GOTO    bad

mp3in:  LIT     tune                    ; the file goes in, then r4 into CTRL
        MOVR    r5, T
        LIT     MP3 + $1000
        MOVR    r9, T
        MOVI2   r6, 21                  ; 22 cells
mp3in1: LDR     T, r5
        STR     T, r9
        ADDI2   r5, 8
        NEXT2   r6, mp3in1
        STRW3   r4, r8, 0
        RET
        .align  8
tune:
        .incbin "test.mp3"
        .align  8

; the sound: more samples than the queue holds, so that exception 7 comes; 48 samples from bank 0, and its interrupt. All that with the
; volume at 0. Then a tone that goes on for 3 seconds, on the speaker and on the HDMI cable. r8 = SOUND
sounds: LIT     SOUND
        MOVR    r8, T
        MOVI2   r4, 0
        STRW3   r4, r8, $24             ; VOL
        MOVI2   r26, 0
        MOVI2   r4, 69                  ; 70 samples: at 48,000 a second far too fast
sound1: STRW3   r4, r8, 0
        NEXT2   r4, sound1
        CMPI2   r26, 0
        B       EQ, soundx
        LIT     BANKS
        MOVR    r5, T
        MOVI2   r4, 23                  ; 24 cells of two stereo samples
sound2: STR     r4, r5
        ADDI2   r5, 8
        NEXT2   r4, sound2
        MOVI2   r4, 48
        STRW3   r4, r8, $1C             ; BLEN
        MOVI2   r4, 1
        STRW3   r4, r8, $20             ; READY: bank 0
        MOVI2   r4, $2C
        STRW3   r4, r8, 8               ; CTRL: STEREO, BIE, PLAY
        LIT     100_000                 ; 1 ms, and not for ever
        MOVR    r6, T
        MOVI2   r5, $20
sound3: LDRW3   T, r8, $18              ; BSTATUS: DONE0
        ANDR    T, r5
        CMPI2   T, 0
        B       NE, sound4
        NEXT2   r6, sound3
        GOTO    soundx
sound4: LDRW3   r4, r8, $18
        CMPI2   r4, $2C                 ; DONE0, BUNDER, bank 1 is waited for
        B       NE, soundx
        CALL    asks4                   ; interrupt 5
        CMPI2   r4, $20
        B       NE, soundx
        MOVI2   r4, 0
        STRW3   r4, r8, 8               ; CTRL
        MOVI2   r4, $68
        STRW3   r4, r8, $18             ; DONE and BUNDER away
        LDRW3   r4, r8, $18
        CMPI2   r4, 0
        B       NE, soundx
        LIT     $20
        STR3    T, r22, 0               ; the interrupt's flag, too
        LIT     $8000_8000
        STRW3   T, r8, $24              ; VOL 1.0
        LIT     $0FA0_0037
        STRW3   T, r8, $10              ; TONE: 436 Hz, an eighth of the full height
        LIT     144_000
        STRW3   T, r8, $14              ; LEN
        MOVI2   r4, $11
        STRW3   r4, r8, 8               ; CTRL: HDMI, the speaker on
        GOTO    good
soundx: GOTO    bad

;
; the performance counters. They have run since the reset: the six kinds of ticks must add up to TICKS. Then a loop whose counts are known, with
; MAIN = 1: from the store into CTRL on that starts it, up to the one that ends it. r8 = PERF
perfs:  LIT     PERF
        MOVR    r8, T
        LDRW3   r4, r8, 0
        CMPI2   r4, 1                   ; CTRL after a reset: RUN
        B       NE, perfx
        CALL    persum
        MOVI2   r4, 7                   ; MAIN, CLEAR, RUN
        MOVI2   r5, 99
        GOTO    perf0
        .align  32                      ; all in one line: no SKIP in between, which would count
perf0:  STRW3   r4, r8, 0               ; the first instruction that counts, and a store
perf1:  LDR3    r7, r8, 0               ; CTRL has no 64 bits: 0. The second one: 3 instructions, 100 times
        CMPI2   r7, 0
        NEXT2   r5, perf1
        MOVI2   r4, 0
        STRW3   r4, r8, 0               ; not this one
        LDR3    r4, r8, $58             ; INSTRS
        LIT     302
        CMPR    T, r4
        B       NE, perfx
        LDR3    r4, r8, $60             ; JUMPS: 99 times back
        CMPI2   r4, 99
        B       NE, perfx
        LDR3    r4, r8, $70             ; LOADS
        CMPI2   r4, 100
        B       NE, perfx
        LDR3    r4, r8, $78             ; STORES
        CMPI2   r4, 1
        B       NE, perfx
        LDR3    r4, r8, $20             ; LUWAIT: CMPI2 waits for each load
        LIT     100
        CMPR    T, r4
        B       NE, perfx
        CALL    persum
        MOVI2   r4, 3                   ; on they go, from 0
        STRW3   r4, r8, 0
        CMPI2   r28, 0
        RET
perfx:  GOTO    bad

; stops them; the sum of the six must be TICKS. r28 = 0: it is
persum: MOVI2   r4, 0
        STRW3   r4, r8, 0
        MOV2    r5, r8
        MOVI2   r7, 0
        MOVI2   r6, 5
persu1: LDR3    r4, r5, $10
        ADD2    r7, r4
        ADDI2   r5, 8
        NEXT2   r6, persu1
        LDR3    r4, r8, 8               ; TICKS
        CMP2    r4, r7
        B       NE, perfx
        CMPI2   r4, 0
        B       EQ, perfx
        MOVI2   r6, 14                  ; the others, only for the test bench, which has its own counts
        MOV2    r5, r8
persu2: LDR3    r4, r5, $40
        ADDI2   r5, 8
        NEXT2   r6, persu2
        GOTO    good

; the blitter: a copy of what was stored just before, to another place in the line; a large rectangle, and behind it more commands than the
; queue holds, so that exception 14 comes; its interrupt; and a frame with a line into the graphics on the screen. r8 = BLIT
blits:  LIT     BLIT
        MOVR    r8, T
        LDRW3   r4, r8, 0               ; ID
        CMPI2   r4, 1
        B       NE, blitx
        LIT     DRAWN                   ; 40 words, each its address
        MOVR    r5, T
        MOVI2   r4, 39
blit1:  STRW3   r5, r5, 0
        ADDI2   r5, 4
        NEXT2   r4, blit1
        LIT     DRAWN
        STRW3   T, r8, $30              ; SRC_BASE
        LIT     DRAWN + $1000
        STRW3   T, r8, $20              ; DST_BASE
        LIT     1024
        STRW3   T, r8, $34
        STRW3   T, r8, $24              ; the strides
        MOVI2   r4, 0
        STRW3   r4, r8, $38             ; SRC_XY
        MOVI2   r4, 3
        STRW3   r4, r8, $28             ; DST_XY: 3, 0
        LIT     $0001_0028
        STRW3   T, r8, $2C              ; SIZE: 40 x 1
        LIT     $21
        STRW3   T, r8, $70              ; COPY, 32 bits
        CALL    drawn
        LIT     DRAWN
        MOVR    r5, T
        LIT     DRAWN + $100C
        MOVR    r7, T
        MOVI2   r4, 39
blit2:  LDRW3   r6, r7, 0
        CMP2    r6, r5
        B       NE, blitx
        ADDI2   r5, 4
        ADDI2   r7, 4
        NEXT2   r4, blit2
        MOVI2   r25, 0
        LIT     DRAWN + $1_0000
        STRW3   T, r8, $20
        MOVI2   r4, 0
        STRW3   r4, r8, $28
        LIT     $1234_5678
        STRW3   T, r8, $40              ; COLOUR
        LIT     $0040_0100
        STRW3   T, r8, $2C              ; 256 x 64
        LIT     $20
        STRW3   T, r8, $70              ; FILL
        LIT     $0001_0001
        STRW3   T, r8, $2C              ; now 40 single pixels, from the last to the first: pixel n gets the colour n
        MOVI2   r4, 39
blit3:  STRW3   r4, r8, $28
        STRW3   r4, r8, $40
        LIT     $20
        STRW3   T, r8, $70
        NEXT2   r4, blit3
        MOVI2   r4, 1
        STRW3   r4, r8, $0C             ; CTRL: IE
        CALL    drawn
        CMPI2   r25, 0                  ; exception 14 came
        B       EQ, blitx
        LIT     DRAWN + $1_0000
        MOVR    r5, T
        MOVI2   r4, 0
blit4:  LDRW3   r6, r5, 0
        CMP2    r6, r4
        B       NE, blitx
        ADDI2   r5, 4
        INCR    r4
        CMPI2   r4, 40
        B       NE, blit4
        LDRW3   r6, r5, 0               ; the next one is the rectangle's
        LIT     $1234_5678
        CMPR    T, r6
        B       NE, blitx
        LDR3    r6, r22, 0              ; IRQ_FLAGS: number 7 asks
        LIT     $80
        ANDR    T, r6
        CMPI2   T, 0
        B       EQ, blitx
        LDRW3   T, r8, 4                ; STATUS: 16 free, IE, DONE
        MOVR    r6, T
        LIT     $1006
        CMPR    T, r6
        B       NE, blitx
        MOVI2   r4, 2
        STRW3   r4, r8, 8               ; ACK
        LDR3    r6, r22, 0
        LIT     $80
        ANDR    T, r6
        CMPI2   T, 0
        B       NE, blitx
        MOVI2   r4, 0
        STRW3   r4, r8, $0C
        LIT     PIXELS                  ; into the screen's graphics, 8 bits: a frame of 256 x 16 below, 2 pixels thick, and a line in it
        STRW3   T, r8, $20
        LIT     256
        STRW3   T, r8, $24
        LIT     $0030_0000
        STRW3   T, r8, $28
        LIT     $0010_0100
        STRW3   T, r8, $2C
        MOVI2   r4, 15
        STRW3   r4, r8, $40
        MOVI2   r4, 2
        STRW3   r4, r8, $54             ; THICK
        MOVI2   r4, 8
        STRW3   r4, r8, $70             ; FRAME
        LIT     $003C_0004
        STRW3   T, r8, $28
        LIT     $0033_00FB
        STRW3   T, r8, $50              ; XY2
        MOVI2   r4, 7
        STRW3   r4, r8, $70             ; LINE
        CALL    drawn
        LIT     PIXELS + 60 * 256 + 4   ; the line's first pixel, and the one below it, as it was: x XOR y
        MOVR    r5, T
        LDRB    r6, r5
        CMPI2   r6, 15
        B       NE, blitx
        LIT     PIXELS + 61 * 256 + 4
        MOVR    r5, T
        LDRB    r6, r5
        CMPI2   r6, 57
        B       NE, blitx
        LDRW3   T, r8, 4
        MOVI2   r9, 16                  ; no ERROR
        ANDR    T, r9
        CMPI2   T, 0
        B       NE, blitx
        GOTO    good
blitx:  GOTO    bad

; the picture decoder: test.jpg, 40 x 20 pixels in 4:2:0, into the DDR3, while the blitter fills a rectangle: they share a port (../ddr3/share.v).
; The pixels' sum must be that of ../picture/jpegmodel.c. r8 = BLIT, r7 = JPEG
jpegs:  LIT     BLIT
        MOVR    r8, T
        LIT     JPEG
        MOVR    r7, T
        MOVI2   r4, $21
        STRW3   r4, r7, 0               ; CTRL: ON, interrupt for HEAD
        LIT     photo                   ; the file goes in
        MOVR    r5, T
        LIT     JPEG + $1000
        MOVR    r9, T
        MOVI2   r6, 52                  ; 53 cells
jpeg1:  LDR     T, r5
        STR     T, r9
        ADDI2   r5, 8
        NEXT2   r6, jpeg1
        CALL    jpegi                   ; HEAD
        LDRW3   r4, r7, $0C             ; SIZE
        LIT     20 << 16 | 40
        CMPR    T, r4
        B       NE, jpegx
        LIT     DRAWN + $1_0000         ; the blitter: 256 x 64
        STRW3   T, r8, $20
        LIT     1024
        STRW3   T, r8, $24
        MOVI2   r4, 0
        STRW3   r4, r8, $28
        LIT     $0040_0100
        STRW3   T, r8, $2C
        LIT     $8765_4321
        STRW3   T, r8, $40
        LIT     $20
        STRW3   T, r8, $70              ; FILL
        LIT     DRAWN + $2_0000
        STRW3   T, r7, $20              ; BASE
        LIT     160
        STRW3   T, r7, $24              ; STRIDE
        MOVI2   r4, 2
        STRW3   r4, r7, $28             ; FORM: ARGB8888
        LIT     $49
        STRW3   T, r7, 0                ; ON, END, interrupt for DONE
        LIT     1 << 27
        STR3    T, r22, 0               ; the interrupt's flag: HEAD's is over
        MOVI2   r4, 1
        STRW3   r4, r7, $2C             ; GO
        CALL    jpegi                   ; DONE
        LDRW3   r4, r7, $14             ; ERROR
        CMPI2   r4, 0
        B       NE, jpegx
        LIT     DRAWN + $2_0000         ; the pixels
        MOVR    r5, T
        MOVI2   r3, 0
        LIT     799
        MOVR    r6, T
jpeg2:  LDRW3   T, r5, 0
        ADDR    T, r3
        ROLI    7
        MOVR    r3, T
        ADDI2   r5, 4
        NEXT2   r6, jpeg2
        LIT     $DC35_A099_425B_45FE
        CMPR    T, r3
        B       NE, jpegx
        CALL    drawn                   ; the blitter's
        LIT     DRAWN + $1_0000
        MOVR    r5, T
        LIT     $8765_4321_8765_4321
        MOVR    r3, T
        LIT     8191
        MOVR    r6, T
jpeg3:  LDR     T, r5
        CMPR    T, r3
        B       NE, jpegx
        ADDI2   r5, 8
        NEXT2   r6, jpeg3
        MOVI2   r4, 0
        STRW3   r4, r7, 0               ; off
        LIT     1 << 27
        STR3    T, r22, 0
        CALL    asks4
        CMPI2   r4, 0
        B       NE, jpegx
        GOTO    good
jpegx:  MOVI2   r4, 0
        STRW3   r4, r7, 0
        GOTO    bad

jpegi:  LIT     1_000_000               ; until interrupt 27 asks
        MOVR    r6, T
jpegi1: CALL    asks4
        LIT     1 << 27
        ANDR    T, r4
        CMPI2   T, 0
        B       NE, jpegi2
        NEXT2   r6, jpegi1
jpegi2: RET
        .align  8
photo:
        .incbin "test.jpg"
        .align  8

drawn:  LIT     1_000_000               ; until BUSY is 0
        MOVR    r6, T
drawn1: LDRW3   T, r8, 4
        MOVI2   r9, 1
        ANDR    T, r9
        CMPI2   T, 0
        B       EQ, drawn2
        NEXT2   r6, drawn1
drawn2: RET

copy:   MOVI2   r4, 0                   ; 0 .. the end of the program to COPY
        LIT     COPY
        MOVR    r5, T
        LIT     (end + 7) // 8 - 1
        MOVR    r6, T
copy1:  LDR     r7, r4
        STR     r7, r5
        INCWR   r4
        INCWR   r5
        NEXT2   r6, copy1
        RET

again:  MOVR    r10, T                  ; the test at T, but its copy in the DDR3
        LIT     COPY
        MOVR    r11, T
        ADD2    r10, r11
        MOVR    T, r10
        PUSH
        EXEC
        ADD2    r12, r28
        RET

; ---------------------------------------------------------------- SPI and the microSD card
spwait: LDRW3   T, r3, $10              ; until the bytes are out: BUSY of the bus at r3
        LSRI    3
        B       CS, spwait
        RET

; T = the bus, r7 = its bit in IRQ_FLAGS. 3 bytes to device 5; whatever is there gets only $FF
spibus: MOVR    r3, T
        MOVI2   r4, 13                  ; CS, DEV 5
        STRW3   r4, r3, $14
        CALL    spwait
        MOVI2   r4, 3
        STRW3   r4, r3, $1C             ; READ 3 bytes
        MOVI2   r4, 2
        STRW3   r4, r3, $20             ; DONEIE
        CALL    spwait
        LDRW3   r4, r3, $10             ; STATUS: RXA, DONE, 3 bytes
        LIT     $309
        CMPR    T, r4
        B       NE, spbad
        CALL    asks4                    ; its interrupt, and no other
        MOVR    T, r7
        CMPR    T, r4
        B       NE, spbad
        MOVI2   r4, 8
        STRW3   r4, r3, $10             ; DONE away
        CALL    asks4
        CMPI2   r4, 0
        B       NE, spbad
        MOVI2   r5, 2
spbus1: LDRW3   r4, r3, 0               ; 3 bytes, then none
        MOVR    T, r4
        LSRI    8
        CMPI2   T, 1
        B       NE, spbad
        NEXT2   r5, spbus1
        LDRW3   r4, r3, 0
        CMPI2   r4, 0
        B       NE, spbad
        MOVI2   r4, 0
        STRW3   r4, r3, $20
        STRW3   r4, r3, $14
        GOTO    good
spbad:  MOVI2   r4, 0
        STRW3   r4, r3, $20
        CALL    spwait
        STRW3   r4, r3, $14
        GOTO    bad

; UART1 to 8: each sends its digit once at 115,200 baud, and its interrupt must come and go. If a wire goes from its TX to its RX, the digit comes
; back and is shown; - nothing came, ? something else. That is no failure. r8 = the port, r7 = its bit in IRQ_FLAGS, r6 = its digit
uarts:  LIT     UART0 + $1000
        MOVR    r8, T
        LIT     1 << 15
        MOVR    r7, T
        MOVI2   r6, '1'
uarts1: MOVI2   r4, 2                   ; TXIE: the FIFO is empty
        STRW3   r4, r8, 12
        CALL    asks4
        CMPR    T, r7
        B       NE, uarts9
        STRW3   r6, r8, 0
        MOVI2   r4, 0
        STRW3   r4, r8, 12
        CALL    asks4
        CMPI2   r4, 0
        B       NE, uarts9
uarts2: LDRW3   T, r8, 4
        LSRI    3                       ; C = TXE
        B       CC, uarts2
        MOVI2   r4, 50
uarts3: NEXT2   r4, uarts3
        LDRW3   r4, r8, 0
        MOVI2   r2, '-'
        CMPI2   r4, 0
        B       EQ, uarts4
        MOVI2   r2, '?'
        LIT     256                     ; VALID
        ORR     T, r6
        CMPR    T, r4
        B       NE, uarts4
        MOV2    r2, r6
uarts4: CALL    putc
        LIT     $1000
        ADDR    T, r8
        MOVR    r8, T
        MOVR    T, r7
        LSLI    1
        MOVR    r7, T
        INCR    r6
        CMPI2   r6, '9'
        B       NE, uarts1
        MOVI2   r2, ' '
        CALL    putc
        GOTO    good
uarts9: MOVI2   r4, 0
        STRW3   r4, r8, 12
        GOTO    bad

; r4 or r6 = who asks, but not the interrupt inputs
asks4:  LDR3    r4, r22, 0
        LIT     INSIDE
        ANDR    T, r4
        MOVR    r4, T
        RET
asks6:  LDR3    r6, r22, 0
        LIT     INSIDE
        ANDR    T, r6
        MOVR    r6, T
        RET

; the interrupt inputs: PINS is shown, 0003FFFF if nothing is connected. INVERT must turn what the interrupt controller sees,
; and by edge it must keep each input that INVERT makes rise. r7 = PINS, r8 = the device, r9 = all 18
xints:  LIT     XINTS
        MOVR    r8, T
        LIT     $3_FFFF
        MOVR    r9, T
        LDRW3   r7, r8, 0
        MOV2    r3, r7
        CALL    hex8
        MOVI2   r2, ' '
        CALL    putc
        STRW3   r9, r8, 8               ; INVERT: they ask when high
        CALL    xflags
        CMPR    T, r7
        B       NE, xints9
        MOVI2   r4, 0
        STRW3   r4, r8, 8               ; and when low
        CALL    xflags
        XORR    T, r7
        CMPR    T, r9
        B       NE, xints9
        LIT     $3_FFFF << 32
        STR3    T, r22, $10             ; IRQ_EDGE
        STR3    T, r22, 0               ; none so far
        CALL    xflags
        CMPI2   T, 0
        B       NE, xints9
        STRW3   r9, r8, 8               ; those that are high rise now
        CALL    xflags
        CMPR    T, r7
        B       NE, xints9
        STRW3   r4, r8, 8               ; and now the others: all are kept
        CALL    xflags
        CMPR    T, r9
        B       NE, xints9
        LIT     $3_FFFF << 32
        STR3    T, r22, 0
        CALL    xflags
        CMPI2   T, 0
        B       NE, xints9
        STRW3   r9, r8, 4               ; FILTER keeps what is written
        LDRW3   r5, r8, 4
        STRW3   r4, r8, 4
        MOVR    T, r5
        CMPR    T, r9
        B       NE, xints9
        LIT     0
        STR3    T, r22, $10
        GOTO    good
xints9: LIT     0
        STRW3   T, r8, 8
        STRW3   T, r8, 4
        STR3    T, r22, $10
        GOTO    bad
xflags: LDR3    r5, r22, 0              ; T = the inputs' bits of IRQ_FLAGS
        MOVR    T, r5
        LSRI    32
        ANDR    T, r9
        RET

; T = an I2C bus, r7 = its bit in IRQ_FLAGS. Who is there? Each address from 8 to 77 (hex) is called once at 400 kHz, and those
; that answer are shown. Nothing is written into a device. Not one is no failure, but each call must end and leave the bus free.
scan:   MOVR    r8, T
        LDRW3   T, r8, $10              ; DIV for 100 kHz after the reset: a quarter of it
        LSRI    2
        ADDI2   T, 1
        STRW3   T, r8, $10
        MOVI2   r4, 2                   ; DONEIE
        STRW3   r4, r8, 12
        MOVI2   r6, 8
scan1:  MOVR    T, r6
        LSLI    1
        MOVR    r4, T
        LIT     $1300                   ; START, XFER, STOP
        ORR     T, r4
        STRW3   T, r8, 0
scan2:  CALL    asks4
        CMPI2   r4, 0
        B       EQ, scan2
        MOVR    T, r7                   ; its interrupt, and no other
        CMPR    T, r4
        B       NE, scan8
        LDRW3   r4, r8, 8
        LIT     $38
        STRW3   T, r8, 8
        LIT     $F4                     ; SDA, SCL, DONE, TIMEOUT, BUSY
        ANDR    T, r4
        MOVR    r5, T
        LIT     $E0
        CMPR    T, r5
        B       NE, scan8
        LIT     8                       ; NAK
        ANDR    T, r4
        CMPI2   T, 0
        B       NE, scan3
        MOVR    T, r6
        CALL    twohex
        MOVI2   r2, ' '
        CALL    putc
scan3:  INCR    r6
        LIT     $78
        CMPR    T, r6
        B       NE, scan1
        MOVI2   r4, 0
        STRW3   r4, r8, 12
        GOTO    good
scan8:  LIT     $100                    ; CLEAR, DONEIE off
        STRW3   T, r8, 12
        GOTO    bad

; a byte to the card and one back: r5
sdbyte: LIT     255
        STRW3   T, r3, 0
sdbyt1: LDRW3   r5, r3, 0
        CMPI2   r5, 0
        B       EQ, sdbyt1
        LIT     255
        ANDR    T, r5
        MOVR    r5, T
        RET

; a command: 8 bytes in T, the first in bits 7..0. r5 = the card's answer R1, or 255
sdcmd:  STR3    T, r3, 8
        CALL    spwait
        LDR3    r5, r3, 8               ; one byte came in for each
        MOVI2   r6, 9
sdcmd1: CALL    sdbyte
        LIT     $80
        ANDR    T, r5
        CMPI2   T, 0
        B       EQ, sdcmd2
        NEXT2   r6, sdcmd1
sdcmd2: RET

card:   LIT     SDCARD
        MOVR    r3, T
        LIT     $40                     ; RXOFF, no chip select: 80 clocks for the card to wake up
        STRW3   T, r3, $14
        CALL    spwait
        MOVI2   r4, 10
        STRW3   r4, r3, $1C
        CALL    spwait
        MOVI2   r4, 8                   ; the chip select
        STRW3   r4, r3, $14
        CALL    spwait
        MOVI2   r7, 9
card1:  LIT     $FF95_0000_0000_40FF    ; CMD0: idle, SPI mode
        CALL    sdcmd
        CMPI2   r5, 1
        B       EQ, card2
        NEXT2   r7, card1
        LIT     255
        CMPR    T, r5
        B       NE, cardbad
        CALL    cardend1
        MOVI2   r28, 2                  ; no answer: no card
        RET
card2:  LIT     $FF87_AA01_0000_48FF    ; CMD8: 3.3 V
        CALL    sdcmd
        CMPI2   r5, 1
        B       NE, cardbad
        CALL    sdbyte
        CALL    sdbyte
        CALL    sdbyte
        CALL    sdbyte
        LIT     $AA
        CMPR    T, r5
        B       NE, cardbad
        LIT     2000                    ; CMD55, ACMD41 until it is ready: 1 s or so
        MOVR    r7, T
card3:  LIT     $FF01_0000_0000_77FF
        CALL    sdcmd
        LIT     $FF01_0000_0040_69FF
        CALL    sdcmd
        CMPI2   r5, 0
        B       EQ, card4
        NEXT2   r7, card3
        GOTO    cardbad
card4:  CALL    spwait
        MOVI2   r4, 0
        STRW3   r4, r3, $18             ; 25 MHz
        LIT     $FF01_0000_0000_51FF    ; CMD17: read block 0
        CALL    sdcmd
        CMPI2   r5, 0
        B       NE, cardbad
        LIT     300_000                 ; its start byte: 100 ms at most
        MOVR    r7, T
card5:  CALL    sdbyte
        LIT     $FE
        CMPR    T, r5
        B       EQ, card6
        NEXT2   r7, card5
        GOTO    cardbad
card6:  LIT     514
        STRW3   T, r3, $1C              ; READ: the block and its CRC
        LIT     RAM
        MOVR    r4, T
        MOVI2   r6, 31                  ; 64 cells, two at a time
card7:  LDRW3   T, r3, $10
        LSRI    5
        B       CC, card7
        LDR3    r5, r3, 8
        STR     r5, r4
        INCWR   r4
card8:  LDRW3   T, r3, $10
        LSRI    5
        B       CC, card8
        LDR3    r5, r3, 8
        STR     r5, r4
        INCWR   r4
        NEXT2   r6, card7
        CALL    spwait
        LIT     RAM                     ; the CRC: x^16 + x^12 + x^5 + 1, in the top bits of r8
        MOVR    r4, T
        MOVI2   r8, 0
        LIT     511
        MOVR    r6, T
card9:  LDRB    T, r4
        INCR    r4
        LSLI    56
        XORR    T, r8
        MOVI2   r7, 7
cardA:  LSLI    1
        B       CC, cardB
        MOVR    r8, T
        LIT     $1021 << 48
        XORR    T, r8
cardB:  NEXT2   r7, cardA
        MOVR    r8, T
        NEXT2   r6, card9
        LDRW3   r5, r3, 0               ; as the card has it
        LDRW3   r6, r3, 0
        LIT     255
        ANDR    T, r5
        LSLI    8
        MOVR    r5, T
        LIT     255
        ANDR    T, r6
        ORR     T, r5
        LSLI    48
        CMPR    T, r8
        B       NE, cardbad
        CALL    cardend1
        GOTO    good
cardbad:
        CALL    cardend1
        GOTO    bad
cardend1:                               ; the chip select off, and 8 clocks more
        CALL    spwait
        LIT     $40
        STRW3   T, r3, $14
        CALL    spwait
        LIT     255
        STRW3   T, r3, 0
        RET

; the SPI flash: only its number is read, and shown: the maker, the kind, the size (17: 8 MB, 18: 16 MB)
flash:  LIT     FLASH
        MOVR    r3, T
        MOVI2   r7, 0
        LIT     $AB                     ; first wake it up
        MOVI2   r4, $48
        STRW3   r4, r3, $14
        STRW3   T, r3, 0
        CALL    spwait
        MOVI2   r4, 0
        STRW3   r4, r3, $14
        LIT     5000                    ; 100 us
        MOVR    r6, T
flash1: NEXT2   r6, flash1
        CALL    spwait
        MOVI2   r4, $48
        STRW3   r4, r3, $14
        LIT     $9F
        STRW3   T, r3, 0
        CALL    spwait
        MOVI2   r4, 8
        STRW3   r4, r3, $14
        MOVI2   r6, 2
flash2: CALL    sdbyte
        MOVR    T, r7
        LSLI    8
        ORR     T, r5
        MOVR    r7, T
        NEXT2   r6, flash2
        CALL    spwait
        MOVI2   r4, 0
        STRW3   r4, r3, $14
        MOV2    r3, r7
        CALL    hex8
        MOVI2   r2, ' '
        CALL    putc
        CMPI2   r7, 0                   ; nothing there: all zeros or all ones
        B       EQ, flash3
        LIT     $FF_FFFF
        CMPR    T, r7
        B       EQ, flash3
        GOTO    good
flash3: GOTO    bad

; the keyboard: its registers. STATUS is shown: 0000FF00 if no module is there or it has not said anything
keys:   LIT     KEYBD
        MOVR    r6, T
        LDRW3   r3, r6, $10
        CALL    hex8
        MOVI2   r2, ' '
        CALL    putc
        MOVI2   r7, 5
keys1:  STRW3   r7, r6, $18             ; LEDS and CTRL (KIE and MIE; E is 0) keep what is written
        STRW3   r7, r6, $14
        LDRW3   r3, r6, $18
        MOVR    T, r3
        CMPR    T, r7
        B       NE, keys9
        LDRW3   r3, r6, $14
        MOVR    T, r3
        CMPR    T, r7
        B       NE, keys9
        CMPI2   r7, 0
        B       EQ, keys8
        MOVI2   r7, 0
        GOTO    keys1
keys8:  GOTO    good
keys9:  GOTO    bad

; ---------------------------------------------------------------- the texts
t_hello:  .ascii "\r\nflo64, built ", 0
t_clock:  .ascii ", clock ", 0
t_crlf:   .ascii "\r\n", 0
t_ok:     .ascii "ok\r\n", 0
t_failed: .ascii "FAILED\r\n", 0
t_good:   .ascii "all good. What you type comes back:\r\n", 0
t_bad:    .ascii "SOMETHING IS WRONG. What you type comes back:\r\n", 0
t_keys:   .ascii "keys  ", 0
t_mouse:  .ascii "mouse ", 0
t_unexp:  .ascii "\r\nunexpected exception ", 0
t_at:     .ascii " at ", 0
n_arith:  .ascii "arithmetic, shifts ........ ", 0
n_mul:    .ascii "64 x 64 = 128 bits ........ ", 0
n_divide: .ascii "whole divisions ........... ", 0
n_float:  .ascii "floating point ............ ", 0
n_stack:  .ascii "100 cells on the stack .... ", 0
n_calls:  .ascii "60 calls deep ............. ", 0
n_ram:    .ascii "1 KB of the boot RAM ...... ", 0
n_bytes:  .ascii "bytes, halves, words ...... ", 0
n_code:   .ascii "code that is written ...... ", 0
n_exc:    .ascii "exceptions 1 and 2 ........ ", 0
n_full:   .ascii "a full UART: exception 7 .. ", 0
n_irqs:   .ascii "interrupts, one in another  ", 0
n_sends:  .ascii "a line sent by interrupts . ", 0
n_timers: .ascii "four timers ............... ", 0
n_spi:    .ascii "SPI bus 0 ................. ", 0
n_spi1:   .ascii "SPI bus 1 ................. ", 0
n_i2c0:   .ascii "I2C bus 0: ", 0
n_i2c1:   .ascii "I2C bus 1: ", 0
n_uarts:  .ascii "UART1 to UART8 ", 0
n_xint:   .ascii "the interrupt inputs: ", 0
n_card:   .ascii "the SD card, one block .... ", 0
t_nomod:  .ascii "no module\r\n", 0
n_eth:    .ascii "Ethernet: ", 0
t_none:   .ascii "no card\r\n", 0
n_flash:  .ascii "the SPI flash: ", 0
n_keys:   .ascii "the keyboard: ", 0
n_ready:  .ascii "the DDR3 is ready ......... ", 0
n_lines:  .ascii "the DDR3's address lines .. ", 0
n_cells:  .ascii "48 KB of the DDR3 ......... ", 0
n_wt:     .ascii "the write-through region .. ", 0
n_video:  .ascii "the video unit: a screen .. ", 0
n_jpeg:   .ascii "a JPEG of 40 x 20 ......... ", 0
n_mp3:    .ascii "an MP3 of 170 bytes ....... ", 0
n_sound:  .ascii "the sound, then a tone .... ", 0
n_perf:   .ascii "the performance counters ... ", 0
n_blit:   .ascii "the blitter ............... ", 0
t_screen: .ascii "flo64: text, graphics, sprites, copper", 0
n_dcode:  .ascii "code written in the DDR3 .. ", 0
n_again:  .ascii "tests run from the DDR3 ... ", 0
end:
