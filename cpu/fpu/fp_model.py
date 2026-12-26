# fp_model.py: what the FPU and the divider must give, exact to the last bit, with whole numbers only.
# calc(op, a, b, c) -> value, flags; the op's numbers as in fpu.v. intdiv(n, a, b) -> quotient, remainder.
#   python fp_model.py            checks the model itself against this computer's floats
#   python fp_model.py seed count > file     tests for fpu_tb.v: op a b c result flags second
import math
import random
import struct
import sys

M = (1 << 64) - 1
NAN, INF, ONE = 0x7FF8 << 48, 0x7FF << 52, 0x3FF << 52
NX, UF, OF, DZ, NV = 1, 2, 4, 8, 16
F64, F32 = (53, -1074, 1024), (24, -149, 128)


def signed(v):
    return v - (1 << 64) if v >> 63 else v


def is_nan(x):
    return x & ~(1 << 63) > INF


def is_sig(x):
    return is_nan(x) and not x >> 51 & 1


def parts(x):
    """a finite float = (-1)^s * m * 2^e"""
    s, e, f = x >> 63, x >> 52 & 0x7FF, x & (1 << 52) - 1
    return s, (f | 1 << 52 if e else f), (e or 1) - 1075


def pack(s, m, e, fmt=F64, sticky=False):
    """(-1)^s * m * 2^e, a little more with sticky, rounded to the nearest"""
    p, low, high = fmt
    width = 64 if p == 53 else 32
    sign = s << width - 1
    if m == 0 and not sticky:
        return sign, 0
    if sticky:                                            # far below everything that counts
        m, e = m << 200 | 1, e - 200
    last = max(m.bit_length() + e - p, low)               # the exponent of the last bit that stays
    n = last - e
    tiny = m.bit_length() + e < low + p
    if n <= 0:
        q, inexact = m << -n, False
    else:
        q, r = m >> n, m & (1 << n) - 1
        inexact, half = r != 0, 1 << n - 1
        q += r > half or r == half and q & 1
    if q.bit_length() + last > high:
        return sign | ((1 << width - p) - 1 << p - 1), OF | NX
    exp = last - low
    return sign | (exp << p - 1) + q, (NX if inexact else 0) | (UF if tiny and inexact else 0)


def muladd(a, b, c, minus_p=0, minus_c=0, only_mul=False):
    sp = (a ^ b) >> 63 ^ minus_p
    sc = sp if only_mul else c >> 63 ^ minus_c
    x, y, z = (v & ~(1 << 63) for v in (a, b, c))
    bad = is_sig(a) or is_sig(b) or is_sig(c) or x == INF and y == 0 or x == 0 and y == INF
    nan = is_nan(a) or is_nan(b) or is_nan(c)
    if not bad and not nan and INF in (x, y) and z == INF and sp != sc:
        bad = True
    if bad or nan:
        return NAN, NV if bad else 0
    if INF in (x, y):
        return sp << 63 | INF, 0
    if z == INF:
        return sc << 63 | INF, 0
    _, ma, ea = parts(a)
    _, mb, eb = parts(b)
    _, mc, ec = parts(c)
    e = min(ea + eb, ec)
    v = (ma * mb << ea + eb - e) * (-1) ** sp + (mc << ec - e) * (-1) ** sc
    if v == 0:
        return (sp << 63 if sp == sc else 0), 0
    return pack(int(v < 0), abs(v), e)


def compare(a, b):
    """V N Z C"""
    if is_nan(a) or is_nan(b):
        return 0b1001
    x, y = (signed(v) if not v >> 63 else -(v & ~(1 << 63)) for v in (a, b))
    return 0b0100 if x < y else 0b0011 if x == y else 0b0001


def calc(op, a, b=0, c=0):
    s, x = a >> 63, a & ~(1 << 63)
    y = b & ~(1 << 63)
    if op == 16 or op == 17:
        return muladd(a, ONE, b, 0, op & 1)
    if op == 18:
        return muladd(a, b, 0, only_mul=True)
    if op in (24, 25, 26):
        return muladd(a, b, c, int(op == 26), int(op == 25))
    if op == 19:
        sign = (a ^ b) & 1 << 63
        if is_sig(a) or is_sig(b) or x == y == 0 or x == y == INF:
            return NAN, NV
        if is_nan(a) or is_nan(b):
            return NAN, 0
        if x == INF:
            return sign | INF, 0
        if x == 0 or y == INF:
            return sign, 0
        if y == 0:
            return sign | INF, DZ
        _, ma, ea = parts(a)
        _, mb, eb = parts(b)
        q, r = divmod(ma << 170, mb)
        return pack(sign >> 63, q, ea - eb - 170, sticky=r != 0)
    if op == 0:
        if is_nan(a):
            return NAN, NV if is_sig(a) else 0
        if x == 0:
            return a, 0
        if s:
            return NAN, NV
        if x == INF:
            return a, 0
        _, m, e = parts(a)
        if e & 1:
            m, e = m << 1, e - 1
        r = math.isqrt(m << 200)
        return pack(0, r, e // 2 - 100, sticky=r * r != m << 200)
    if op == 1:
        return a ^ 1 << 63, 0
    if op == 2:
        return x, 0
    if op == 3:
        return pack(s, abs(signed(a)), 0)
    if 4 <= op < 8:
        if is_nan(a):
            return 0, NV
        big = (1 << 63 if s else (1 << 63) - 1), NV
        if x == INF:
            return big
        _, m, e = parts(a)
        if e >= 0:
            q, r, h = m << e, 0, 1
        else:
            q, r, h = m >> -e, m & (1 << -e) - 1, 1 << -e - 1
        q += [r > h or r == h and q & 1, 0, s and r > 0, not s and r > 0][op - 4]
        if q > (1 << 63) - (not s):
            return big
        return (-q if s else q) & M, NX if r else 0
    if op == 8:
        a &= 0xFFFFFFFF
        s, e, f = a >> 31, a >> 23 & 255, a & (1 << 23) - 1
        if e == 255:
            return (NAN, 0 if f >> 22 else NV) if f else (s << 63 | INF, 0)
        return pack(s, f | 1 << 23 if e else f, (e or 1) - 150)
    if op == 9:
        if is_nan(a):
            return 0x7FC00000, NV if is_sig(a) else 0
        if x == INF:
            return s << 31 | 0x7F800000, 0
        s, m, e = parts(a)
        return pack(s, m, e, F32)
    if op in (21, 22):
        fl = NV if is_sig(a) or is_sig(b) else 0
        if is_nan(a) or is_nan(b):
            return NAN if is_nan(a) and is_nan(b) else b if is_nan(a) else a, fl
        k = [(-(v & ~(1 << 63)) - 1 if v >> 63 else v, v) for v in (a, b)]
        return (min(k) if op == 21 else max(k))[1], fl
    if op == 20:
        return compare(a, b), NV if is_sig(a) or is_sig(b) else 0
    raise ValueError(op)


def intdiv(n, a, b):
    kind = n >> 1 & 3
    if kind == 0:
        return a // b, a % b
    a, b = signed(a), signed(b)
    q, r = divmod(a, b)                                   # rounded down
    if kind == 1 and r and (a < 0) != (b < 0):
        q, r = q + 1, r - b
    return q & M, r & M


SPECIAL = [0, 1, 2, (1 << 52) - 1, 1 << 52, (1 << 52) + 1, ONE, ONE + 1, ONE - 1, INF - 1, INF, INF + 1, NAN,
           0x43E0 << 48, 0x43DF_FFFF_FFFF_FFFF, 0x43F0 << 48, 0x3FE0 << 48, 0x3FF8 << 48, 0x4004 << 48, 0x4330 << 48,
           0x47EF_FFFF_E000_0000, 0x47EF_FFFF_F000_0000, 0x3690 << 48, 0x3690_0000_0000_0001, 0x380F_FFFF_F000_0000]


def number(rnd=random):
    """a float (or any 64 bits) where mistakes hide: near each other, near the ends, few or many ones"""
    k = rnd.randrange(16)
    if k == 0:
        v = rnd.choice(SPECIAL)
    elif k == 1:
        return rnd.getrandbits(64)
    else:
        e = rnd.choice([rnd.randrange(2047), rnd.randrange(2047), 1023 + rnd.randrange(-3, 4), 1023 + rnd.randrange(-60, 66),
                        rnd.randrange(4), 2046 - rnd.randrange(4), rnd.randrange(60), 512 + rnd.randrange(-60, 60),
                        1535 + rnd.randrange(-3, 3), 1023 + rnd.randrange(-150, 130)])
        f = rnd.choice([rnd.getrandbits(52), 0, (1 << 52) - 1, 1 << rnd.randrange(52), rnd.getrandbits(4),
                        (1 << 52) - 1 - rnd.getrandbits(4), rnd.getrandbits(20) << 32, rnd.getrandbits(52) >> rnd.randrange(52)])
        v = e << 52 | f
    return v | rnd.getrandbits(1) << 63


def whole(rnd=random):
    k = rnd.randrange(6)
    v = rnd.getrandbits(64) >> rnd.randrange(64)
    return [v, -v & M, rnd.randrange(8), -rnd.randrange(8) & M, 1 << 63, (1 << rnd.randrange(64)) - rnd.randrange(2)][k]


def operands(op, rnd=random):
    a, b, c = number(rnd), number(rnd), number(rnd)
    if op >= 32:
        return whole(rnd), whole(rnd) or 1, c
    if op == 3:
        a = whole(rnd)
    if op == 8:
        a = rnd.getrandbits(32) if rnd.randrange(3) else rnd.choice([0, 1, 255 << 23, 511 << 22, 255 << 23 | 1, 1 << 31])
        a |= rnd.getrandbits(32) << 32
    if op in (16, 17, 20, 21, 22) and rnd.randrange(3) == 0:  # close to each other
        b = a ^ rnd.getrandbits(1) << 63 ^ rnd.getrandbits(3) << rnd.choice([0, 0, 50, 52])
    if op >= 24 and rnd.randrange(3):                     # c close to a * b, or a little beside it
        p = calc(18, a, b)[0]
        c = (p + (rnd.randrange(-3, 4) << rnd.choice([0, 52, 52]) if rnd.randrange(3) else 0)
             + (rnd.randrange(-110, 110) << 52 if rnd.randrange(3) == 0 else 0)) & M ^ rnd.getrandbits(1) << 63
    if op >= 24 and rnd.randrange(5) == 0:                # c about half of the last bit of a * b, or of the one below
        if rnd.randrange(3):                              # and a a denormal with few bits
            a = a & 1 << 63 | rnd.getrandbits(1 + rnd.randrange(3)) or 1
            b = b & 1 << 63 | rnd.randrange(1100, 2046) << 52 | rnd.choice([rnd.getrandbits(52), 0, 1, rnd.getrandbits(3)])
        p = calc(18, a, b)[0]
        e = (p >> 52 & 0x7FF) - 52 - rnd.randrange(5)
        if 0 < e < 0x7FE:
            c = rnd.getrandbits(1) << 63 | e << 52 | rnd.choice([0, 1, rnd.getrandbits(3), (1 << 52) - 1, 1 << 51, rnd.getrandbits(52)])
    if op == 19 and rnd.randrange(4) == 0:                # exact, or a tie
        a = calc(18, b, rnd.getrandbits(52) & ~((1 << rnd.randrange(52)) - 1) | ONE)[0]
    if op == 0 and rnd.randrange(3):
        a &= M >> 1
        if rnd.randrange(3) == 0:
            a = calc(18, a & ~((1 << 26) - 1), a & ~((1 << 26) - 1))[0]
    return a, b, c


OPS = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 16, 17, 18, 19, 20, 21, 22, 24, 25, 26] + [32 + n for n in (0, 1, 2, 3, 4, 5, 8, 10, 12)]


def itself():
    f = lambda v: struct.unpack("d", struct.pack("Q", v))[0]                       # noqa: E731
    u = lambda v: NAN if v != v else struct.unpack("Q", struct.pack("d", v))[0]    # noqa: E731
    n = 0
    for _ in range(60000):
        for op in (16, 17, 18, 19, 0, 9, 8, 3, 24, 21):
            a, b, c = operands(op)
            x, y, z = f(a), f(b), f(c)
            try:
                if op == 16: w = u(x + y)
                elif op == 17: w = u(x - y)
                elif op == 18: w = u(x * y)
                elif op == 19: w = u(x / y)
                elif op == 0: w = u(math.sqrt(x))
                elif op == 3: w = u(float(signed(a)))
                elif op == 9:
                    if x != x: continue
                    w = struct.unpack("I", struct.pack("f", x))[0]
                elif op == 8:
                    q = struct.unpack("f", struct.pack("I", a & 0xFFFFFFFF))[0]
                    w = u(q)
                elif op == 24:
                    if not hasattr(math, "fma"): continue
                    w = u(math.fma(x, y, z))
                else: continue
            except (ZeroDivisionError, ValueError, OverflowError):
                continue
            v = calc(op, a, b, c)[0]
            if v != w:
                print("op %d %016x %016x %016x: %016x, this computer %016x" % (op, a, b, c, v, w))
                sys.exit(1)
            n += 1
    print("fp_model: %d results as this computer has them%s" % (n, "" if hasattr(math, "fma") else " (FMA not compared)"))


if __name__ == "__main__":
    random.seed(int(sys.argv[1]) if len(sys.argv) > 1 else 1)
    if len(sys.argv) < 3:
        itself()
        sys.exit()
    for _ in range(int(sys.argv[2])):
        op = random.choice(OPS)
        a, b, c = operands(op)
        second = 0
        if op >= 32:
            q, r = intdiv(op & 15, a, b)
            v, fl, second = (q, 0, r) if op & 8 else (r if op & 1 else q, 0, 0)
        else:
            v, fl = calc(op, a, b, c)
        print("%02x %016x %016x %016x %016x %02x %016x" % (op, a, b, c, v, fl, second))
