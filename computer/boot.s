; boot.s: the boot loader, in the boot RAM. It loads an image (image.py, boot.md) into the DDR3 and starts it: from the
; microSD card, from block 8 on, or else from the SPI flash, or else from the serial port. S2 held at the reset: the
; serial port at once.
; All it says goes to UART0 (115,200 baud). What fails goes on with the next place; the serial port asks again.
;
; The handover (boot.md): VEC = load, PC = entry, r1 = where from (1 the flash, 2 the card, 3 the serial port), r2 = size,
; interrupts off, PSP and RSP in the DDR3 (STACKS), the boot RAM read-only. All else is free to use.
;
; The whole program:  r30 = UART0  r29 = the SPI registers of the card or the flash  r28 = ticks of a second  r21 = the timers (TICKS)
;   r27 = where from  r26 = load  r25 = size  r24 = entry  r23 = sum
;   r22 = the next block of the card or the flash  r19 = how much of BUF is taken  r20 = 0, or 9: the card counts bytes
; The routines use r0 .. r13 and T; r1 = their answer: 0 is good, else a text that says why not.
; A reset does not load this RAM again, so nothing here may count on a value in it: there are no variables but BUF.

BOARD   = $7000_0000
TIMER   = $7000_2000
MEMORY  = $7000_3000
SDCARD  = $7000_7000
FLASH   = $7000_D000
UART0   = $7001_0000
MAGIC   = $676D_6934_366F_6C66  ; "flo64img"; MAGIC, PRIME, LOW and STACKS are in image.py too
PRIME   = $9E37_79B9_7F4A_7C15
FIRST   = 8                     ; the card's block where the image begins
FLBASE  = $60_0000              ; the flash's byte where the image begins; the bitstream ends near $4B_5400
FLEND   = $100_0000             ; the end of a flash of 16 MB, and of READ's 24-bit addresses
BUF     = $E000                 ; a block of the card or the flash
PSTACK  = $F7F8                 ; the loader's stacks: their first cells
RSTACK  = $FFF8
LOW     = $0001_0000            ; an image lies from here
STACKS  = $3BFF_0000            ; to here; then the stacks it is started with, 32 KB each, up to the write-through region

; ---------------------------------------------------------------- the vector table: nothing but the reset should come
        .org    0
        GOTO    start
        .rept   255
        .org    8 * (# + 1)
        LIT     # + 1
        GOTO    unexpected
        .endr

        .org    $800
unexpected:                     ; T = its number, R = where. Says so and stops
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

; ---------------------------------------------------------------- 1. the start
start:  LIT     PSTACK
        MOVR    PSP, T
        LIT     RSTACK
        MOVR    RSP, T
        LIT     UART0
        MOVR    r30, T
        LIT     SDCARD
        MOVR    r29, T
        LIT     TIMER
        MOVR    r21, T
        LIT     BOARD
        MOVR    r7, T
        LDRW3   r28, r7, 4              ; CLK_HZ
        LIT     t_hello
        CALL    puts
        LDRW3   r3, r7, 0               ; VERSION
        CALL    hex8
        CALL    crlf

        MOV2    r1, r28                 ; the DDR3: ready within 2 seconds, or it is broken
        ADD2    r1, r28
        CALL    alarm
        LIT     MEMORY
        MOVR    r4, T
ready:  LDRW3   T, r4, 0
        LSRI    1                       ; C = bit 0
        B       CS, ready1
        CALL    late
        B       CC, ready
        LIT     t_ddr3
        CALL    puts
        GOTO    stop
ready1: MOVI2   r5, 2                   ; no error so far
        STRW3   r5, r4, 0

        LDRW3   T, r7, 8                ; BUTTONS: S2 passes over the card
        LSRI    2
        B       CC, card
        LIT     t_s2
        CALL    puts
        GOTO    serial

; ---------------------------------------------------------------- 2. the card
card:   MOVI2   r27, 2
        LIT     t_card
        CALL    puts
        CALL    sdinit
        CMPI2   r1, 0
        B       NE, card1
        MOVI2   r22, FIRST
        CALL    blocks
        CMPI2   r1, 0
        B       EQ, go
card1:  MOVR    T, r1                   ; why not
        CALL    puts
        CALL    sdend

; ---------------------------------------------------------------- 3. the flash
        MOVI2   r27, 1
        LIT     FLASH
        MOVR    r29, T
        LIT     t_flash
        CALL    puts
        CALL    flinit
        CMPI2   r1, 0
        B       NE, flash1
        MOVI2   r22, 0
        CALL    blocks
        CMPI2   r1, 0
        B       EQ, go
flash1: MOVR    T, r1                   ; why not
        CALL    puts
        CALL    sdend

; ---------------------------------------------------------------- 4. the serial port, for ever
serial: MOVI2   r27, 3
        LIT     t_serial
        CALL    puts
        MOVI2   r5, 0                   ; the last 8 bytes, until they are MAGIC
        LIT     MAGIC
        MOVR    r6, T
serial1:
        LDRW3   T, r30, 0
        MOVR    r4, T
        LSRI    9                       ; C = VALID
        B       CC, serial1
        MOVR    T, r5
        LSRI    8
        MOVR    r5, T
        MOVR    T, r4
        LSLI    56
        ORR     r5, T
        CMP2    r5, r6
        B       NE, serial1
        CALL    load
        CMPI2   r1, 0
        B       EQ, go
        MOV2    r13, r1
drain:  MOVR    T, r28                  ; what still comes in: until it is quiet for 1/4 second
        LSRI    2
        MOVR    r1, T
        CALL    alarm
drain1: LDRW3   T, r30, 0
        LSRI    9
        B       CS, drain
        CALL    late
        B       CC, drain1
        LIT     t_port
        CALL    puts
        MOVR    T, r13
        CALL    puts
        GOTO    serial

; ---------------------------------------------------------------- 5. start it
go:     LIT     t_start                 ; "ok, start at "
        CALL    puts
        MOV2    r3, r24
        CALL    hex8
        CALL    crlf
        CALL    sdend
go1:    LDRW3   T, r30, 4               ; until UART0 has sent all: TXE
        LSRI    3
        B       CC, go1
        LIT     STACKS + $7FF8          ; the stacks into the DDR3, then the lock: that waits until the old
        MOVR    PSP, T                  ; stacks' lines are written back
        LIT     STACKS + $FFF8
        MOVR    RSP, T
        LIT     MEMORY
        MOVR    r4, T
        MOVI2   r5, 1
        STRW3   r5, r4, $0C             ; BOOT_LOCK
        MOVR    T, r26
        MOVR    VEC, T
        MOV2    r1, r27
        MOV2    r2, r25
        MOVR    T, r24
        MOVR    PC, T

; ---------------------------------------------------------------- the image from block r22 on
blocks: LIT     512                     ; nothing in BUF
        MOVR    r19, T
        CALL    get                     ; the first cell
        CMPI2   r1, 0
        B       NE, load9
        LIT     t_none
        MOVR    r1, T
        LIT     MAGIC
        CMPR    T, r5
        B       NE, load9

; ---------------------------------------------------------------- the image, behind its MAGIC
load:   MOVI2   r10, 0
        LIT     MAGIC                   ; r7: the header's 8 cells added up
        MOVR    r7, T
        CALL    getsum
        MOV2    r26, r5                 ; load
        CALL    getsum
        MOV2    r25, r5                 ; size
        CALL    getsum
        MOV2    r24, r5                 ; entry
        CALL    getsum
        MOV2    r23, r5                 ; sum
        CALL    getsum
        CALL    getsum
        CALL    getsum                  ; what makes the sum 0
        MOV2    r1, r10
        CMPI2   r1, 0
        B       NE, load9
        LIT     t_header
        MOVR    r1, T
        CMPI2   r7, 0
        B       NE, load9
        LIT     $7FF                    ; load: 2 KB aligned, as VEC; LOW <= load < STACKS
        ANDR    T, r26
        CMPI2   T, 0
        B       NE, load9
        LIT     LOW
        MOVR    r4, T
        CMP2    r26, r4
        B       LO, load9
        LIT     STACKS
        MOVR    r4, T
        CMP2    r26, r4
        B       HS, load9
        SUB2    r4, r26                 ; size: whole cells, not 0, not more than there is room
        CMP2    r25, r4
        B       HI, load9
        CMPI2   r27, 1                  ; the flash is smaller than the DDR3
        B       NE, load0
        LIT     FLEND - FLBASE - 64
        CMPR    T, r25
        B       LO, load9
load0:  CMPI2   r25, 0
        B       EQ, load9
        MOVI2   r5, 7
        AND2    r5, r25
        B       NE, load9
        SUB3    r4, r24, r26            ; entry: in the image
        CMP2    r4, r25
        B       HS, load9

        CMPI2   r27, 3                  ; from the serial port nothing is said until all is in: the board's
        B       EQ, load1               ; USB bridge (BL616) loses bytes that go both ways, flo32 found
        CALL    loading
load1:  MOV2    r11, r26                ; where the next cell goes
        MOVR    T, r25
        LSRI    3
        ADDI2   T, -1
        MOVR    r12, T
load2:  CALL    get
        CMPI2   r1, 0
        B       NE, load9
        STR     r5, r11
        INCWR   r11
        CMPI2   r27, 3
        B       EQ, load3
        LIT     $FFFF                   ; a dot for each 64 KB
        ANDR    T, r11
        CMPI2   T, 0
        B       NE, load3
        MOVI2   r2, '.'
        CALL    putc
load3:  NEXT2   r12, load2
        CMPI2   r27, 3
        B       NE, load4
        CALL    loading

load4:  MOV2    r11, r26                ; the sum, of what is in the memory now
        MOVR    T, r25
        LSRI    3
        ADDI2   T, -1
        MOVR    r12, T
        MOVI2   r8, 0
        LIT     PRIME
        MOVR    r10, T
load5:  LDR     T, r11                  ; sum = (sum xor cell) * PRIME
        INCWR   r11
        XORR    T, r8
        MOVR    S, T
        MOVR    T, r10
        MUL
        MOVR    r8, T
        NEXT2   r12, load5
        LIT     t_mem                   ; an error of the DDR3 on the way?
        MOVR    r1, T
        LIT     MEMORY
        MOVR    r4, T
        LDRW3   T, r4, 0
        LSRI    2
        B       CS, load9
        LIT     t_sum
        MOVR    r1, T
        CMP2    r8, r23
        B       NE, load9
        MOVI2   r1, 0
load9:  RET

getsum: CALL    get                     ; a cell of the header; r10 = why not, if one did not come
        ADD2    r7, r5
        CMPI2   r1, 0
        B       EQ, getsum9
        MOV2    r10, r1
getsum9:
        RET

loading:                                ; "loading <size> bytes to <load> "
        LIT     t_load
        CALL    puts
        MOV2    r3, r25
        CALL    hex8
        LIT     t_to
        CALL    puts
        MOV2    r3, r26
        CALL    hex8
        MOVI2   r2, ' '
        GOTO    putc

; ---------------------------------------------------------------- the next cell of the image: r5
get:    CMPI2   r27, 3
        B       EQ, serget
        MOVR    T, r19
        LSRI    9                       ; 512: BUF is used up
        CMPI2   T, 0
        B       EQ, get1
        CALL    sdblock
        CMPI2   r1, 0
        B       NE, get9
        INCR    r22
        MOVI2   r19, 0
get1:   LIT     BUF
        ADDR    T, r19
        MOVR    r4, T
        LDR     r5, r4
        ADDI2   r19, 8
        MOVI2   r1, 0
get9:   RET

serget: MOV2    r1, r28                 ; 8 bytes, the lowest first, all within a second
        CALL    alarm
        MOVI2   r6, 7
serget1:
        LDRW3   T, r30, 0
        MOVR    r4, T
        LSRI    9
        B       CS, serget2
        CALL    late
        B       CC, serget1
        LIT     t_stops
        MOVR    r1, T
        RET
serget2:
        MOVR    T, r5
        LSRI    8
        MOVR    r5, T
        MOVR    T, r4
        LSLI    56
        ORR     r5, T
        NEXT2   r6, serget1
        MOVI2   r1, 0
        RET

; ---------------------------------------------------------------- time: alarm sets it to r1 ticks from now; late: C = 1 when they are over
alarm:  LDR3    r9, r21, $40            ; TICKS
        ADD2    r9, r1
        RET
late:   LDR3    T, r21, $40
        CMPR    T, r9                   ; C = no borrow: T >= r9
        RET

; ---------------------------------------------------------------- the microSD card (../spi/spi.md)
sdidle: LDRW3   T, r29, $10             ; until the bytes are out: BUSY
        LSRI    3
        B       CS, sdidle
        RET

sdbyte: LIT     255                     ; $FF to the card and a byte back: r5
        STRW3   T, r29, 0
sdbyte1:
        LDRW3   r5, r29, 0
        CMPI2   r5, 0
        B       EQ, sdbyte1
        LIT     255
        ANDR    r5, T
        RET

sdword: MOVI2   r6, 3                   ; 4 bytes, the highest first: r8
        MOVI2   r8, 0
sdword1:
        CALL    sdbyte
        MOVR    T, r8
        LSLI    8
        ORR     T, r5
        MOVR    r8, T
        NEXT2   r6, sdword1
        RET

; command r4 with the argument r2 and the CRC byte r3: r5 = its answer R1, or 255. Changes r6
sdcmd:  LIT     255
        STRW3   T, r29, 0
        LIT     $40
        ORR     T, r4
        STRW3   T, r29, 0
        MOVI2   r6, 3                   ; the argument, the highest byte first
        MOVR    T, r2
        LSLI    32
        ROLI    8
sdcmd1: STRW3   T, r29, 0               ; (only bits 7..0 go out)
        ROLI    8
        NEXT2   r6, sdcmd1
        STRW3   r3, r29, 0
        CALL    sdidle
        MOVI2   r6, 6                   ; what came in meanwhile
sdcmd2: LDRW3   r5, r29, 0
        NEXT2   r6, sdcmd2
        MOVI2   r6, 15                  ; the answer comes within 8 bytes; it gets 16
sdcmd3: CALL    sdbyte
        MOVR    T, r5
        LSRI    8                       ; C = bit 7
        B       CC, sdcmd4
        NEXT2   r6, sdcmd3
sdcmd4: RET

; the card into SPI mode and ready, then 25 MHz. Twice, if it must be: after a reset in the middle of a block the card
; sends the rest of it first and hears no command
sdinit: MOVI2   r10, 1
sdinit1:
        CALL    sdidle
        LIT     $40                     ; RXOFF, no chip select: 80 clocks
        STRW3   T, r29, $14
        CALL    sdidle
        MOVI2   r4, 10
        STRW3   r4, r29, $1C
        CALL    sdidle
        MOVI2   r4, 8                   ; the chip select
        STRW3   r4, r29, $14
        CALL    sdidle
        LIT     t_nocard
        MOVR    r1, T
        MOVI2   r7, 9
sdinit2:
        MOVI2   r4, 0                   ; CMD0: idle, SPI mode
        MOVI2   r2, 0
        MOVI2   r3, $95 - 256
        CALL    sdcmd
        CMPI2   r5, 1
        B       EQ, sdinit3
        NEXT2   r7, sdinit2
        LIT     255
        CMPR    T, r5
        B       EQ, sdinit9             ; no answer: no card
        LIT     t_cardbad
        MOVR    r1, T
        GOTO    sdinit9
sdinit3:
        LIT     t_cardbad
        MOVR    r1, T
        MOVI2   r4, 8                   ; CMD8: 3.3 V, and $AA must come back
        LIT     $1AA
        MOVR    r2, T
        MOVI2   r3, $87 - 256
        CALL    sdcmd
        MOVI2   r12, 0                  ; ACMD41's argument: a card of version 1 does not know CMD8
        CMPI2   r5, 5
        B       EQ, sdinit4
        CMPI2   r5, 1
        B       NE, sdinit9
        CALL    sdword
        LIT     $FFF
        ANDR    r8, T
        LIT     $1AA
        CMPR    T, r8
        B       NE, sdinit9
        LIT     $4000_0000              ; version 2: large cards are welcome
        MOVR    r12, T
sdinit4:
        MOV2    r13, r1
        MOV2    r1, r28                 ; it may take a second
        CALL    alarm
        MOV2    r1, r13
        MOVI2   r3, 1                   ; no CRC any more
sdinit5:
        MOVI2   r4, 55                  ; CMD55, ACMD41
        MOVI2   r2, 0
        CALL    sdcmd
        MOVI2   r4, 41
        MOV2    r2, r12
        CALL    sdcmd
        CMPI2   r5, 0
        B       EQ, sdinit6
        CALL    late
        B       CC, sdinit5
        GOTO    sdinit9
sdinit6:
        MOVI2   r20, 9
        CMPI2   r12, 0
        B       EQ, sdinit7
        MOVI2   r4, 58                  ; CMD58: the OCR; its bit 30: it counts blocks
        MOVI2   r2, 0
        CALL    sdcmd
        CMPI2   r5, 0
        B       NE, sdinit9
        CALL    sdword
        MOVR    T, r8
        LSRI    31                      ; C = bit 30
        B       CC, sdinit7
        MOVI2   r20, 0
        GOTO    sdinit8
sdinit7:
        MOVI2   r4, 16                  ; CMD16: blocks of 512 bytes
        LIT     512
        MOVR    r2, T
        CALL    sdcmd
        CMPI2   r5, 0
        B       NE, sdinit9
sdinit8:
        CALL    sdidle
spfast: LIT     50_000_000              ; DIV = (CLK_HZ - 1) / 50 MHz: 25 MHz at most
        MOVR    r5, T
        MOV2    r4, r28
        ADDI2   r4, -1
        UDIV3   r4, r4, r5
        STRW3   r4, r29, $18
        MOVI2   r1, 0
        RET
sdinit9:
        CMPI2   r10, 0
        B       EQ, sdinit10
        ADDI2   r10, -1
        CALL    sdidle
        MOVI2   r4, $48                 ; the rest of a block, if that is what it was: 600 bytes
        STRW3   r4, r29, $14
        CALL    sdidle
        LIT     600
        STRW3   T, r29, $1C
        GOTO    sdinit1
sdinit10:
        RET

; block r22 of the card, or of the flash, into BUF; the card has three tries
sdblock:
        CMPI2   r27, 1
        B       EQ, flblock
        MOVI2   r7, 2
sdblock1:
        MOVI2   r4, 17                  ; CMD17
        LSL3    r2, r22, r20
        MOVI2   r3, 1
        CALL    sdcmd
        CMPI2   r5, 0
        B       NE, sdblock5
        MOVR    T, r28                  ; its start byte $FE: within 1/4 second (100 ms are allowed)
        LSRI    2
        MOVR    r1, T
        CALL    alarm
sdblock2:
        CALL    sdbyte
        LIT     $FE
        CMPR    T, r5
        B       EQ, sdblock3
        LIT     $FF
        CMPR    T, r5
        B       NE, sdblock5            ; an error
        CALL    late
        B       CC, sdblock2
        GOTO    sdblock5
sdblock3:
        LIT     514                     ; READ: the block and its CRC
        CALL    fill
        LDRW3   r5, r29, 0              ; the CRC is not looked at: the image has its sum
        LDRW3   r5, r29, 0
        MOVI2   r1, 0
        RET
sdblock5:
        NEXT2   r7, sdblock1
        LIT     t_read
        MOVR    r1, T
        RET

fill:   STRW3   T, r29, $1C             ; READ: T bytes, 512 of them into BUF
        LIT     BUF
        MOVR    r4, T
        MOVI2   r6, 63
fill1:  LDRW3   T, r29, $10
        LSRI    5                       ; C = RX8
        B       CC, fill1
        LDR3    r5, r29, 8
        STR     r5, r4
        INCWR   r4
        NEXT2   r6, fill1
        MOVI2   r1, 0
        GOTO    sdidle

; ---------------------------------------------------------------- the SPI flash (../spi/spi.md). It is only read here: the bitstream is in it, too
; a command: the chip select off and on, then r6 + 1 bytes of r3, the highest of its 4 first. What comes in is not kept
flcmd:  CALL    sdidle
        MOVI2   r4, 0
        STRW3   r4, r29, $14
        CALL    sdidle
        MOVI2   r4, $48                 ; RXOFF, CS
        STRW3   r4, r29, $14
        MOVR    T, r3
        LSLI    32
        ROLI    8
flcmd1: STRW3   T, r29, 0
        ROLI    8
        NEXT2   r6, flcmd1
        CALL    sdidle
        MOVI2   r4, 8                   ; now what comes is kept
        STRW3   r4, r29, $14
        RET

; 25 MHz, then until it listens
flinit: CALL    spfast
        LIT     $FFFF_FFFF              ; 16 ones: out of the dual and quad modes' continuous reading
        MOVR    r3, T
        MOVI2   r6, 1
        CALL    flcmd
        LIT     $AB00_0000              ; wake up, if it sleeps; it takes up to 30 us
        MOVR    r3, T
        MOVI2   r6, 0
        CALL    flcmd
        MOVI2   r4, 0
        STRW3   r4, r29, $14
        MOVR    T, r28                  ; 1/8192 second
        LSRI    13
        MOVR    r1, T
        CALL    alarm
flinit1:
        CALL    late
        B       CC, flinit1
        MOV2    r1, r28                 ; the reset may have come while it erased a sector: that takes up to 2 seconds
        ADD2    r1, r28
        CALL    alarm
flinit2:
        LIT     $0500_0000              ; its status
        MOVR    r3, T
        MOVI2   r6, 0
        CALL    flcmd
        CALL    sdbyte
        LIT     t_noflash
        MOVR    r1, T
        LIT     255
        CMPR    T, r5
        B       EQ, flinit3             ; only ones: nobody is there
        MOVI2   r1, 0
        MOVR    T, r5
        LSRI    1                       ; C = busy
        B       CC, flinit3
        CALL    late
        B       CC, flinit2
        LIT     t_flbusy
        MOVR    r1, T
flinit3:
        RET

flblock:
        MOVR    T, r22
        LSLI    9
        MOVR    r3, T
        LIT     $0300_0000 + FLBASE     ; READ
        ADDR    T, r3
        MOVR    r3, T
        MOVI2   r6, 3
        CALL    flcmd
        LIT     512
        GOTO    fill

; ---------------------------------------------------------------- the end with the card or the flash
sdend:  CALL    sdidle                  ; the chip select off, 8 clocks more, and CTRL as after a reset
        LIT     $40
        STRW3   T, r29, $14
        CALL    sdidle
        LIT     255
        STRW3   T, r29, 0
        CALL    sdidle
        MOVI2   r4, 0
        STRW3   r4, r29, $14
        GOTO    sdidle

; ---------------------------------------------------------------- output
; putc: the byte in r2. puts: the text at T, up to a 0. hex8: r3 with 8 digits. They change r0, r2 .. r5, T.
putc:   LDRW3   T, r30, 4               ; STATUS
        LSRI    2                       ; C = TXF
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

crlf:   LIT     t_crlf
        GOTO    puts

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

; ---------------------------------------------------------------- the texts
t_hello:   .ascii "\r\nflo64 boot, hardware ", 0
t_crlf:    .ascii "\r\n", 0
t_s2:      .ascii "S2: the serial port only\r\n", 0
t_ddr3:    .ascii "the DDR3 is not ready. Stopped\r\n", 0
t_card:    .ascii "sd card: ", 0
t_serial:  .ascii "serial port: send the image\r\n", 0
t_port:    .ascii "serial port: ", 0
t_load:    .ascii "loading ", 0
t_to:      .ascii " bytes to ", 0
t_start:   .ascii " ok, start at ", 0
t_flash:   .ascii "flash: ", 0
t_noflash: .ascii "no answer\r\n", 0
t_flbusy:  .ascii "it stays busy\r\n", 0
t_nocard:  .ascii "no card\r\n", 0
t_cardbad: .ascii "the card does not start\r\n", 0
t_none:    .ascii "no image\r\n", 0
t_read:    .ascii " read error\r\n", 0
t_header:  .ascii "bad header\r\n", 0
t_sum:     .ascii " bad sum\r\n", 0
t_mem:     .ascii " the DDR3 gave no answer\r\n", 0
t_stops:   .ascii "it stopped coming\r\n", 0
t_unexp:   .ascii "\r\nunexpected exception ", 0
t_at:      .ascii " at ", 0
