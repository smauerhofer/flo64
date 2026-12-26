# alu_model.py: the ALU of ../isa.md in Python's integers (no bit tricks taken from the
# Verilog): for model.py, and for ../stage2/check_trace.py.
M = (1 << 64) - 1
TOP = 1 << 63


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
