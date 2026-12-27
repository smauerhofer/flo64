; memmap.inc: the FORTH kernel's addresses, offsets and numbers (forth.md, "The memory")

BASE        = $0001_0000        ; the image: the vector table, then the kernel
DICT_END    = $0800_0000        ; the dictionary's end, the FORTH heap's start
LHEAP       = $2C00_0000        ; the Lisp heap's start
SYSTEM      = $3BF0_0000        ; the system area, 1 MB; the Lisp heap's end

; ---- the devices
UART0       = $7001_0000        ; DATA, STATUS, DIV, CTRL: 32 bits each
IRQC        = $7000_1000        ; 64 bits each
IRQ_ENABLE  = $08
IRQ_ON      = $28
IRQ_UART0   = 14

; ---- the system area
GP_BASE     = SYSTEM + $400     ; r30: the globals, 1 KB, then the four word lists, 256 bytes each
OP_UP       = SYSTEM + $C00     ; r31: OPERATOR's user area, 2 KB
OP_TIB      = SYSTEM + $1000
TIB_SIZE    = 1024
OP_WORD     = SYSTEM + $1400    ; WORD's buffer, 512 bytes
OP_HOLD     = SYSTEM + $1800    ; HOLD's end; it grows down from here, 512 bytes
OP_PAD      = SYSTEM + $1800    ; PAD, 2 KB
INQ         = SYSTEM + $2000    ; the input queue
OUTQ        = SYSTEM + $3000    ; UART0's output queue
Q_SIZE      = 4096
LEAVES      = SYSTEM + $5000    ; the LEAVE stack, 512 bytes
NAMEBUF     = SYSTEM + $5200    ; the name that is searched, in capitals
WORDSBUF    = SYSTEM + $5300    ; WORDS: where each thread goes on, 256 bytes
SBUF        = SYSTEM + $5400    ; S" while interpreting: two buffers of 512 bytes in turn
I_RSTACK    = SYSTEM + $2_0000  ; the interrupts' stacks, 32 KB each
I_R0        = I_RSTACK + $7FF8
I_PSTACK    = SYSTEM + $2_8000
I_S0        = I_PSTACK + $7FF8
OP_PSTACK   = SYSTEM + $F_0000  ; OPERATOR's stacks, 32 KB each: those the boot loader sets
OP_S0       = OP_PSTACK + $7FF8
OP_RSTACK   = SYSTEM + $F_8000
OP_R0       = OP_RSTACK + $7FF8
RS_ROOM     = 512               ; 64 cells below RSPL for INTR and EXC

; ---- a word's header, from its xt
H_LINK      = -8                ; 32 bits
H_LEN       = -4                ; a byte each
H_INL       = -3
H_FLAGS     = -2
H_PEEP      = -1                ; the word's place in the peephole's table p_ops, 0: none
F_IMMEDIATE = 1
F_COMPILE   = 2                 ; only while compiling
F_IC        = 3
F_HIDDEN    = 4                 ; while it is being defined
F_CREATED   = 8                 ; it has a body at xt + 32
NAME_MAX    = 31
NTHREADS    = 32

; ---- the globals: offsets from r30
G_INHEAD    = -1024
G_INTAIL    = -1016
G_INWAIT    = -1008             ; the task asleep in KEY
G_OUTHEAD   = -1000
G_OUTTAIL   = -992
G_OUTWAIT   = -984              ; the task asleep in EMIT
G_COL       = -976              ; characters since the last CR
G_CRLF      = -968              ; ACCEPT ended with a CR: an LF right after it is none
G_ERRADDR   = -960              ; the word an error is about
G_ERRLEN    = -952
G_ABORTMSG  = -944
G_EXCN      = -936              ; an exception's number, where it was, its EADDR
G_EXCPC     = -928
G_EXCADDR   = -920
G_BOOTED    = -912              ; where the image came from: 1 flash, 2 card, 3 serial port
G_LOST      = -904              ; characters lost because the input queue was full
G_DICTEND   = -896
G_LAST      = -888              ; the newest header's xt
G_LSP       = -880              ; the LEAVE stack's pointer
G_CALLAT    = -872              ; the last call compiled (0: none), and HERE behind it
G_CALLEND   = -864
G_LABEL     = -856              ; the last place a branch goes to
G_SBUF      = -848              ; which of S"'s two buffers comes next
G_ERRAT     = -840              ; behind which text EVALUATE met an error
G_INLMAX    = -832              ; INLINE-MAX
G_LITAT     = -824              ; the peephole: the last literal or copied word: where it begins, HERE behind it (0: none),
G_LITEND    = -816
G_LITVAL    = -808              ; its value,
G_LITXT     = -800              ; 0, or the word's xt,
G_LITOP     = -792              ; the pop that its push cancelled (its opcode; 0: none)
G_CMPAT     = -784              ; the last comparison: where it begins, HERE behind it (0: none),
G_CMPEND    = -776
G_CMPCC     = -768              ; the condition,
G_CMPN      = -760              ; 0: S with T, 1: T with G_CMPV
G_CMPV      = -752
G_POPEND    = -744              ; HERE behind a pop of S of 1 byte (0: none), its opcode
G_POPOP     = -736
WL_FORTH    = GP_BASE           ; the word lists: 32 cells each
WL_COMPUTER = GP_BASE + $100
WL_SYSTEM   = GP_BASE + $200
WL_ROOT     = GP_BASE + $300

; ---- a task's user area: offsets from r31
U_STATUS    = -1024             ; 0 asleep, 1 awake
U_LINK      = -1016             ; the next task's r31
U_SPSAVE    = -1008             ; while it does not run
U_RPSAVE    = -1000
U_FPSAVE    = -992
U_PSPL      = -984              ; its limits
U_PSPH      = -976
U_RSPL      = -968
U_RSPH      = -960
U_LSP       = -952
U_LSPL      = -944
U_LSPH      = -936
U_FST       = -928
; (-128 .. 127: in reach of the words that give a variable's address)
U_BASE      = -128
U_STATE     = -120
U_IN        = -112
U_HLD       = -104
U_SOURCE    = -96
U_NSOURCE   = -88
U_SOURCEID  = -80
U_TIB       = -72
U_WORD      = -64
U_HOLD      = -56
U_PAD       = -48
U_HANDLER   = -40
U_S0        = -32
U_R0        = -24
U_DP        = -16
U_CURRENT   = -8
U_NORDER    = 0
U_CONTEXT   = 8                 ; 8 cells
U_KEY       = 72
U_EMIT      = 80
U_FREE      = 128               ; from here on for USER
