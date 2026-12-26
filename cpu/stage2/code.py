# code.py: random machine code for pipe_tb.v:  python code.py seed count > code.txt
# With a third argument (../stage1/cpu_tb.v) there are more RETs that fetch can take, and blocks
# that use the stacks more than random code does.
# One instruction a line, 32 bits (byte 0 lowest). The test's fetch hands them out one after
# the other, wherever the program jumps. Every 60 or so comes a block that gives the stack
# pointers, limits and some address registers good values again.
import random
import sys

sys.path.insert(0, sys.path[0] + "/../fpu")
import fp_model                                                        # noqa: E402

seed, count = int(sys.argv[1]), int(sys.argv[2])
random.seed(seed)
rnd = random.randrange
OUT = [0x24, 0x25, 0x26, 0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x2D, 0x2E, 0x2F, 0x30, 0x32, 0x34, 0x35,
       0x36, 0x37, 0x38, 0x3A, 0x3C, 0x3D, 0x3E, 0x3F]
OPS = [o for o in range(0x3D)] + [0x40, 0x42, 0x43, 0x44, 0x46, 0x48, 0x49, 0x4A, 0x4B, 0x4C,
       0x4D, 0x4E, 0x4F] + list(range(0x50, 0x5C)) + [0x7F] + list(range(0x80, 0x8D)) \
    + list(range(0x90, 0xA4)) + list(range(0xB0, 0xB8)) + list(range(0xF0, 0xF7)) + [0xC0, 0xC1, 0xC2, 0xC3, 0xC4, 0xC5, 0xC6, 0xC7, 0xC8, 0xCA, 0xCB] \
    + list(range(0xD0, 0xE4))
MEM = [0x84, 0x85, 0xC4, 0xC5]


def reg():
    k = rnd(20)
    if k < 8:
        return 0x20 + rnd(4)
    if k < 16:
        return rnd(16)
    return random.choice(OUT) if k < 18 else 0x27 if k == 18 else rnd(64)


def word(*b):
    return sum(x << 8 * i for i, x in enumerate(b))


def fp_fix(op, b):
    """most of them right ones: registers of the file, a number that is there"""
    if rnd(16):
        b[:] = [x & 0x3F if (x & 0x3F) < 0x24 else rnd(16) for x in b]
        n = rnd(10) if op == 0xB6 else rnd(6) if op in (0xB7, 0xF6) else rnd(3) << 2 if op == 0xF4 \
            else rnd(2) << 2 if op in (0xB5, 0xF5) else 0
        b[0] |= (n >> 2) << 6
        b[1] |= (n & 3) << 6 if op != 0xF4 else 0


def one():
    k = rnd(40)
    op = rnd(256) if k == 0 else random.choice(MEM) if k < 5 else random.choice(OPS)
    b = [reg() if rnd(8) else rnd(256) for _ in range(3)]
    if op in (0x44, 0x4C, 0x8A, 0x8C, 0x89, 0x4B, 0x58, 0x59) or 0x50 <= op < 0x58:
        b[0] |= rnd(4) << 6
        if op == 0x4C or 0x50 <= op < 0x58:
            b[0] &= 0x7F if rnd(16) else 0xFF
    if op in (0x4B, 0x8B):
        i = 0 if op == 0x4B else 1
        b[i] = rnd(16) << 4 | rnd(2)
    if op in (0x4D, 0x48) and rnd(8):
        b[0] &= 0x1F
    if op == 0x5A:
        b[0] = rnd(23) if rnd(8) else rnd(256)
    if op == 0x5B:
        b[0] = rnd(13) if rnd(8) else rnd(256)
    if 0xB0 <= op < 0xB8 or op >= 0xF0:
        fp_fix(op, b)
    if op == 0x7F:
        b[0] = rnd(10) if rnd(8) else rnd(256)
    if op in (0x46, 0x86, 0xC6):                       # small frames, mostly
        b = [rnd(12), 0, 0] if rnd(8) else [rnd(256) for _ in range(3)]
    if op in (0x40, 0x80, 0xC0, 0xC7, 0x42, 0x43, 0x82, 0x83, 0xC2, 0xC3, 0xCA, 0xCB, 0x81, 0xC1,
              0x4E, 0x4F, 0x87):
        b = [rnd(256) for _ in range(3)]
    if op in MEM:                                       # r8 .. r15 hold addresses
        b[0] = (rnd(4) << 6 | reg() & 0x3F) if rnd(4) else 0xC0 | rnd(4)
        b[1] = (rnd(8) + 8 if rnd(4) else reg()) | (0x80 if rnd(5) == 0 else 0)
        if op >= 0xC4:
            if rnd(2):
                b[1] |= 0x40
                b[2] = rnd(256)
            else:
                b[2] = reg()
    return word(op, *b)


def lit(v):
    return word(0xC0, v & 255, v >> 8 & 255, v >> 16 & 255)


def setup():
    base = 0x020000 + rnd(4) * 0x1000
    out = []
    if rnd(3):                                          # RTI with E = 1, I = 0, LEVEL = 0
        out.extend((word(0x80, 0, 0x10), word(0xC7, rnd(256), rnd(256), 0), word(0x4C, 0x22), 0x36))
        out.extend((0, 0, 0))

    def put(r, v):
        if rnd(5):
            out.extend((lit(v), word(0x4C, r)))
    for r, v in ((0x30, 0x400), (0x32, 0x800), (0x38, 0xC00), (0x3A, 0x1000), (0x2D, 0x1400),
                 (0x26, 0x800 + 8 * rnd(8))):
        put(r, base + v + 8 * rnd(16))
    for i, r in enumerate((0x34, 0x36, 0x3C, 0x3E, 0x2E)):       # the low limits
        put(r, base + 0x400 * (i + 1) - 8 * rnd(8) | (rnd(4) == 0))
    for i, r in enumerate((0x35, 0x37, 0x3D, 0x3F, 0x2F)):       # the high ones
        put(r, base + 0x400 * (i + 1) + 0x40 + 8 * rnd(24) | (rnd(4) == 0))
    put(0x2B, base + 0x2000)                                     # HLIM
    put(0x2C, rnd(1 << 24))
    for r in range(8, 16):
        put(r, base + 0x2000 + 8 * rnd(256) if rnd(6) else rnd(1 << 24))
    put(0x23, base + 0x1F00 + 16 * rnd(20) + 1)                  # L
    if rnd(8) == 0:
        out.extend((word(0x40, 0x70), word(0xC7, 0, 0, 0), word(0x4C, 8)))     # r8 = I/O
    if rnd(8) == 0:                                              # a stack in the I/O: exception 3
        out.extend((word(0x40, 0x70), word(0xC7, 0x10, 0, 0), word(0x4C, random.choice((0x30, 0x32, 0x2D)))))
    if rnd(3) == 0:                                              # FST: often no exceptions, or only NV and DZ
        put(0x25, random.choice((0, 0, 0x1800, 0x1800, rnd(32) << 8 | rnd(32))))
    out.append(word(0x7F, 9))                                    # SETE
    return out


def stacks():
    """deep pushes and pops, frames, loads and stores into the stacks, changes from stack to stack"""
    base = 0x020000 + rnd(3) * 0x400
    ptrs = (0x30, 0x32, 0x2D, 0x38, 0x3A)
    push = [0x02, 0x05, 0x06, 0x08, 0x0A, 0x0C, 0x3A, 0x35, 0x38]
    pop = [0x03, 0x07, 0x09, 0x0B, 0x0D, 0x3B, 0x10, 0x34, 0x39]
    out = [word(0x7F, 8)] if rnd(2) else []
    if rnd(3):                                          # no limits
        for r in random.sample((0x34, 0x35, 0x36, 0x37, 0x3C, 0x3D, 0x3E, 0x3F, 0x2E, 0x2F), 6):
            out += [word(0x8C, 0x80 | r, 0)]
    for i, r in enumerate(ptrs):
        out += [lit(base + 0x80 * i + 0x78 - 8 * rnd(4) + 0x400 * (rnd(3) == 0)), word(0x4C, r)]
    for _ in range(20 + rnd(20)):
        k = rnd(20)
        if k < 6:
            out += [random.choice(push)] * (1 + rnd(14)) if rnd(2) else [random.choice(push) for _ in range(rnd(12))]
        elif k < 11:
            out += [random.choice(pop)] * (1 + rnd(14)) if rnd(2) else [random.choice(pop) for _ in range(rnd(12))]
        elif k == 11:
            out += [word(0x46, rnd(20))] + [word(0xC5, 0xC0 | reg() & 0x3F, 0x66, 256 - rnd(12)) for _ in range(rnd(4))]
        elif k == 12:
            out += [0x30]
        elif k == 13:
            out += [random.choice((0x0E, 0x0F))]
        elif k < 17:                                    # near a stack pointer, 8 bytes or less
            size, ld = random.choice(((3, 12), (2, 24), (0, 100))), rnd(2)
            out += [word(0xC5 - ld, size[0] << 6 | (reg() & 0x23), 0x40 | random.choice(ptrs), rnd(size[1]) - 4 & 255)]
        elif k == 17:
            out += [word(0x8A, random.choice(ptrs), 8 * (rnd(24) - 12) & 255)]
        elif k == 18:
            out += [word(0x4D, rnd(32))] if rnd(2) else [word(0x44, 0x40 | rnd(2) << 7 | random.choice(ptrs))]
        else:
            r = random.choice(ptrs)
            out += [lit(base + 8 * rnd(100)), word(0x4C, r)] if rnd(2) else [word(0x8C, r, random.choice(ptrs))]
    return out


def floats():
    """floats and whole numbers in the registers, operations close behind each other, some that need the
    result of the one before, and all else between them"""
    out = []

    def cell(v):
        return [word(0x80, v >> 48 & 255, v >> 56), word(0xC7, v >> 24 & 255, v >> 32 & 255, v >> 40 & 255),
                word(0xC7, v & 255, v >> 8 & 255, v >> 16 & 255)]
    if rnd(2):
        out += [lit(random.choice((0, 0, 0x1800, 0x1800, 0x1C00, rnd(32) << 8))), word(0x4C, 0x25)]
    for _ in range(2 + rnd(3)):
        op = random.choice(fp_model.OPS)
        for r, v in zip(random.sample(range(8), 3), fp_model.operands(op, random)):
            out += cell(v) + [word(0x4C, r)]
        out += cell(fp_model.number(random)) + [word(0x4C, 0x21)]
        for _ in range(12 + rnd(20)):
            k, r = rnd(20), lambda: rnd(8) if rnd(4) else 0x20 + rnd(4)
            if k < 9:
                o = random.choice([0xB0, 0xB1, 0xB2, 0xF0, 0xF1, 0xF2, 0xF4, 0xF4, 0xB3, 0xF3, 0xB4, 0xB5, 0xF5, 0xB6, 0xB6, 0xB7, 0xF6])
                b = [r(), r(), r()]
                fp_fix(o, b)
                out += [word(o, *b)]
            elif k < 12:
                out += [word(0x5A, rnd(23))]
            elif k == 12:
                out += [word(0x5B, random.choice((0, 1, 2, 3, 4, 5, 8, 10, 12)))]
            elif k < 15:
                out += [word(0x8C, r(), r())]
            elif k == 15:
                out += [word(0x8C, r(), 0x25)] if rnd(2) else [word(0x4C, 0x40 | 0x25)]
            elif k == 16:
                out += [random.choice((2, 5, 0xA, 0xB, 3, 4, 0x3A, 0x3B, 0x38, 0x39))]
            elif k == 17:
                out += [word(0x4B, rnd(16) << 4)]
            elif k == 18:
                out += [word(0x8C, 0x25, 0x80 | 0)] if rnd(3) == 0 else [word(0x44, r())]
            else:
                out += [one()]
    return out


def memory():
    """loads and stores of all sizes, close together: the store buffer, the stacks' lines, the devices"""
    base = 0x020000 + rnd(3) * 0x400
    out = []
    for r in range(8, 14):
        out += [lit(base + 8 * rnd(100) if rnd(3) else 0x8000 + 8 * rnd(20)), word(0x4C, r)]
    for r, page in ((14, 0xF0), (15, rnd(256))):          # the blitter, any device
        out += [word(0x40, 0x70), word(0xC7, 8 * rnd(8), page, 0), word(0x4C, r)]
    for _ in range(40):
        k, size, ld = rnd(12), rnd(4), rnd(2)
        r, x = 8 + rnd(6) if k else 14 + rnd(2), rnd(4) | 0x20 * rnd(2)
        off = rnd(16 >> size) - rnd(3) if rnd(4) else rnd(256)
        if k < 9:
            out += [word(0xC5 - ld, size << 6 | x, 0x40 | r | (0x80 if ld and size < 3 and rnd(2) else 0), off & 255)]
        else:                                             # a store, and right behind it a load of it
            b, z = rnd(max(1, 8 >> size)), rnd(size + 1)
            out += [word(0xC5, size << 6 | x, 0x40 | r, b)] + [0] * rnd(3) \
                + [word(0xC4, z << 6 | rnd(8), 0x40 | r, (b << size) >> z)]
        if rnd(6) == 0:
            out += [random.choice((2, 3, 5, 7, 0x3A, 0x3B, 0x0E))] * (1 + rnd(3))
    return out


def order():
    """stores and pushes into the same line, while the stack pointer changes to and fro: the store
    buffer and the spill buffer must be written in the order in which they were filled"""
    line = 0x020000 + 32 * rnd(16)
    out = [word(0x8C, 0x80 | r, 0) for r in (0x34, 0x3C)] if rnd(2) else []
    for r, a in ((8, line + 24), (9, line + 24), (10, line + 0x400 + 8 * rnd(4))):
        out += [lit(a), word(0x4C, r)]
    for _ in range(30):
        k = rnd(6)
        if k < 2:
            out += [word(0x8C, 0x30, 9 + k)]
        elif k == 2:
            out += [random.choice((2, 5, 0x3A))] * (1 + rnd(2))
        elif k == 3:
            out += [word(0xC4, 0xC0 | rnd(4), 0x48, 0)]
        else:
            out += [word(0xC5, 0xC0 | rnd(4) | 0x20 * rnd(2), 0x48, 0)]
    return out


n = 0
while n < count:
    block = setup() + (floats() + [one() for _ in range(20)] if rnd(3) == 0 else [one() for _ in range(40 + rnd(60))])
    if len(sys.argv) > 3 and rnd(4 if seed > 3 else 2):
        block = (setup() if rnd(2) else []) + (stacks() if rnd(3) else random.choice((memory, order))())
    for _ in range(2):                                  # loops near their end: R = 0 or 1
        k = 30 + rnd(len(block) - 30)
        block[k:k] = [word(0x40, rnd(2)), word(0x4C, 0x22), word(0x48, rnd(32)), word(0x48, rnd(32))]
    for _ in range(3 if len(sys.argv) > 3 else 0):       # a RET with R known, or behind a store
        k = rnd(len(block))
        block[k:k] = [lit(rnd(1 << 24)), word(0x4C, 0x22)] + [0] * rnd(5) \
            + rnd(2) * [word(0x85, 0xC0 | rnd(4), 8 + rnd(8))] + [0] * (rnd(3) == 0) + [1]
    for w in block:
        print("%08x" % w)
    n += len(block)
