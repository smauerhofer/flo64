# model.py: what alu.v and mul.v must give, worked out from ../isa.md in Python's
# integers (no bit tricks taken from the Verilog). Writes the test vectors:
#   build/alu.txt   op a b cin tmpl   y tmpl_y flags     (hex, a line a test)
#   build/mul.txt   sgn a b           p z n
# usage: python model.py [tests an operation]
import random
import sys

from alu_model import M, TOP, alu, signed

random.seed(64)
N = int(sys.argv[1]) if len(sys.argv) > 1 else 6000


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
