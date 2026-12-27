# asm_test.py: the tests of asm.py (make test-asm)
#   - instructions: the bytes on the right are worked out by hand from ../cpu/isa.md
#   - jumps that grow, the line rule, macros, local labels, .ifdef, .include, .incbin
#   - FORTH's headers: a search as (FIND) does it, and the threads of flo32's own kernel, if it is there
import os, re, struct, subprocess, sys

import asm

HERE = os.path.dirname(os.path.abspath(__file__))
B = os.path.join(HERE, "build", "asm_test")
wrong = checks = 0


def check(what, got, want):
    global wrong, checks
    checks += 1
    if got != want:
        wrong += 1
        print("%s: %s, not %s   WRONG" % (what, got, want))


def write(name, text):
    with open(B + name, "w" if isinstance(text, str) else "wb") as f:
        f.write(text)
    return B + name


def build(text, **defines):
    a = asm.Asm(defines)
    a.top = (1 << 30) - 1
    a.run(asm.lines(write(".s", text), defines))
    return a


def code(a, at, n):
    return " ".join("%02x" % a.mem.get(at + i, 0) for i in range(n))


# an instruction at $100; there = $200, near = $110
INSTR = """CAR: 2c | CDR: 2d | RPLACA: 2e | RPLACD: 2f | LEAVE: 30 | CONS: 31 | TADD: 32 | TSUB: 33 | LPUSH: 34 | LPOP: 35
    RTI: 36 | WAIT: 37 | SKIP: 3c | SET TZ: 4b f0 | SET EQ: 4b 00 | SETB CS: 4b 21 | SET FLT: 4b 40 | SET LO: 4b 30
    SET2 r3, LT: 8b 03 b0 | SETB2 r3, HS: 8b 03 21 | SET2 S, A: 8b 21 e0
    MIN2 r1, r2: a0 01 02 | MAX2 r1, r2: a1 01 02 | MINU2 T, S: a2 20 21 | MAXU2 r31, R: a3 1f 22
    MIN3 T, S, T: e0 20 21 20 | MAX3 T, S, T: e1 20 21 20 | MINU3 r1, r2, r3: e2 01 02 03 | MAXU3 r1, r2, r3: e3 01 02 03
    FMIN2 r1, r2: b5 01 02 | FMAX2 r1, r2: b5 41 02 | FMAX3 r1, r2, r3: f5 41 02 03
    LIT8 -1: 40 ff | LIT16 5: 80 05 00 | LIT24 -2: c0 fe ff ff | LITA $12345: c0 45 23 01 | LITX24 $56789a: c7 9a 78 56
    TTAG 7, 1: 87 07 01 | ENTER 4: 46 04 | ENTER2 $1234: 86 34 12 | ENTER3 $123456: c6 56 34 12 | SCF $1f: 4d 1f
    JSRS near: 42 0e | JMPS near: 43 0e | JSR there: 82 fd 00 | JMP there: 83 fd 00 | CALL there: 82 fd 00 | GOTO there: 83 fd 00
    JSRL there: c2 fc 00 00 | JMPL there: c3 fc 00 00 | JSRM there: ca 08 00 00 | JMPM there: cb 08 00 00 | JSRM 0: ca f8 ff ff
    CBR NE, there: 81 1d 0f | CBRL NE, there: c1 1c 0f 00 | B NE, there: 81 1d 0f | CBRL LT, 0: c1 bc ef ff
    NEXT2 r5, near: 88 05 0d | NEXT3 r5, near: c8 05 0c 00 | NEXT r5, near: 88 05 0d | NEXT R, there: c8 22 fc 00
    CJMPL TZ, near: 4f f0 | CJMPL A, $105: 4e e5 | UNEXT near: 48 10
    MOV2 HLIM, r1: 8c 2b 01 | MOVR IPSPL, T: 4c 3c | MOVR IRSPH, T: 4c 3f | LDR3 R, RSP, 16: c4 e2 72 02 | ADDI2 RSP, 16: 8a 32 10
    LDR3 r0, r30, -1024: c4 c0 5e 80 | STR3 r0, r31, 1016: c5 c0 5f 7f | CMP3 r1, r2, r3: d7 01 02 03 | STRW T, r3: 85 a0 03
    .half $1234: 34 12 | .res 2: 00 00"""
for item in re.split(r"[|\n]", INSTR):
    source, _, want = item.rpartition(":")
    a = build(".org $100\n%s\nbehind:\nnear = $110\nthere = $200\n" % source.strip())
    check(source.strip(), (code(a, 256, a.names["behind"] - 256)), want.strip())

# jumps grow only when they must, also when one pushes the other out of reach
for gap, want in ((32767, 3), (32768, 4)):
    a = build(".org 0\nCALL far\nx: .res %d\nfar: RET\n" % gap)
    check("CALL over %d" % gap, a.names["x"], want)
for gap, want in ((2047, 3), (2048, 4)):
    a = build(".org 0\nB EQ, far\nx: .res %d\nfar: RET\n" % gap)
    check("B over %d" % gap, a.names["x"], want)
a = build(".org 0\nB EQ, far\nx: CALL farther\ny: .res 2044\nfar: RET\n.res 32000\nfarther: RET\n")
check("one grows the other", (a.names["x"], a.names["y"] - a.names["x"], a.names["far"] - a.names["y"]), (4, 4, 2044))
check("its offsets", code(a, 0, 8), "c1 00 80 00 c2 fd 84 00".replace("c2 fd 84 00", "c2 %02x %02x 00" % ((a.names["farther"] - 8) & 255, a.names["farther"] - 8 >> 8)))

# macros, local labels, .ifdef, files
write(".inc", "two = 2\n.macro PUSHL n\n DUP\n LIT n\n.endm\n")
write(".bin", bytes(range(5)))
SOURCE = """.include "asm_test.inc"
.macro WAITFOR reg, count
        MOVI2   reg, count
@@l:    DECR    reg
        B       NE, @@l
.endm
.org 0
one:    PUSHL two               ; it's "two"
@l:     WAITFOR r1, 9
        WAITFOR r2, 'n'
        JMPS    @l
other:
@l:     JMPS    @l
        .ascii  "n @l;", 0
.ifdef BIG
        .byte   1
.ifdef NOT
        .byte   2
.else
        .byte   3
.endif
.else
        .byte   4
.endif
        .incbin "asm_test.bin"
"""
WANT = "02 40 02 8c 81 09 44 81 81 1b ff 8c 82 6e 44 82 81 1b ff 43 ee 43 fe 6e 20 40 6c 3b 00"
check("macros", code(build(SOURCE), 0, 35), WANT + " 04 00 01 02 03 04")
check("-D BIG", code(build(SOURCE, BIG=1), 0, 36), WANT + " 01 03 00 01 02 03 04")


# FORTH's headers
def find(a, table, name):
    """(FIND), on the bytes"""
    cell = lambda at, n: int.from_bytes(bytes(a.mem.get(at + i, 0) for i in range(n)), "little")
    seen, xt = 0, cell(table + 8 * ((len(name) + ord(name[0]) + ord(name[-1])) % 32), 8)
    while xt:
        seen += 1
        n = cell(xt - 4, 1)
        if n == len(name) and bytes(a.mem.get(xt - 8 - n + i, 0) for i in range(n)) == name.upper().encode():
            return xt, seen
        xt = cell(xt - 8, 4)
    return 0, seen


def names_of(path):
    """the words of flo32's kernel as (list, name), in their order"""
    out, chain = [], "FORTH"
    for s in open(path, encoding="utf8"):
        m = re.match(r"\s*;\s*@chain\s+(\w+)", s)
        if m:
            chain = m[1]
        m = re.match(r'\s+(?:HEAD|USERV|GLOBV)\s+(\w+),\s*\w+,\s*("(?:\\.|[^"\\])*")', s)
        if m:
            out.append((chain, m[1], m[2]))
    return out


a = build("""F_IMMEDIATE = 1
.org $10800
        HEAD w_dup, "dup", 0, 1
        DUP
        RET
        HEAD w_if, "IF", F_IMMEDIATE, 0
        CALL w_dup
        RET
        .chain SYSTEM
        HEAD w_dup2, "DUP", 0, 1
        NOP
        RET
        .chain FORTH
        HEAD w_q, "S\\"", 0, 0
        RET
        HEAD w_long, "ABCDEFGHIJKLMNOPQRSTUVWXYZ12345", 0, 0
        RET
        .align 8
wl:     .threads FORTH
wls:    .threads SYSTEM
""")
n = a.names
for x in ("w_dup", "w_if", "w_dup2", "w_q", "w_long"):
    check(x + " at a line", n[x] % 32, 0)
check("DUP's header", code(a, n["w_dup"] - 11, 12), "44 55 50 00 00 00 00 03 01 00 00 02")
check("IF's flags", code(a, n["w_if"] - 4, 4), "02 00 01 00")
for name, x, table in (("dup", "w_dup", "wl"), ("Dup", "w_dup", "wl"), ("IF", "w_if", "wl"), ('s"', "w_q", "wl"),
                       ("ABCDEFGHIJKLMNOPQRSTUVWXYZ12345", "w_long", "wl"), ("dup", "w_dup2", "wls")):
    check("find " + name, find(a, n[table], name)[0], n[x])
check("find what is not there", find(a, n["wl"], "DUQ")[0], 0)

flo32 = os.path.join(HERE, "..", "..", "flo32", "forth", "forth.s")
if os.path.exists(flo32):
    words, src, chain = names_of(flo32), [".org $10800"], "FORTH"
    for c, x, name in words:
        src += [".chain " + c] * (c != chain) + ["HEAD %s, %s, 0, 0" % (x, name), "RET"]
        chain = c
    lists = sorted({c for c, _, _ in words})
    src += [".align 8"] + ["wl_%s: .threads %s" % (c, c) for c in lists]
    a = build("\n".join(src))
    seen = 0
    for c, x, name in words:
        at, k = find(a, a.names["wl_" + c], asm.text(name).decode("latin1"))
        seen += k
        check("flo32's %s" % name, at, a.names[x])
    # its table of the newest words, as its tools/heads.py wrote it: four lists of 32
    table = re.findall(r"\bw_\w+|\b0\b", "".join(
        s.split(";")[0] for s in open(flo32, encoding="utf8").read().split("\nwl_init:")[1].split("\n") if ".word" in s.split(";")[0]))
    ours = {a.names[x]: x for _, x, _ in words}
    mine = [tuple(ours.get(int.from_bytes(bytes(a.mem.get(a.names["wl_" + c] + 8 * i + k, 0) for k in range(8)), "little"), "0")
                  for i in range(32)) for c in lists]
    theirs = [tuple(table[i:i + 32]) for i in range(0, len(table), 32)]
    check("flo32's table wl_init", sorted(mine), sorted(theirs))
    print("asm_test: flo32's %d words in %d lists: %.1f headers looked at for each" % (len(words), len(lists), seen / len(words)))

# what must be an error
for source, says in (("LIT8 200", "does not fit"), ("JSRM 5", "start of a line"), ("SET2 PSP, EQ", "no register here"),
                     ("CJMPL EQ, 64", "another line"), ('HEAD x, "A", 0, 1\nDUP\nDUP\nRET', "no RET"), ("x: NOP\nx: NOP", "twice"),
                     ("TTAG 256, 1", "does not fit"), ("JSRS 1000", "does not fit"), ("FOO", "what is FOO"),
                     ('.threads FORTH\nHEAD x, "A", 0, 0\nRET', "behind .threads")):
    p = subprocess.run([sys.executable, os.path.join(HERE, "asm.py"), write(".s", source + "\n"), B], capture_output=True, text=True)
    check("the error of " + source.replace("\n", " / "), p.returncode != 0 and says in p.stderr, True)

print("asm_test: %d checks, %d wrong" % (checks, wrong))
sys.exit(wrong != 0)
