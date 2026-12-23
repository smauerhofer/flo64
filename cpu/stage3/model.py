# model.py: what alu.v and mul.v must give, worked out from ../isa.md in Python's
# integers (no bit tricks taken from the Verilog). Writes the test vectors:
#   build/alu.txt   op a b cin tmpl   y tmpl_y flags     (hex, a line a test)
#   build/mul.txt   sgn a b           p z n
# usage: python model.py [tests an operation]
import random
import sys

M = (1 << 64) - 1
TOP = 1 << 63
random.seed(64)
N = int(sys.argv[1]) if len(sys.argv) > 1 else 6000


def signed(x):
    return x - (1 << 64) if x & TOP else x


def fits(x):
    return -TOP <= x < TOP


def flags(v, y, c):
    return int(v) << 3 | (y >> 63) << 2 | int(y == 0) << 1 | int(c)


def alu(op, a, b, c, t):
    """y, tmpl_y (None: any), flags"""
    sa, sb = signed(a), signed(b)
    if op in (0, 1, 4):                                 # ADD ADC TADD
        k = c if op == 1 else 0
        y = (a + b + k) & M
        v = not fits(sa + sb + k)
        if op == 4:
            v = v or a % 4 != 0 or b % 4 != 0
        return y, None, flags(v, y, a + b + k > M)
    if op in (2, 3, 6, 12, 13):                         # SUB SBC TSUB RSB RSC
        if op >= 12:
            a, b, sa, sb = b, a, sb, sa
        k = 1 - c if op in (3, 13) else 0
        y = (a - b - k) & M
        v = not fits(sa - sb - k)
        if op == 6:
            v = v or a % 4 != 0 or b % 4 != 0
        return y, None, flags(v, y, a >= b + k)
    if op == 5:                                         # CSUB
        if a >= b:
            y = a - b
            return y, None, flags(not fits(sa - sb), y, 1)
        return a, None, flags(0, a, 0)
    if op == 7:                                         # DIVS
        r = c << 64 | a
        q = int(r >= b)
        d = (r - b if q else r) & M
        y = (d << 1 | t >> 63) & M
        return y, (t << 1 | q) & M, flags(0, y, d >> 63)
    if op in (8, 9, 10, 11):
        y = (a & b, a | b, a ^ b, a ^ M)[op - 8]
        return y, None, flags(0, y, c)
    if op == 14:                                        # MULS
        w = a + b if t & 1 else a
        y = w >> 1
        return y, (w & 1) << 63 | t >> 1, flags(0, y, c)
    if op == 15:                                        # TTAG: only Z counts
        mask, value = b & 255, b >> 8 & 255
        return None, None, 2 if a & mask == value & mask else 0
    if 16 <= op < 24:                                   # shifts, one place at a time
        kind, n = op - 16, b & 63
        y, v = a, 0
        if kind in (0, 2):
            v = not fits(sa << n)
        for _ in range(n):
            if kind == 0:
                c, y = y >> 63, y << 1 & M
            elif kind == 1:
                c, y = y & 1, y >> 1
            elif kind == 2:
                c, y = y >> 62 & 1, (y & TOP) | (y << 1 & (TOP - 1))
            elif kind == 3:
                c, y = y & 1, y >> 1 | (y & TOP)
            elif kind == 4:
                c, y = y >> 63, (y << 1 | y >> 63) & M
            elif kind == 5:
                c, y = y & 1, y >> 1 | (y & 1) << 63
            elif kind == 6:
                c, y = y >> 63, (y << 1 | c) & M
            else:
                c, y = y & 1, y >> 1 | c << 63
        return y, None, flags(v, y, c)
    y = 64 - a.bit_length() if op == 32 else bin(a).count("1")
    return y, None, flags(0, y, c)


EDGES = [0, 1, 2, 3, 4, 7, 8, M, M - 1, M - 3, TOP, TOP - 1, TOP + 1, TOP >> 1,
         0xFFFFFFFF, 0x100000000, 0x5555555555555555, 0xAAAAAAAAAAAAAAAA]


def number():
    k = random.randrange(8)
    if k == 0:
        return random.choice(EDGES)
    if k == 1:                                          # few bits
        return random.getrandbits(random.randint(1, 64))
    if k == 2:                                          # small negative
        return -random.getrandbits(random.randint(1, 63)) & M
    if k == 3:                                          # one bit, or all but one
        return (1 << random.randrange(64)) ^ random.choice((0, M))
    return random.getrandbits(64)


with open("build/alu.txt", "w") as f:
    def test(op, a, b, c, t):
        y, ty, fl = alu(op, a, b, c, t)
        mask = {7: 1, 14: 0, 15: 2}.get(op, 15)         # DIVS: only C; MULS: none; TTAG: Z
        f.write("%x %x %x %x %x %x %x %x %x %x\n" % (
            op, a, b, c, t, y or 0, int(y is None), ty or 0, int(ty is None), fl | mask << 4))

    for op in list(range(24)) + [32, 33]:
        for a in EDGES:
            for b in EDGES:
                for c in (0, 1):
                    test(op, a, b, c, number())
        if 16 <= op < 24:                               # every count
            for n in range(64):
                for c in (0, 1):
                    for _ in range(8):
                        test(op, number(), n | number() << 6 & M, c, 0)
        for _ in range(N):
            a, b = number(), number()
            if random.randrange(8) == 0:
                b = a
            if op == 15 and random.randrange(2):        # a tag that fits
                b = (b & ~0xFF00) | (a & 255) << 8
            test(op, a, b, random.randrange(2), number())

with open("build/mul.txt", "w") as f:
    def mtest(s, a, b):
        p = signed(a) * signed(b) if s else a * b
        p &= (1 << 128) - 1
        f.write("%x %x %x %x %x %x\n" % (s, a, b, p, p == 0, p >> 127))

    for s in (0, 1):
        for a in EDGES:
            for b in EDGES:
                mtest(s, a, b)
        for _ in range(4 * N):
            mtest(s, number(), number())

# the whole divisions and multiplies of isa.md, with the steps above
for _ in range(300):
    s = number() or 1
    hi, lo = random.randrange(s), number()
    t, c, tm = hi, 0, lo
    for _ in range(65):
        t, tm, fl = alu(7, t, s, c, tm)
        c = fl & 1
    assert (tm, (c << 64 | t) >> 1) == divmod(hi << 64 | lo, s)
    a, b, t = number(), number(), number()
    k, tm = t, b
    for _ in range(64):
        t, tm, _x = alu(14, t, a, 0, tm)
    assert t << 64 | tm == a * b + k
