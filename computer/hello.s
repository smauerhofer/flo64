; hello.s: the smallest program for the boot loader, until the FORTH kernel is there (boot.md). It lies in the DDR3 where the
; kernel will, looks at what the loader left it, says hello, and sends back what is typed.
;   make hello      build/hello.img
;
; r30 = UART0    r27 = the last exception 3's address

UART0   = $7001_0000
BASE    = $0001_0000            ; where it is loaded

        .org    BASE                    ; the vector table: VEC is here after the boot
        GOTO    start
        .rept   2
        .org    BASE + 8 + 8 * #
        LIT     # + 1
        GOTO    unexpected
        .endr
        .org    BASE + 24                 ; a store into the boot RAM
        GOTO    exc3
        .rept   252
        .org    BASE + 32 + 8 * #
        LIT     # + 4
        GOTO    unexpected
        .endr

        .org    BASE + $800
exc3:   MOV2    r27, EADDR
        ADDI2   R, 3                    ; behind STR
        RTI
unexpected:
        MOVR    r8, T
        LIT     UART0
        MOVR    r30, T
        LIT     t_unexp
        CALL    puts
        MOV2    r3, r8
        CALL    hex8
stop:   GOTO    stop

start:  MOV2    r11, r1                 ; where from, and the size
        MOV2    r12, r2
        LIT     UART0
        MOVR    r30, T
        LIT     t_hello
        CALL    puts
        MOV2    r3, r11
        CALL    hex8
        LIT     t_size
        CALL    puts
        MOV2    r3, r12
        CALL    hex8
        LIT     t_stacks
        CALL    puts
        MOV2    r3, PSP
        CALL    hex8
        MOVI2   r2, ' '
        CALL    putc
        MOV2    r3, RSP
        CALL    hex8
        LIT     t_lock                  ; the boot RAM must be read-only
        CALL    puts
        MOVI2   r27, 0
        LIT     $1230
        MOVR    r4, T
        LDR     r5, r4
        MOVI2   r6, 77
        STR     r6, r4                  ; exception 3
        LDR     r7, r4
        CMPR    T, r27
        B       NE, bad
        CMP2    r7, r5
        B       NE, bad
        LIT     t_ok
        GOTO    say
bad:    LIT     t_failed
say:    CALL    puts

echo:   LDRW3   T, r30, 0
        MOVR    r2, T
        LSRI    9                       ; C = VALID
        B       CC, echo
        CALL    putc
        LIT     255
        ANDR    T, r2
        CMPI2   T, 13
        B       NE, echo
        MOVI2   r2, 10
        CALL    putc
        GOTO    echo

putc:   LDRW3   T, r30, 4
        LSRI    2
        B       CS, putc
        STRW3   r2, r30, 0
        RET
puts:   MOVR    r0, T
puts1:  LDRB    r2, r0
        CMPI2   r2, 0
        B       EQ, puts2
        CALL    putc
        INCR    r0
        GOTO    puts1
puts2:  RET
hex8:   MOVI2   r4, 7
        MOVI2   r5, 15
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

t_hello:  .ascii "\r\nhello from the DDR3. From place ", 0
t_size:   .ascii ", bytes ", 0
t_stacks: .ascii ", stacks ", 0
t_lock:   .ascii "\r\nthe boot RAM is read-only ", 0
t_ok:     .ascii "ok\r\ntype: ", 0
t_failed: .ascii "FAILED\r\ntype: ", 0
t_unexp:  .ascii "\r\nhello: unexpected exception ", 0
