# asm.py: flo64's assembler: for programs in the boot RAM, for images, and for the FORTH kernel.
#   python asm.py test.s build/test       ->  build/test0.hex, test1.hex (the boot RAM's banks, even and
#   odd cells: 1024 of 64 bits each), build/test.lst
#   python asm.py hello.s build/hello --image   ->  build/hello.img for the boot loader (image.py): the program
#   begins at its first .org, which is where it is loaded and started
#   -D NAME=value  defines a name (without =value: 1), also for .ifdef
#
# The mnemonics are those of ../cpu/isa.md.
#   label:  MNEMONIC operand, operand    ; comment
#   name = expression                    expressions are Python's, with $hex, 'c', labels, and * the address;
#                                        F(1.5) is the float's 64 bits
#   @label                               a local label: known between two labels without @; in a macro
#                                        @@label is another one each time the macro is used
# LIT n picks its length (for a label or name defined further down: 6 bytes); LITA n always has 4 bytes, for an
# address below 8 MB. CALL and GOTO are JSR and JMP, B cond, label is CBR, NEXT reg, label is NEXT2; where one does not
# reach, it becomes JSRL, JMPL, CBRL, NEXT3. The offset of LDR3 .. is in bytes. An instruction that does not fit
# into its line of 32 bytes goes to the next one, behind a SKIP.
#   .org a   .align n   .byte ..   .half ..   .word ..   .cell ..   .ascii "text\r\n", 0   .res n (n bytes of 0)
#   .rept n .. .endr repeats its lines, with # as the number of the repeat
#   .include "file"   .incbin "file"     from the folder of the file they are in
#   .ifdef NAME .. .else .. .endif       a name given with -D
#   .macro NAME a, b .. .endm            used as NAME x, y: the words a and b in its lines become x and y
#
# FORTH's words (../forth/forth.md, "A word"):
#   HEAD xt, "NAME", flags, inl          the pad, the name in capitals, the header cell, and the label xt at a line of 32
#                                        bytes; linked into its thread of the word list. inl bytes of the
#                                        code can be copied; a RET must follow them
#   .chain NAME                          the words after it go into this word list (at the start: FORTH)
#   .threads NAME                        32 cells: the newest word of each thread of this list; at the end of the program
import os, re, struct, sys

import image

M = (1 << 64) - 1
REG = {**{"R%d" % i: i for i in range(32)}, "T": 0x20, "S": 0x21, "R": 0x22, "L": 0x23, "EADDR": 0x24, "FST": 0x25, "FP": 0x26,
       "PC": 0x27, "TMPL": 0x28, "TMPH": 0x29, "ST": 0x2A, "HLIM": 0x2B, "VEC": 0x2C, "LSP": 0x2D, "LSPL": 0x2E, "LSPH": 0x2F,
       "PSP": 0x30, "RSP": 0x32, "PSPL": 0x34, "PSPH": 0x35, "RSPL": 0x36, "RSPH": 0x37, "IPSP": 0x38, "IRSP": 0x3A,
       "IPSPL": 0x3C, "IPSPH": 0x3D, "IRSPL": 0x3E, "IRSPH": 0x3F}
COND = {c: i for i, c in enumerate("EQ NE CS CC MI PL VS VC HI LS GE LT GT LE A TZ".split())}
COND.update(HS=2, LO=3, FEQ=0, FNE=1, FLT=4, FLE=9, FGT=12, FGE=10, FUN=6)
ONE = {n: i for i, n in enumerate("""NOP RET DUP DROP SWAP OVER DIP NIP TUCK DRIP PUSH POP PUSHS POPS ROT DROT ADD ADC SUB
    SBC CSUB DIVS MUL SMUL AND OR XOR INV NEG MULS CMP EXEC ASL ASR LSL LSR ROL ROR ROLC RORC INC DEC INCW DECW""".split())}
ONE.update({n: 0x2C + i for i, n in enumerate("CAR CDR RPLACA RPLACD LEAVE CONS TADD TSUB LPUSH LPOP".split())})
ONE.update(RTI=0x36, WAIT=0x37, PUSHF=0x38, POPF=0x39, RDUP=0x3A, RDROP=0x3B, SKIP=0x3C)
FLAG = "CLRC SETC CLRZ SETZ CLRN SETN CLRV SETV CLRE SETE".split()
ALU = "ADD ADC SUB SBC AND OR XOR CMP".split()
SHIFT = "LSL LSR ASR ROL ROR ASL ROCL ROCR".split()
MINMAX = "MIN MAX MINU MAXU".split()
FAR = {"JSRL": 0xC2, "JMPL": 0xC3, "JSRM": 0xCA, "JMPM": 0xCB}
THREADS = 32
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


QUOTED = r"""("(?:\\.|[^"\\])*"|'\\?.')"""


def text(quoted):
    return quoted[1:-1].encode().decode("unicode_escape").encode("latin1")


def strip(source):
    """a line without its comment"""
    return re.sub(QUOTED + "|;.*", lambda m: m[1] or "", source).strip()


def outside(pattern, new, source):
    """replaces only what is not in quotes"""
    return re.sub(QUOTED + "|" + pattern, lambda m: m[1] or new(m), source)


def split(rest):
    return [x.strip() for x in re.findall(r"""((?:"(?:\\.|[^"\\])*"|'\\?.'|\([^)]*\)|[^,])+)""", rest) if x.strip()]


def thread(name):
    """a word's thread, as FORTH's name_thread: capitals and small letters give the same"""
    return (len(name) + name[0] + name[-1]) % THREADS


class Asm:
    def __init__(self, defines=None):
        self.defines, self.mem, self.pc, self.top = dict(defines or {}), {}, 0, 0x3FFF
        self.far, self.heads = set(), []           # the jumps that need their long form; (xt, name, flags, inl, list)
        self.begin()

    def begin(self):
        self.names = {"F": lambda v: struct.unpack("Q", struct.pack("d", v))[0], **self.defines}
        self.lits = {}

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

    def unsigned(self, text, bits):
        v = self.value(text)
        if not 0 <= v < 1 << bits:
            raise Error("%d does not fit into %d bits" % (v, bits))
        return v

    @staticmethod
    def reg(t, file=False):
        r = REG.get(t.upper())
        if r is None or file and r > 0x23:
            raise Error("%s is no register here" % t)
        return r

    def rel(self, op, n, target, cond=None):
        """a jump with an offset from the next instruction (see place for the line rule)"""
        bits = {2: 8, 3: 12, 4: 20}[n] if cond is not None else 8 * n - 8
        off = self.signed(self.value(target) - self.pc - n, bits, "offset")
        if cond is not None:
            return [op, cond << 4 | off & 15] + list((off >> 4).to_bytes(n - 2, "little"))
        return [op] + list(off.to_bytes(n - 1, "little"))

    def reach(self, near, far, bits, target):
        """the short form of a jump, or the long one if this line's target is too far"""
        if self.at in self.far:
            return far()
        if not self.first and not -1 << bits - 1 <= self.value(target) - self.pc - 3 < 1 << bits - 1:
            self.far.add(self.at)                  # this pass is for nothing: run() begins again
            return [0, 0, 0]
        return near()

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
            jump = op == "GOTO"
            return self.reach(lambda: self.rel(0x82 + jump, 3, a[0]), lambda: self.rel(0xC2 + jump, 4, a[0]), 16, a[0])
        if op in ("JSR", "JMP"):
            return self.rel(0x82 + (op == "JMP"), 3, a[0])
        if op in ("JSRL", "JMPL"):
            return self.rel(FAR[op], 4, a[0])
        if op in ("JSRM", "JMPM"):
            t = self.value(a[0])
            if t & 31 and not self.first:
                raise Error("the target is not at the start of a line")
            return [FAR[op]] + list(self.signed((t >> 5) - (self.pc >> 5), 24, "offset").to_bytes(3, "little"))
        if op in ("JSRS", "JMPS"):
            return self.rel(0x42 + (op == "JMPS"), 2, a[0])
        if op == "B":
            c = COND[a[0].upper()]
            return self.reach(lambda: self.rel(0x81, 3, a[1], c), lambda: self.rel(0xC1, 4, a[1], c), 12, a[1])
        if op in ("CBR", "CBRL"):
            return self.rel(0x81 if op == "CBR" else 0xC1, 3 + (op == "CBRL"), a[1], COND[a[0].upper()])
        if op in ("CJMPL", "UNEXT"):
            t = self.value(a[-1])
            if t >> 5 != self.pc >> 5 and not self.first:
                raise Error("the target is in another line")
            return [0x48, t & 31] if op == "UNEXT" else [0x4E | t >> 4 & 1, COND[a[0].upper()] << 4 | t & 15]
        if op in ("NEXT", "NEXT2", "NEXT3"):
            two = lambda: [0x88, r(a[0], True), self.signed(self.value(a[1]) - self.pc - 3, 8, "offset")]
            far = lambda: [0xC8, r(a[0], True)] + list(self.signed(self.value(a[1]) - self.pc - 4, 16, "offset").to_bytes(2, "little"))
            return two() if op == "NEXT2" else far() if op == "NEXT3" else self.reach(two, far, 8, a[1])
        if op in ("INTR", "EXC", "SCF", "ENTER"):
            return [{"INTR": 0x49, "EXC": 0x4A, "SCF": 0x4D, "ENTER": 0x46}[op], self.unsigned(a[0], 5 if op == "SCF" else 8)]
        if op in ("ENTER2", "ENTER3"):
            n = int(op[-1])
            return [0x86 if n == 2 else 0xC6] + list(self.unsigned(a[0], 8 * n).to_bytes(n, "little"))
        if op in ("LIT8", "LIT16", "LIT24", "LITA"):
            n = {"LIT8": 1, "LIT16": 2}.get(op, 3)
            return [[0x40, 0x80, 0xC0][n - 1]] + list(self.signed(self.value(a[0]), 8 * n, "constant").to_bytes(n, "little"))
        if op == "LITX24":
            return [0xC7] + list(self.unsigned(a[0], 24).to_bytes(3, "little"))
        if op in ("SET", "SETB"):
            return [0x4B, COND[a[0].upper()] << 4 | (op == "SETB")]
        if op in ("SET2", "SETB2"):
            return [0x8B, r(a[0], True), COND[a[1].upper()] << 4 | (op == "SETB2")]
        if op == "TTAG":
            return [0x87, self.unsigned(a[0], 8), self.unsigned(a[1], 8)]
        if op[:-1] in MINMAX and op[-1] in "23":
            return [(0xA0 if op[-1] == "2" else 0xE0) + MINMAX.index(op[:-1])] + [r(x, True) for x in a[:int(op[-1])]]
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

    def line(self, source):
        t = strip(source)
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
        a = split(rest)
        op = op.upper()
        if op == ".ORG":
            self.pc = self.value(a[0])
        elif op == ".ALIGN":
            self.pc += -self.pc % self.value(a[0])
        elif op == ".RES":
            self.put(bytes(self.value(a[0])))
        elif op == ".INCBIN":
            self.put(a[0])
        elif op == ".CHAIN":
            self.chain = a[0]
        elif op == ".THREADS":
            self.closed.add(a[0])
            self.put(b"".join(struct.pack("<Q", x) for x in self.threads.get(a[0], [0] * THREADS)))
        elif op == "HEAD":
            self.head(a)
        elif op in (".BYTE", ".HALF", ".WORD", ".CELL"):
            n = {".BYTE": 1, ".HALF": 2, ".WORD": 4, ".CELL": 8}[op]
            self.put(b"".join((self.value(x) & (1 << 8 * n) - 1).to_bytes(n, "little") for x in a))
        elif op == ".ASCII":
            self.put(b"".join(text(x) if x[0] == '"' else bytes([self.value(x) & 255]) for x in a))
        elif op == "LIT":
            for k in range(len(self.lit(a[0]))):
                self.place(lambda: self.lit(a[0])[k])
        else:
            self.place(lambda: self.code(op, a))

    def head(self, a):
        """a FORTH word's header: xt, "NAME", flags, inl"""
        xt, name = a[0], text(a[1]).upper()
        flags, inl = (self.value(x) for x in (a[2:] + ["0", "0"])[:2])
        if not 0 < len(name) < 32 or not 0 <= inl < 32 or not 0 <= flags < 256:
            raise Error("a name has 1 to 31 characters, inl is 0 to 31, flags 0 to 255")
        if self.chain in self.closed:
            raise Error("a word behind .threads %s" % self.chain)
        newest = self.threads.setdefault(self.chain, [0] * THREADS)
        self.pc += -(self.pc + len(name) + 8) % 32
        t = thread(name)
        self.put(name + struct.pack("<IBBBB", newest[t], len(name), inl, flags, 0))
        newest[t] = self.pc
        self.heads.append((self.pc, name.decode("latin1"), flags, inl, self.chain))
        self.line(xt + ":")

    def check(self):
        """what INL says must be true: the RET behind these bytes, all in the first line"""
        for xt, name, _, inl, _ in self.heads:
            if inl and self.mem.get(xt + inl) != ONE["RET"]:
                sys.exit("%s: no RET behind its %d bytes" % (name, inl))

    def run(self, lines, listing=None):
        """two passes; again from the start as long as jumps are found that need their long form"""
        while True:
            known, out = len(self.far), []
            self.begin()
            self.passes(lines, out)
            if len(self.far) == known:
                break
        self.check()
        if listing is not None:
            listing.writelines(out)

    def passes(self, lines, out):
        known = len(self.far)
        for self.first in (True, False):
            self.pc, self.mem = 0, {}
            self.chain, self.threads, self.closed, self.heads = "FORTH", {}, set(), []
            for self.at, (n, text) in enumerate(lines):
                before = self.pc
                try:
                    if isinstance(text, bytes):
                        self.put(text)
                        text = "        ; %d bytes" % len(text)
                    else:
                        self.line(text)
                except (Error, KeyError, IndexError, ValueError) as e:
                    if len(self.far) > known:
                        return                     # a jump grew in this pass: run() begins again
                    sys.exit("line %s: %s\n    %s" % (n, e if isinstance(e, Error) else "what?", text.strip()))
                if not self.first:
                    code = " ".join("%02x" % self.mem[i] for i in range(before, min(self.pc, before + 8)) if i in self.mem)
                    out.append("%04x  %-24s %s\n" % (before, code, text.rstrip()))


def lines(name, defines=()):
    """the program's lines, as (where, text): files, macros, .rept and .ifdef worked out, local labels made names"""
    macros, used, scope = {}, [0], [""]

    def local(m):
        return "%s__%s" % (scope[0], m[2])

    def put(out, n, source):
        t = strip(source)
        m = re.match(r"(\w+):", t) or re.match(r"(?i:HEAD)\s+(\w+)\s*,", t)
        if m and "__" not in m[1]:
            scope[0] = m[1]
        out.append((n, outside(r"@(\w+)", local, source)))

    def expand(todo, out, folder):
        i, asked = 0, []                           # asked: for each open .ifdef, whether its lines count
        while i < len(todo):
            n, source = todo[i]
            i += 1
            w = strip(source).split(None, 1)
            op = w[0].lower() if w else ""
            rest = w[1] if w[1:] else ""
            if op in (".ifdef", ".ifndef"):
                asked.append((rest in defines) == (op == ".ifdef"))
            elif op in (".else", ".endif"):
                if not asked:
                    sys.exit("line %s: %s without .ifdef" % (n, op))
                was = asked.pop()
                if op == ".else":
                    asked.append(not was)
            elif not all(asked):
                pass
            elif op in (".macro", ".rept"):
                end, depth = {".macro": ".endm", ".rept": ".endr"}[op], 1
                block = []
                while True:
                    if i == len(todo):
                        sys.exit("line %s: %s without %s" % (n, op, end))
                    k = strip(todo[i][1]).split()[:1]
                    depth += (k == [op]) - (k == [end])
                    i += 1
                    if not depth:
                        break
                    block.append(todo[i - 1])
                if op == ".macro":
                    name, _, params = rest.partition(" ")
                    macros[name.upper()] = ([p.strip() for p in params.split(",") if p.strip()], block)
                else:
                    expand([(m, s.replace("#", str(k))) for k in range(int(rest)) for m, s in block], out, folder)
            elif op == ".include":
                expand(read(os.path.join(folder, rest.strip('"'))), out, os.path.dirname(os.path.join(folder, rest.strip('"'))))
            elif op == ".incbin":
                out.append((n, open(os.path.join(folder, rest.strip('"')), "rb").read()))
            else:
                label = re.match(r"(@{0,2}\w+:)\s*(.*)", strip(source))
                op, _, rest = (label[2] if label else strip(source)).partition(" ")
                if op.upper() not in macros:
                    put(out, n, source)
                    continue
                if label:
                    put(out, n, label[1])
                params, block = macros[op.upper()]
                given = split(rest)
                if len(given) != len(params):
                    sys.exit("line %s: %s has %d operands" % (n, op, len(params)))
                used[0] += 1
                tag = "m%d_" % used[0]
                with_ = dict(zip(params, given))
                body = [(n, outside(r"@@(\w+)|\b([A-Za-z_]\w*)\b", lambda m: "@" + tag + m[2] if m[2] else with_.get(m[3], m[3]), s))
                        for _, s in block]
                expand(body, out, folder)
        if asked:
            sys.exit(".ifdef without .endif")

    def read(path):
        short = os.path.basename(path)
        with open(path, encoding="utf8") as f:
            return [("%s:%d" % (short, n), s) for n, s in enumerate(f, 1)]

    out = []
    expand(read(name), out, os.path.dirname(name))
    return out


if __name__ == "__main__":
    args, defines = sys.argv[1:], {}
    while "-D" in args:
        i = args.index("-D")
        name, _, v = args[i + 1].partition("=")
        defines[name] = int(v.replace("$", "0x") or "1", 0)
        del args[i:i + 2]
    asm = Asm(defines)
    boot = args[2:] != ["--image"]
    if not boot:
        asm.top = image.HIGH - 1
    with open(args[1] + ".lst", "w", encoding="utf8") as f:
        asm.run(lines(args[0], defines), f)
    for bank in range(2 if boot else 0):
        with open("%s%d.hex" % (args[1], bank), "w") as f:
            for i in range(1024):
                a = 16 * i + 8 * bank
                f.write("%016x\n" % sum(asm.mem.get(a + k, 0) << 8 * k for k in range(8)))
    if not boot:
        first = min(asm.mem)
        try:
            img = image.make(bytes(asm.mem.get(a, 0) for a in range(first, max(asm.mem) + 1)), first)
        except ValueError as e:
            sys.exit("%s: %s" % (args[0], e))
        open(args[1] + ".img", "wb").write(img)
    print("%s: %d bytes, up to %04X" % (args[0], len(asm.mem), max(asm.mem)))
