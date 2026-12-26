# asm.py: a small assembler for programs in the boot RAM, until flo64 has its toolchain.
#   python asm.py test.s build/test       ->  build/test0.hex .. test3.hex (the boot RAM's banks:
#   2048 cells of 64 bits each), build/test.lst
#   python asm.py hello.s build/hello --image   ->  build/hello.img for the boot loader (image.py): the program
#   begins at its first .org, which is where it is loaded and started
#
# The mnemonics are those of ../cpu/isa.md; without the Lisp and the odd ones.
#   label:  MNEMONIC operand, operand    ; comment
#   name = expression                    expressions are Python's, with $hex, 'c', labels, and * the address;
#                                        F(1.5) is the float's 64 bits
# LIT n picks its length (for a label or name defined further down: 6 bytes). CALL and GOTO are JSR
# and JMP, B cond, label is CBR. The offset of LDR3 .. is in bytes. An instruction that does not fit
# into its line of 32 bytes goes to the next one, behind a SKIP.
#   .org a   .align n   .byte ..   .word ..   .cell ..   .ascii "text\r\n", 0
#   .rept n .. .endr repeats its lines, with # as the number of the repeat
import re, struct, sys

import image

M = (1 << 64) - 1
REG = {**{"R%d" % i: i for i in range(32)}, "T": 0x20, "S": 0x21, "R": 0x22, "L": 0x23, "EADDR": 0x24, "FST": 0x25, "FP": 0x26,
       "PC": 0x27, "TMPL": 0x28, "TMPH": 0x29, "ST": 0x2A, "VEC": 0x2C, "LSP": 0x2D, "LSPL": 0x2E, "LSPH": 0x2F,
       "PSP": 0x30, "RSP": 0x32, "PSPL": 0x34, "PSPH": 0x35, "RSPL": 0x36, "RSPH": 0x37, "IPSP": 0x38, "IRSP": 0x3A}
COND = {c: i for i, c in enumerate("EQ NE CS CC MI PL VS VC HI LS GE LT GT LE A TZ".split())}
COND.update(HS=2, LO=3, FEQ=0, FNE=1, FLT=4, FLE=9, FGT=12, FGE=10, FUN=6)
ONE = {n: i for i, n in enumerate("""NOP RET DUP DROP SWAP OVER DIP NIP TUCK DRIP PUSH POP PUSHS POPS ROT DROT ADD ADC SUB
    SBC CSUB DIVS MUL SMUL AND OR XOR INV NEG MULS CMP EXEC ASL ASR LSL LSR ROL ROR ROLC RORC INC DEC INCW DECW""".split())}
ONE.update(LEAVE=0x30, RTI=0x36, WAIT=0x37, PUSHF=0x38, POPF=0x39, RDUP=0x3A, RDROP=0x3B, SKIP=0x3C)
FLAG = "CLRC SETC CLRZ SETZ CLRN SETN CLRV SETV CLRE SETE".split()
ALU = "ADD ADC SUB SBC AND OR XOR CMP".split()
SHIFT = "LSL LSR ASR ROL ROR ASL ROCL ROCR".split()
SHIFTI = {"LSLI": (0x58, 0), "LSRI": (0x58, 1), "ASLI": (0x58, 2), "ASRI": (0x58, 3),
          "ROLI": (0x59, 0), "RORI": (0x59, 1), "ROCLI": (0x59, 2), "ROCRI": (0x59, 3)}
FP1 = "FSQRT FNEG FABS ITOF FTOI FTOIZ FTOID FTOIU FWIDE FNARROW".split()
FP2 = "FADD FSUB FMUL FDIV FCMP FMIN FMAX".split()
DIV = "UDIV UMOD DIV MOD DIVD MODD".split()
BOTH = {"UDIVMOD": 8, "DIVMOD": 10, "DIVMODD": 12}
MEM = {"LDRB": (4, 0, 0), "LDRSB": (4, 0, 1), "LDRH": (4, 1, 0), "LDRSH": (4, 1, 1), "LDRW": (4, 2, 0),
       "LDRSW": (4, 2, 1), "LDR": (4, 3, 0), "STRB": (5, 0, 0), "STRH": (5, 1, 0), "STRW": (5, 2, 0), "STR": (5, 3, 0)}


class Error(Exception):
    pass


class Asm:
    def __init__(self):
        self.names, self.mem, self.pc, self.top = {}, {}, 0, 0xFFFF
        self.names["F"] = lambda v: struct.unpack("Q", struct.pack("d", v))[0]

    def value(self, text, late=False):
        """an expression; late: None if a name in it is not known yet"""
        t = re.sub(r"'(\\?.)'", lambda m: str(ord(m[1].encode().decode("unicode_escape"))), text.strip())
        t = re.sub(r"\$([0-9A-Fa-f_]+)", r"0x\1", t)
        t = re.sub(r"(^|[-+(,])\s*\*", r"\1 (%d)" % self.pc, t)
        try:
            return int(eval(t, {"__builtins__": {}}, self.names))
        except NameError as e:
            if late or self.first:
                return None if late else 0
            raise Error(str(e))
        except SyntaxError:
            raise Error("what is %s?" % text)

    def signed(self, v, bits, what):
        if not -1 << bits - 1 <= v < 1 << bits - 1:
            if self.first:
                return 0
            raise Error("%s %d does not fit into %d bits" % (what, v, bits))
        return v & (1 << bits) - 1

    @staticmethod
    def reg(t, file=False):
        r = REG.get(t.upper())
        if r is None or file and r > 0x23:
            raise Error("%s is no register here" % t)
        return r

    def rel(self, op, n, target, cond=None):
        """a jump with an offset from the next instruction (see place for the line rule)"""
        off = self.signed(self.value(target) - self.pc - n, {2: 8, 3: 12 if cond is not None else 16}[n], "offset")
        if cond is not None:
            return [op, cond << 4 | off & 15, off >> 4]
        return [op] + list(off.to_bytes(n - 1, "little"))

    def lit(self, text):
        v = self.value(text, late=self.first)
        if self.first:
            self.lits[self.at] = 6 if v is None else 0
            v = v or 0
        v = (v & M) - ((v & M) >> 63 << 64)
        b = lambda v, n: list((v & (1 << 8 * n) - 1).to_bytes(n, "little"))
        if self.lits[self.at]:
            if not -1 << 31 <= v < 1 << 31:
                raise Error("%s is too big for a name defined later" % text)
            return [0x40] + b(v >> 24, 1), [0xC7] + b(v, 3)
        for n in (1, 2, 3):
            if -1 << 8 * n - 1 <= v < 1 << 8 * n - 1:
                return [[0x40, 0x80, 0xC0][n - 1]] + b(v, n),
        for n in (1, 2, 3):
            if -1 << 8 * n + 23 <= v < 1 << 8 * n + 23:
                return [[0x40, 0x80, 0xC0][n - 1]] + b(v >> 24, n), [0xC7] + b(v, 3)
        return [0x80] + b(v >> 48, 2), [0xC7] + b(v >> 24, 3), [0xC7] + b(v, 3)

    def code(self, op, a):
        """the bytes of an instruction at self.pc"""
        r = self.reg
        if op in ONE and not a:
            return [ONE[op]]
        if op in FLAG and not a:
            return [0x7F, FLAG.index(op)]
        if op in ("CALL", "GOTO"):
            return self.rel(0x82 + (op == "GOTO"), 3, a[0])
        if op in ("JSRS", "JMPS"):
            return self.rel(0x42 + (op == "JMPS"), 2, a[0])
        if op == "B":
            return self.rel(0x81, 3, a[1], COND[a[0].upper()])
        if op in ("CJMPL", "UNEXT"):
            t = self.value(a[-1])
            if t >> 5 != self.pc >> 5 and not self.first:
                raise Error("the target is in another line")
            return [0x48, t & 31] if op == "UNEXT" else [0x4E | t >> 4 & 1, COND[a[0].upper()] << 4 | t & 15]
        if op == "NEXT2":
            return [0x88, r(a[0], True), self.signed(self.value(a[1]) - self.pc - 3, 8, "offset")]
        if op in ("INTR", "EXC", "SCF", "ENTER"):
            return [{"INTR": 0x49, "EXC": 0x4A, "SCF": 0x4D, "ENTER": 0x46}[op], self.value(a[0]) & 255]
        if op in SHIFTI:
            return [SHIFTI[op][0], SHIFTI[op][1] << 6 | self.value(a[0]) & 63]
        if op == "MOVR" or op[-1] == "R" and op[:-1] in ALU:
            if "T" not in (a[0].upper(), a[1].upper()):
                raise Error("one operand must be T")
            to_t = a[0].upper() == "T"
            return [0x4C if op == "MOVR" else 0x50 + ALU.index(op[:-1]), to_t << 6 | r(a[to_t])]
        if op == "MOV2":
            return [0x8C, r(a[0]), r(a[1])]
        if op in ("MOVI2", "ADDI2", "CMPI2"):
            return [0x8C if op == "MOVI2" else 0x8A, (op != "ADDI2") << (7 if op == "MOVI2" else 6) | r(a[0]),
                    self.signed(self.value(a[1]), 8, "constant")]
        if op in ("INCR", "DECR", "INCWR", "DECWR"):
            return [0x44, (op[0] == "D") << 7 | ("W" in op) << 6 | r(a[0])]
        if op in ("ABS", "CLZ", "PCNT"):
            return [0x89, ("ABS", "CLZ", "PCNT").index(op) << 6 | r(a[0], True), r(a[1], True)]
        if op[:-1] in ALU + SHIFT and op[-1] in "23":
            k = (ALU + SHIFT).index(op[:-1])
            return [(0x90 if op[-1] == "2" else 0xD0) + k] + [r(x, k > 7) for x in a[:int(op[-1])]]
        if op in FP1 + FP2 and not a:
            return [0x5A, FP1.index(op) if op in FP1 else 16 + FP2.index(op)]
        if op in DIV + list(BOTH) and not a:
            return [0x5B, BOTH[op] if op in BOTH else DIV.index(op)]
        name = op.rstrip("23")
        f = [r(x, True) for x in a] if name in FP1 + FP2 + DIV + ["FMA", "FMS", "FNMA"] else []
        if op in ("FMA3", "FMS3", "FNMA3"):
            return [0xF4, ("FMA3", "FMS3", "FNMA3").index(op) << 6 | f[0], f[1], f[2]]
        if op[:-1] in FP1 and op[-1] == "2":
            n = FP1.index(op[:-1])
            return [0xB6, n >> 2 << 6 | f[0], (n & 3) << 6 | f[1]]
        if op[:-1] in DIV and op[-1] in "23":
            n = DIV.index(op[:-1])
            return [0xB7 if op[-1] == "2" else 0xF6, n >> 2 << 6 | f[0], (n & 3) << 6 | f[1]] + f[2:int(op[-1])]
        if op[:-1] in FP2 and op[-1] in "23" and op != "FCMP3":
            n = FP2.index(op[:-1])
            k = (0xB0 if op[-1] == "2" else 0xF0) + min(n, 5)
            return [k, (n == 6) << 6 | f[0]] + f[1:int(op[-1])]
        if op.rstrip("3") in MEM:
            k, size, sign = MEM[op.rstrip("3")]
            if op[-1] != "3":
                return [0x80 | k, size << 6 | r(a[0], True), sign << 7 | r(a[1])]
            if a[2].upper() in REG:
                return [0xC0 | k, size << 6 | r(a[0], True), sign << 7 | r(a[1]), r(a[2])]
            off = self.value(a[2])
            if off & (1 << size) - 1:
                raise Error("the offset is no multiple of the size")
            return [0xC0 | k, size << 6 | r(a[0], True), sign << 7 | 0x40 | r(a[1]), self.signed(off >> size, 8, "offset")]
        raise Error("what is %s?" % op)

    def put(self, data):
        if not self.first:
            for i, b in enumerate(data):
                if self.pc + i in self.mem or self.pc + i > self.top:
                    raise Error("%04X is taken" % (self.pc + i))
                self.mem[self.pc + i] = b
        self.pc += len(data)

    def place(self, make):
        """an instruction, in the next line if it does not fit into this one"""
        n = len(make())
        if (self.pc & 31) + n > 32:
            self.put([0x3C] + [0] * (31 - (self.pc & 31)))
        self.put(make())

    def line(self, text):
        t = re.sub(r"""("(?:\\.|[^"\\])*"|'\\?.')|;.*""", lambda m: m[1] or "", text).strip()
        m = re.match(r"(\w+)\s*=\s*(.+)$", t)
        if m:
            self.names[m[1]] = self.value(m[2])
            return
        m = re.match(r"(\w+):\s*(.*)$", t)
        if m:
            # a label in front of an instruction that moves to the next line would point at the
            # SKIP, which is right too
            if self.first and m[1] in self.names:
                raise Error("%s is there twice" % m[1])
            if not self.first and self.names[m[1]] != self.pc:
                raise Error("%s has moved" % m[1])
            self.names[m[1]] = self.pc
            t = m[2]
        if not t:
            return
        op, _, rest = t.partition(" ")
        a = [x.strip() for x in re.findall(r"""((?:"(?:\\.|[^"\\])*"|'\\?.'|\([^)]*\)|[^,])+)""", rest) if x.strip()]
        op = op.upper()
        if op == ".ORG":
            self.pc = self.value(a[0])
        elif op == ".ALIGN":
            self.pc += -self.pc % self.value(a[0])
        elif op in (".BYTE", ".WORD", ".CELL"):
            n = {".BYTE": 1, ".WORD": 4, ".CELL": 8}[op]
            self.put(b"".join((self.value(x) & (1 << 8 * n) - 1).to_bytes(n, "little") for x in a))
        elif op == ".ASCII":
            self.put(b"".join(x[1:-1].encode().decode("unicode_escape").encode("latin1") if x[0] == '"'
                              else bytes([self.value(x) & 255]) for x in a))
        elif op == "LIT":
            for k in range(len(self.lit(a[0]))):
                self.place(lambda: self.lit(a[0])[k])
        else:
            self.place(lambda: self.code(op, a))

    def run(self, lines, listing=None):
        self.lits = {}
        for self.first in (True, False):
            self.pc = 0
            for self.at, (n, text) in enumerate(lines):
                before = self.pc
                try:
                    self.line(text)
                except (Error, KeyError, IndexError) as e:
                    sys.exit("line %d: %s\n    %s" % (n, e if isinstance(e, Error) else "what?", text.strip()))
                if listing is not None and not self.first:
                    code = " ".join("%02x" % self.mem[i] for i in range(before, min(self.pc, before + 8)) if i in self.mem)
                    listing.write("%04x  %-24s %s\n" % (before, code, text.rstrip()))


def lines(name):
    out, block = [], None
    for n, text in enumerate(open(name, encoding="utf8"), 1):
        w = text.split(";")[0].split()
        if w[:1] == [".rept"]:
            block, count = [], int(w[1])
        elif w[:1] == [".endr"]:
            out += [(n, t.replace("#", str(i))) for i in range(count) for n, t in block]
            block = None
        else:
            (out if block is None else block).append((n, text))
    return out


if __name__ == "__main__":
    asm = Asm()
    boot = sys.argv[3:] != ["--image"]
    if not boot:
        asm.top = image.HIGH - 1
    with open(sys.argv[2] + ".lst", "w", encoding="utf8") as f:
        asm.run(lines(sys.argv[1]), f)
    for bank in range(4 if boot else 0):
        with open("%s%d.hex" % (sys.argv[2], bank), "w") as f:
            for i in range(2048):
                a = 32 * i + 8 * bank
                f.write("%016x\n" % sum(asm.mem.get(a + k, 0) << 8 * k for k in range(8)))
    if not boot:
        first = min(asm.mem)
        try:
            img = image.make(bytes(asm.mem.get(a, 0) for a in range(first, max(asm.mem) + 1)), first)
        except ValueError as e:
            sys.exit("%s: %s" % (sys.argv[1], e))
        open(sys.argv[2] + ".img", "wb").write(img)
    print("%s: %d bytes, up to %04X" % (sys.argv[1], len(asm.mem), max(asm.mem)))
