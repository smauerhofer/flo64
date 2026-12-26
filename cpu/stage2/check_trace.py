# check_trace.py: goes through a trace of pipe_tb.v (or ../stage1/cpu_tb.v) one instruction after the other and does
# each one itself, as ../isa.md says. Every register, flag, store, address, exception and the
# way of the program must be the same.   python check_trace.py trace.txt output.txt
import collections
import sys

sys.path.insert(0, sys.path[0] + "/../stage3")
from alu_model import M, TOP, alu, signed                                      # noqa: E402
sys.path.insert(0, sys.path[0] + "/../fpu")
import fp_model                                                                # noqa: E402

W = 0xFFFFFFFF
T, S, R, L, PC = 0x20, 0x21, 0x22, 0x23, 0x27
FILE = set(range(32)) | {T, S, R, L}
BANKED = {0x30: ("p", 0), 0x32: ("r", 0), 0x38: ("p", 1), 0x3A: ("r", 1)}
OUT = {0x24, 0x25, 0x26, 0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x2D, 0x2E, 0x2F, 0x34, 0x35, 0x36, 0x37,
       0x3C, 0x3D, 0x3E, 0x3F} | set(BANKED)


class Bad(Exception):
    pass


def sext(v, bits):
    return ((v ^ 1 << bits - 1) - (1 << bits - 1)) & M


def never(k):
    """what cpu_tb.v's memory has in cell k if nobody has written it"""
    return k * 0x9E3779B97F4A7C15 & M


class Memory:
    """cells with a mask of the bits that are known. ../stage2/pipe_tb.v: 4096 cells, all known.
    ../stage1/cpu_tb.v (whole): all addresses, and what lies below a stack pointer may be lost"""
    def __init__(self, whole):
        self.whole, self.c = whole, {}

    def get(self, a):
        k = a >> 3
        if not self.whole:
            return self.c.get(k & 4095, ((k & 4095) * 0x0101010101010101 & M, M))
        if a >> 30 == 1:                                  # a device
            return 0, 0
        return self.c.get(k, (never(k), M))

    def put(self, a, size, v):
        m = (1 << (8 << size)) - 1 << 8 * (a & 7)
        old, known = self.get(a)
        self.c[a >> 3 if self.whole else a >> 3 & 4095] = (old & ~m | v << 8 * (a & 7), known | m)

    def lose(self, a):
        if self.whole and a >= 0:
            self.c[a >> 3] = (0, 0)


class Cpu:
    whole, lock = False, True

    def __init__(self):
        self.g = {k: 0 for k in FILE}
        self.p, self.r = [0, 0], [0, 0]
        self.fp = self.lsp = self.tmpl = self.tmph = self.eaddr = 0
        self.lim = [0] * 12                   # as limits.v: 4 of each bank, LSPL LSPH HLIM VEC
        self.f = self.e = self.i = self.level = 0
        self.mem = Memory(self.whole)
        self.low = [M] * 5                    # the lowest cell a stack pointer has used since it was set
        self.fst = 0
        self.late = []                        # the FPU's results of this instruction: register, value
        self.hw, self.fn = 0, 0               # from the trace: what was loaded, the exception

    def save(self):
        return dict(self.g), self.p[:], self.r[:], self.fp, self.lsp, self.tmpl, self.tmph, \
            self.lim[:], self.f, self.e, self.i, self.level, self.low[:], self.fst

    def restore(self, s):
        self.g, self.p, self.r, self.fp, self.lsp, self.tmpl, self.tmph, self.lim, self.f, \
            self.e, self.i, self.level, self.low, self.fst = s

    def st(self):
        return self.f | self.e << 4 | self.i << 5 | self.level << 6

    # ---- registers by selector
    def get(self, s):
        if s in FILE:
            return self.g[s]
        if s == PC:
            return self.next
        if s in BANKED:
            k, b = BANKED[s]
            return getattr(self, k)[b ^ self.i]
        if s >= 0x34:
            return self.lim[(s & 3) + 4 * ((s >> 3 & 1) ^ self.i)]
        return {0x24: self.eaddr, 0x25: self.fst, 0x26: self.fp, 0x28: self.tmpl, 0x29: self.tmph, 0x2A: self.st(),
                0x2B: self.lim[10], 0x2C: self.lim[11], 0x2D: self.lsp, 0x2E: self.lim[8],
                0x2F: self.lim[9]}[s]

    def put(self, s, v):
        if s in FILE:
            self.g[s] = v
        elif s == PC:
            self.to = v & W
        elif s in BANKED:
            k, b = BANKED[s]
            getattr(self, k)[b ^ self.i] = v & W
            self.moved(k, b ^ self.i)
        elif s >= 0x34:
            self.lim[(s & 3) + 4 * ((s >> 3 & 1) ^ self.i)] = v & W
        elif s == 0x25:
            self.fst = v & 0x1F1F
        elif s == 0x28:
            self.tmpl = v
        elif s == 0x29:
            self.tmph = v
        elif s == 0x2A:
            self.f = v & 15
        elif s == 0x26:
            self.fp = v & W
        elif s == 0x2D:
            self.lsp = v & W
            self.moved("l", 0)
        else:
            k = {0x2B: 10, 0x2C: 11, 0x2E: 8, 0x2F: 9}[s]
            self.lim[k] = v & (W if k != 11 else 0xFFFFF800)

    # ---- memory: accesses are noted, and checked before anything counts
    def read(self, a, size=3, sign=0, stack=False):
        self.acc.append((a, 1 << size, stack, False))
        v, known = self.mem.get(a & M)
        m, n = (1 << (8 << size)) - 1, 8 * (a & 7)
        v = v >> n & m & known >> n | self.hw & m & ~(known >> n)
        return sext(v, 8 << size) if sign else v

    def moved(self, k, bank):
        if not self.adj:
            self.low[self.cache(k, bank)] = M

    @staticmethod
    def cache(k, bank):
        return 2 if k == "l" else ("p", "r").index(k) + 3 * bank

    def used(self, k, a, push=False):
        c = self.cache(k, self.i)
        self.low[c] = min(self.low[c], a)
        if push and a & 24 == 24:                         # a new line is not read
            self.lost += [a - 8, a - 16, a - 24]

    def write(self, a, v, size=3, stack=False):
        self.acc.append((a, 1 << size, stack, True))
        m = (1 << (8 << size)) - 1
        self.st_.append((a, size, v & m))

    def limit(self, low, high, new):
        """new: the pointer after a push (low) or pop (high), without a wrap"""
        lim, n = (low, 0) if low is not None else (high, 1)
        k = self.lim[lim]
        if k & 1 and ((new >> 3) < (k >> 3) if n == 0 else (new >> 3) > (k >> 3)):
            self.lx.append({0: 8, 1: 9, 2: 10, 3: 11, 8: 12, 9: 13}[lim if lim > 7 else lim & 3])

    def ptr(self, k):
        return self.lsp if k == "l" else getattr(self, k)[self.i]

    def setptr(self, k, v):
        if k == "l":
            self.lsp = v & W
        else:
            getattr(self, k)[self.i] = v & W

    def lims(self, k):
        return (8, 9) if k == "l" else ({"p": 0, "r": 2}[k] + 4 * self.i, {"p": 1, "r": 3}[k] + 4 * self.i)

    def push(self, k, v, check=True):
        p = self.ptr(k)
        if check:
            self.limit(self.lims(k)[0], None, p - 8)
        self.write(p, v, stack=True)
        self.used(k, p, True)
        self.setptr(k, p - 8)

    def pop(self, k):
        p = self.ptr(k)
        self.limit(None, self.lims(k)[1], p + 8)
        self.setptr(k, p + 8)
        self.used(k, p + 8 & W)
        return self.read(p + 8 & W, stack=True)

    # ---- the ALU with flags
    def op(self, o, a, b, mask=15):
        y, t, f = alu(o, a, b, self.f & 1, self.tmpl)
        self.f = self.f & ~mask | f & mask
        return y

    def cond(self, c, t):
        c_, z, n, v = (self.f >> i & 1 for i in range(4))
        return [z, not z, c_, not c_, n, not n, v, not v, c_ and not z, not c_ or z, n == v, n != v,
                not z and n == v, z or n != v, True, t == 0][c]

    # ================================================================ one instruction
    def run(self, pc, w, inj):
        """the exception it raises, or None; the state is changed only without one"""
        old, self.late = self.save(), []
        self.acc, self.st_, self.lx, self.steps, self.heap = [], [], [], 1, False
        n = (w >> 6 & 3) + 1
        self.next = (pc + n if pc % 32 + n <= 32 else (pc // 32 + 1) * 32) & W
        self.to, self.pc, self.vector = None, pc, False
        self.lost, self.adj = [], w & 255 in (0x44, 0x8A)
        x = self.go(w & 255, w >> 8 & 255, w >> 16 & 255, w >> 24, inj)
        if x is None:
            x = self.check()
        if x is None:
            for a in self.lost:
                self.mem.lose(a)
            for a, size, v in self.st_:
                self.mem.put(a, size, v)
            self.at = self.next if self.to is None else self.to
            return None
        self.restore(old)
        self.at = pc
        if self.vector:                                   # an INTR or EXC that fails
            self.at, self.e = self.lim[11], 0
        elif x in (2, 3, 7, 14):
            self.eaddr = self.bad
        return x

    def check(self):
        if self.lx:
            return self.lx[0]
        if self.heap:
            return 4
        for a, size, stack, store in self.acc:
            if a % size:
                self.bad = a & M
                return 2
        for a, size, stack, store in self.acc:
            a &= M
            ok = a < 0x40000000 or (0x70000000 <= a < 0x70200000 and not stack)
            if not ok or store and a < 0x10000 and self.lock:
                self.bad = a
                return 3
        for a, size, stack, store in self.acc:
            if self.whole and store and a >> 30 and self.fn in (7, 14):      # the device had no room
                self.bad = a
                return 14 if a >> 12 == 0x7000F else 7
        return None

    def fpu(self, d, op, a, b=0, c=0):
        """an operation of the FPU into register d (None: FCMP); the exception, or None"""
        v, fl = fp_model.calc(op, a, b, c)
        on = fl & self.fst >> 8
        if on:
            return 15 + on.bit_length()
        self.fst |= fl
        if d is None:
            self.f = v
        else:
            self.g[d] = v
            if op not in (1, 2, 21, 22):
                self.late.append((d, v))

    def division(self, d, n, a, b):
        if b == 0:
            return 6
        q, r = fp_model.intdiv(n, a, b)
        for x, v in ((S, r), (T, q)) if n & 8 else ((d, r if n & 1 else q),):
            self.g[x] = v
            self.late.append((x, v))

    def floating(self, o, b1, b2, b3):
        g = self.g
        lo1, lo2, lo3, opx, num = b1 & 63, b2 & 63, b3 & 63, b1 >> 6, b1 >> 6 << 2 | b2 >> 6
        x = None
        if o == 0x5A:
            if b1 < 10:
                x = self.fpu(T, b1, g[T])
            elif 16 <= b1 < 23:
                x = self.fpu(None if b1 == 20 else T, b1, g[S], g[T])
                if x is None and b1 != 20:
                    g[S] = self.pop("p")
        elif o == 0x5B:
            if b1 < 6 or b1 in (8, 10, 12):
                x = self.division(T, b1, g[S], g[T])
                if x is None and b1 < 6:
                    g[S] = self.pop("p")
        else:
            d, p, q = (lo1, lo1, lo2) if o < 0xC0 else (lo1, lo2, lo3)
            if o == 0xF4:
                self.steps = 2
            if not {d, p, q} <= FILE:
                return None
            if o & 15 < 4 and opx == 0:
                x = self.fpu(d, 16 + (o & 3), g[p], g[q])
            elif o == 0xB4 and opx == 0:
                x = self.fpu(None, 20, g[p], g[q])
            elif o == 0xF4 and opx < 3:
                x = self.fpu(d, 24 + opx, g[p], g[q], g[d])
            elif o & 15 == 5 and opx < 2:
                x = self.fpu(d, 21 + opx, g[p], g[q])
            elif o == 0xB6 and num < 10:
                x = self.fpu(d, num, g[q])
            elif o in (0xB7, 0xF6) and num < 6:
                x = self.division(d, num, g[p], g[q])
        return x

    def go(self, o, b1, b2, b3, inj):
        g = self.g
        t, s, r = g[T], g[S], g[R]
        lo1, lo2, lo3 = b1 & 63, b2 & 63, b3 & 63
        opx = b1 >> 6
        if o in (0, 0x3C):
            if o:
                self.to = (self.pc // 32 + 1) * 32 & W
        # ---- stacks
        elif o == 1:
            self.to = r & W; g[R] = self.pop("r")
        elif o == 2:
            self.push("p", s); g[S] = t
        elif o == 3:
            g[T] = s; g[S] = self.pop("p")
        elif o == 4:
            g[S], g[T] = t, s
        elif o == 5:
            self.push("p", s); g[S], g[T] = t, s
        elif o == 6:
            self.push("p", s)
        elif o == 7:
            g[S] = self.pop("p")
        elif o == 8:
            self.push("p", t)
        elif o == 9:
            g[T] = self.pop("p")
        elif o in (0xA, 0xC, 0x3A, 0x38):
            self.push("r", r); g[R] = {0xA: t, 0xC: s, 0x3A: r, 0x38: self.st()}[o]
        elif o == 0xB:
            g[T] = r; g[R] = self.pop("r")
        elif o == 0xD:
            g[S] = r; g[R] = self.pop("r")
        elif o == 0x3B:
            g[R] = self.pop("r")
        elif o == 0x39:
            self.f, self.e = r & 15, r >> 4 & 1; g[R] = self.pop("r")
        elif o in (0xE, 0xF):                             # the deepest cell changes in place
            self.steps = 2
            p = self.ptr("p")
            a = self.pop("p")
            self.setptr("p", p)
            self.write(p + 8 & W, s if o == 0xE else t, stack=True)
            self.used("p", p + 8 & W, True)
            g[S], g[T] = (t, a) if o == 0xE else (a, s)
        elif o in (0x46, 0x86, 0xC6):
            n = b1 | (b2 << 8 if o > 0x46 else 0) | (b3 << 16 if o > 0x86 else 0)
            p = self.ptr("r")
            self.limit(self.lims("r")[0], None, p - 8 - 8 * n)
            self.write(p, r, stack=True)
            self.used("r", p, True)
            g[R] = self.fp
            self.fp = p - 8 & W
            self.setptr("r", p - 8 - 8 * n)
        elif o == 0x30:
            f = self.fp
            self.limit(None, self.lims("r")[1], f + 8)
            self.setptr("r", f + 8)
            self.fp = r & W
            self.used("r", f + 8 & W)
            g[R] = self.read(f + 8 & W, stack=True)
        elif o == 0x4D:
            self.scf = b1 if b1 < 32 else 0
        # ---- arithmetic
        elif o in (0x10, 0x11, 0x12, 0x13, 0x18, 0x19, 0x1A, 0x32, 0x33):
            g[T] = self.op({0x18: 8, 0x19: 9, 0x1A: 10, 0x32: 4, 0x33: 6}.get(o, o & 3), s, t)
            g[S] = self.pop("p")
        elif o == 0x14:
            g[T] = self.op(5, t, s)
        elif o in (0x15, 0x1D):
            y, k, f = alu(7 if o == 0x15 else 14, t, s, self.f & 1, self.tmpl)
            g[T], self.tmpl = y, k
            if o == 0x15:
                self.f = self.f & 14 | f & 1
        elif o in (0x16, 0x17):
            p = s * t if o == 0x16 else signed(s) * signed(t)
            g[S], g[T] = p >> 64 & M, p & M
            self.f = self.f & 9 | (p == 0) << 1 | (p >> 127 & 1) << 2
        elif o == 0x1B:
            g[T] = self.op(11, t, 0)
        elif o == 0x1C:
            g[T] = self.op(2, 0, t)
        elif o == 0x1E:
            self.op(2, s, t)
        elif 0x20 <= o < 0x28:                            # ASL ASR LSL LSR ROL ROR ROLC RORC
            g[T] = self.op(16 + [2, 3, 0, 1, 4, 5, 6, 7][o & 7], t, 1)
        elif o in (0x58, 0x59):
            g[T] = self.op(16 + 4 * (o & 1) + opx, t, lo1)
        elif 0x28 <= o < 0x2C:
            g[T] = self.op(2 * (o & 1), t, 8 if o & 2 else 1)
        elif o == 0x44:
            if self.dst(lo1):
                self.put(lo1, self.op(2 * (b1 >> 7), self.get(lo1), 8 if b1 & 64 else 1))
        elif o == 0x8A:
            if b1 < 128 and self.dst(lo1) and lo1 != PC:
                old = self.f
                v = self.get(lo1)
                y = self.op(2 if b1 & 64 else 0, v, sext(b2, 8))
                if not b1 & 64:
                    self.put(lo1, y)
        elif 0x50 <= o < 0x58 or 0x90 <= o < 0x98 or 0xD0 <= o < 0xD8:
            k = o & 7
            if o < 0x58:
                d, x, y = (T, T, lo1) if b1 & 64 else (lo1, lo1, T)
                ok = b1 < 128
            else:
                d, x, y = (lo1, lo1, lo2) if o < 0xD0 else (lo1, lo2, lo3)
                ok = opx == 0
            ok = ok and self.dst(d) and self.src(x) and self.src(y) and not (x in OUT and y in OUT)
            if o == 0xD7:
                ok = ok and d != PC
                self.steps = 1 if d in FILE else 2
            if ok:
                v = self.op([0, 1, 2, 3, 8, 9, 10, 2][k], self.get(x), self.get(y))
                if k != 7:
                    self.put(d, v)
                elif o == 0xD7:
                    self.put(d, self.f)
        elif 0x98 <= o < 0xA0 or 0xD8 <= o < 0xE0:
            d, x, y = (lo1, lo1, lo2) if o < 0xD0 else (lo1, lo2, lo3)
            if opx == 0 and {d, x, y} <= FILE:
                g[d] = self.op(16 + [0, 1, 3, 4, 5, 2, 6, 7][o & 7], g[x], g[y])
        elif 0xA0 <= o < 0xA4 or 0xE0 <= o < 0xE4:
            self.steps = 2
            d, x, y = (lo1, lo1, lo2) if o < 0xD0 else (lo1, lo2, lo3)
            if opx == 0 and {d, x, y} <= FILE:
                a, b = g[x], g[y]
                self.op(2, a, b)
                key = signed if o & 2 == 0 else int
                g[d] = max(a, b, key=key) if o & 1 else min(a, b, key=key)
        elif o == 0x89:
            self.steps = 2 if opx == 0 else 1
            if opx < 3 and {lo1, lo2} <= FILE:
                v = g[lo2]
                if opx == 0:
                    self.op(2, v, 0)
                    g[lo1] = abs(signed(v)) & M
                else:
                    y = 64 - v.bit_length() if opx == 1 else bin(v).count("1")
                    g[lo1] = y
                    self.f = self.f & 9 | (y == 0) << 1
        elif o == 0x87:
            self.f = self.f & 13 | (t & b1 == b2 & b1) << 1
        # ---- constants and moves
        elif o == 0x40:
            g[T] = sext(b1, 8)
        elif o == 0x80:
            g[T] = sext(b1 | b2 << 8, 16)
        elif o == 0xC0:
            g[T] = sext(b1 | b2 << 8 | b3 << 16, 24)
        elif o == 0xC7:
            g[T] = (t << 24 | b1 | b2 << 8 | b3 << 16) & M
        elif o == 0x4C:
            d, x = (T, lo1) if b1 & 64 else (lo1, T)
            if b1 < 128 and self.dst(d) and self.src(x):
                self.put(d, self.get(x))
        elif o == 0x8C:
            if not b1 & 64 and self.dst(lo1):
                if b1 & 128:
                    self.put(lo1, sext(b2, 8))
                elif self.src(lo2):
                    self.put(lo1, self.get(lo2))
        elif o in (0x4B, 0x8B):
            d, k = (T, b1) if o == 0x4B else (b1, b2)
            if k & 14 == 0 and d in FILE:
                g[d] = (1 if k & 1 else M) if self.cond(k >> 4, g[d]) else 0
        # ---- loads and stores
        elif o in (0x84, 0x85, 0xC4, 0xC5):
            size, sign = opx, b2 >> 7
            ok = lo1 in FILE and not (sign and (size == 3 or o & 1))
            if o < 0x90:
                ok = ok and not b2 & 64 and (lo2 in FILE or lo2 in (PC, 0x30, 0x32, 0x26, 0x2D))
                a = self.get(lo2) if ok else 0
            else:
                ok = ok and self.src(lo2)
                if b2 & 64:
                    off = sext(b3, 8) << size
                else:
                    ok = ok and self.src(lo3) and lo3 != PC and not (lo2 in OUT and lo3 in OUT)
                    ok = ok and not (o & 1 and lo2 in FILE and lo3 in FILE)
                    off = self.get(lo3) if ok else 0
                a = self.get(lo2) + off & M if ok else 0
            if ok and o & 1:
                self.write(a, g[lo1], size)
            elif ok:
                g[lo1] = self.read(a, size, sign)
        # ---- jumps
        elif o in (0x42, 0x82, 0xC2, 0xCA, 0x43, 0x83, 0xC3, 0xCB):
            v = {0: sext(b1, 8), 1: 0, 2: sext(b1 | b2 << 8, 16), 3: sext(b1 | b2 << 8 | b3 << 16, 24)}[o >> 6 if o != 0x42 and o != 0x43 else 0]
            if not o & 1:
                self.push("r", r); g[R] = self.next
            self.to = (self.pc // 32 * 32 + 32 * v if o >= 0xCA else self.next + v) & W
        elif o in (0x4E, 0x4F):
            if self.cond(b1 >> 4, t):
                self.to = self.pc // 32 * 32 + 16 * (o & 1) + (b1 & 15)
        elif o in (0x81, 0xC1):
            v = sext(b1 & 15 | b2 << 4, 12) if o == 0x81 else sext(b1 & 15 | b2 << 4 | b3 << 12, 20)
            if self.cond(b1 >> 4, t):
                self.to = self.next + v & W
        elif o == 0x1F:
            self.to, g[R] = r & W, self.next
        elif o in (0x48, 0x88, 0xC8):
            k, v = {0x48: (R, 0), 0x88: (b1, sext(b2, 8)), 0xC8: (b1, sext(b2 | b3 << 8, 16))}[o]
            to = self.pc // 32 * 32 + b1 if o == 0x48 else self.next + v & W
            if (b1 < 32 if o == 0x48 else k in FILE):
                if g[k]:
                    g[k] -= 1
                    self.to = to
                elif k == R:
                    g[R] = self.pop("r")
        # ---- interrupts
        elif o in (0x49, 0x4A):
            self.vector = True
            back = self.next if o == 0x49 and not inj else self.pc
            v = self.st() << 32 | back
            if inj and o == 0x49:
                k = b1 - 64
                if not self.e or 64 - k <= self.level:
                    raise Bad("an interrupt that must not come")
                self.e, self.i, self.level = 0, 1, 64 - k
            self.push("r", r, check=False)
            g[R] = v
            self.to = self.lim[11] + 8 * b1 & W
        elif o == 0x36:
            self.to = r & W
            g[R] = self.pop("r")
            self.f, self.e, self.i, self.level = r >> 32 & 15, r >> 36 & 1, r >> 37 & 1, r >> 38 & 127
        elif o == 0x37:
            pass
        elif o in (0x5A, 0x5B) or 0xB0 <= o < 0xB8 or 0xF0 <= o < 0xF7:
            return self.floating(o, b1, b2, b3)
        elif o == 0x7F:
            if b1 < 8:
                self.f = self.f & ~(1 << (b1 >> 1)) | (b1 & 1) << (b1 >> 1)
            elif b1 < 10:
                self.e = b1 & 1
        # ---- Lisp
        elif o in (0x2C, 0x2D):
            g[T] = self.read(t + (7 if o & 1 else -1) & M)
        elif o in (0x2E, 0x2F):
            self.write(t + (7 if o & 1 else -1) & M, s)
        elif o == 0x31:
            self.steps = 4
            a = g[L]
            g[S] = self.pop("p")
            pop = self.acc.pop()
            self.heap = a > self.lim[10]
            self.write(a - 1 & M, s)
            self.write(a + 7 & M, t)
            self.acc = [(a - 1 & M, 16, False, True), pop]
            g[S] = self.mem_with(pop[0])
            g[T], g[L] = a, a + 16 & M
        elif o == 0x34:
            self.steps = 2
            self.push("l", t)
            g[T], g[S] = s, self.pop("p")
            g[S] = self.mem_with(self.acc[-1][0])
        elif o == 0x35:
            self.steps = 2
            self.push("p", s)
            g[S], g[T] = t, self.pop("l")
            g[T] = self.mem_with(self.acc[-1][0])
        else:
            return 1
        return None

    def mem_with(self, a):
        """the cell at a, after the stores of this instruction"""
        v, known = self.mem.get(a)
        if a in self.lost and self.whole:                 # the stacks overlap: it is below the cell that
            known = 0                                     # the first step has pushed
        v = v & known | self.hw & ~known
        for b, size, x in self.st_:
            if b >> 3 == a >> 3 or not self.whole and (b ^ a) >> 3 & 4095 == 0:
                v = x
        return v

    def src(self, s):
        return s in FILE or s == PC or s in OUT

    def dst(self, s):
        return self.src(s) and s != 0x24


def unpack(z):
    """execute's registers from the trace, the last one first"""
    got = []
    for bits in [32] * 12 + [64, 64] + [32] * 6 + [13]:
        got.append(z & (1 << bits) - 1)
        z >>= bits
    return got


def after_reset(v, bad):                                  # (the memory of cpu_tb.v is new too)
    """what a reset leaves alone is taken as it is (the instructions under way are lost)"""
    cpu = Cpu()
    z = unpack(v[0])
    if any(z[:12]) or z[20] or v[1] or any(v[34:38]):
        bad("a register that a reset should clear")
    cpu.tmph, cpu.tmpl, cpu.lsp, cpu.fp, cpu.r[1], cpu.p[1], cpu.r[0], cpu.p[0] = z[12:20]
    cpu.g.update(zip(range(32), v[2:34]))
    return cpu, dict(cpu.g)


def main(name, five):
    Cpu.whole = five
    cpu, hw = Cpu(), {k: 0 for k in FILE}
    at, pend, seen, exc, ints, n, spec = 0, None, collections.Counter(), collections.Counter(), 0, 0, 0
    f = open(name)
    rows = []
    drops, dropped = {}, 0
    results, late, early, nfp = {}, {}, {}, 0         # of the FPU: in the trace; awaited; before their instruction
    for line in f:
        if line[:4] == "LOCK":
            Cpu.lock = line.split()[1] == "1"
            continue
        if line[:4] == "DROP":                            # a line of a stack cache, of the next row's instruction
            drops.setdefault(len(rows), []).append([int(x, 16) for x in line.split()[1:]])
            continue
        if line[:2] == "FP":                              # a result of the FPU, in the register now
            results.setdefault(len(rows), []).append([int(x, 16) for x in line.split()[1:]])
            continue
        v = [int(x, 16) for x in line.replace("RESET", "").replace("x", "5").replace("X", "5").split()]
        rows.append((line, v))
    k = 0
    while k < len(rows):
        line, v = rows[k]
        pc, w, step, inj, fault, fn = v[:6]
        if line[0] == "R":
            pc = w = step = inj = fault = fn = 0

        def bad(what):
            print("%s, line %d: %s\n  pc %08x instruction %08x (bytes %s) inj %d step %d fault %d %d" % (
                name, k + 1, what, pc, w, " ".join("%02x" % (w >> 8 * i & 255) for i in range(4)),
                inj, step, fault, fn))
            sys.exit(1)
        if line[0] == "R":
            cpu, hw = after_reset(v, bad)
            at, pend = 0, None
            late.clear()
            early.clear()
            k += 1
            continue
        if five and pend is None and at >> 30:            # nothing is there: exception 5
            pend = 5
            exc[5] += 1
        if pc != at:
            bad("the program should be at %08x" % at)
        if step:
            bad("a first step is missing")
        if pend is not None and (not inj or w & 255 != 0x4A or w >> 8 != pend):
            bad("EXC %d should come here" % pend)
        if pend is None and inj and w & 255 == 0x4A:
            bad("an EXC without a reason")
        if v[18] != cpu.eaddr:                           # as the instructions before left it
            bad("EADDR is %x, not %x" % (v[18], cpu.eaddr))
        pend, cpu.scf, cpu.fn = None, 0, fault and fn

        def arrived(i):
            for r, x in results.get(i, []):
                if r in late:
                    if late.pop(r) != x:
                        bad("the FPU's result for %02x: %016x is wrong" % (r, x))
                    hw[r] = x
                elif r in early:
                    bad("two results for %02x" % r)
                else:
                    early[r] = x
        arrived(k)
        mine, gone = [], []
        for i in range(4):                                # its steps
            if k + i < len(rows) and rows[k + i][0][0] != "R" and rows[k + i][1][2] == i:
                mine.append(rows[k + i][1])
                gone += drops.get(k + i, [])
                if i:
                    arrived(k + i)
            else:
                break
        cpu.hw = ([u[8] for u in mine if len(u) > 19 and u[19]] or [0])[0]
        for c, line, a in gone:
            for i in range(4):
                cpu.mem.lose(line + 8 * i)
        try:
            x = cpu.run(pc, w, inj)
        except Bad as e:
            bad(e.args[0])
        n += 1
        at = cpu.at
        # it may drop only a line with popped cells: below the stack, but where it has been
        for c, line, a in gone:
            dropped += 1
            if x is not None or line + 32 > (a & ~31) or line < (cpu.low[c] & ~31) \
                    or a not in [z[0] for z in cpu.acc if z[2]]:
                bad("stack cache %d drops the line at %x for %x; its stack was used from %x on" % (c, line, a, cpu.low[c]))
            for i in range(4):
                cpu.mem.lose(line + 8 * i)
        seen[w & 255] += 1
        if x is not None and w & 255 == 0xF4 and not fault:   # FMA3 finds it in its second step
            if len(mine) < 2:                                 # (a reset came between, or the end)
                k += 1
                continue
            k, fault, fn = k + 1, mine[1][4], mine[1][5]
        if x is not None:
            exc[x] += 1
            if not cpu.vector:
                pend = x
            else:
                spec += 1
            if x == 1:                                   # it went through as a NOP
                if fault or v[6] or v[9] or v[12]:
                    bad("an undefined opcode does something")
            elif not fault or fn != x:
                bad("exception %d should come" % x)
            k += 1
            continue
        if fault:
            bad("exception %d without a reason" % fn)
        ints += inj and w & 255 == 0x49
        for r, x in cpu.late:
            nfp += 1
            if r in late:
                bad("%02x is awaited already" % r)
            if r in early:
                if early.pop(r) != x:
                    bad("the FPU's result for %02x is wrong, not %016x" % (r, x))
                hw[r] = x
            else:
                late[r] = x
        if early:
            bad("a result of the FPU for %02x that nobody wants" % list(early)[0])
        stores, scf = [], 0
        for i in range(cpu.steps):
            if k + i >= len(rows) or rows[k + i][0][0] == "R":
                break                                     # the end, or a reset between two steps
            u = rows[k + i][1]
            if u[1] != w or u[2] != i or u[4]:
                bad("step %d is missing" % i)
            if u[9] and T + u[10] in late or u[6] and u[7] in late:
                bad("a register is written while the FPU's result is on its way")
            if u[9]:
                hw[T + u[10]] = u[11]
            if u[6]:
                hw[u[7]] = u[8]
            if u[12]:
                stores.append((u[13], u[14], u[15]))
            scf |= u[16]
        else:
            i = -1
        if i >= 0:
            k += i
            continue
        for s in FILE:
            if s not in late and hw[s] != cpu.g[s]:
                bad("register %02x is %016x, not %016x" % (s, hw[s], cpu.g[s]))
        if stores != cpu.st_:
            bad("stores %s, not %s" % (stores, cpu.st_))
        if scf != cpu.scf:
            bad("SCF")
        got = unpack(u[17])
        want = cpu.lim[::-1] + [cpu.tmph, cpu.tmpl, cpu.lsp, cpu.fp, cpu.r[1], cpu.p[1], cpu.r[0],
                                cpu.p[0], cpu.st()]
        names = "VEC HLIM LSPH LSPL iRSPH iRSPL iPSPH iPSPL RSPH RSPL PSPH PSPL TMPH TMPL LSP FP " \
                "RSP1 PSP1 RSP0 PSP0 ST".split()
        for a, b, c in zip(names, got, want):
            if b != c:
                bad("%s is %x, not %x" % (a, b, c))
        k += cpu.steps
    print("%s: ok, %d instructions, %d opcodes, exceptions %s, %d interrupts, %d to entry 0, %d results of the FPU" % (
        name.split("/")[-1], n, len(seen), " ".join("%d:%d" % i for i in sorted(exc.items())), ints, spec, nfp))


said = open(sys.argv[2]).read()                          # what the simulation itself found
if "HANGS" in said or "WRONG" in said or "decode:" in said or "lines" not in said:
    print(said[:2000])
    sys.exit(1)
main(sys.argv[1], len(sys.argv) > 3)          # a third argument: with exception 5
