; test.s: the first program in the boot RAM. It says hello on UART0, tests the processor, the boot RAM and
; the DDR3 with its caches, runs its tests again out of the DDR3, and then sends back what it receives. computer.md, "The test program".
;
; r30 = UART0    r29 = how many tests failed    r28 = a test's answer: 0 is good
; r27, r26 = what the exceptions' handlers leave    r0 .. r9: for everyone    r10 .. r12: the DDR3's tests
; r20 .. r25: the interrupts' handlers. key_int, at the very end, takes r1 .. r7, too

BOARD   = $7000_0000
UART0   = $7001_0000
MEMORY  = $7000_3000            ; the memory's registers
RAM     = $8000                 ; the memory test: RAM .. RAM_END - 1
RAM_END = $F000
PSTACK  = $F7F8                 ; the stacks' first cells
RSTACK  = $FFF8
IPSTACK = $F3F8                 ; the interrupts' stacks
IRSTACK = $FBF8
IRQC    = $7000_1000            ; the interrupt controller
TIMER   = $7000_2000            ; the timers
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
        .rept   11
        .org    8 * (# + 8)
        LIT     # + 8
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
n_ram:    .ascii "28 KB of the boot RAM ..... ", 0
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
t_none:   .ascii "no card\r\n", 0
n_flash:  .ascii "the SPI flash: ", 0
n_keys:   .ascii "the keyboard: ", 0
n_ready:  .ascii "the DDR3 is ready ......... ", 0
n_lines:  .ascii "the DDR3's address lines .. ", 0
n_cells:  .ascii "48 KB of the DDR3 ......... ", 0
n_wt:     .ascii "the write-through region .. ", 0
n_dcode:  .ascii "code written in the DDR3 .. ", 0
n_again:  .ascii "tests run from the DDR3 ... ", 0
end:
