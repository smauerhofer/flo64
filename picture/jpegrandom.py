# jpegrandom.py: JPEG pictures of random values that use everything the decoder takes (jpeg.md): all samplings, tables of any shape, 8 and 16 bits
# in DQT, restart intervals, segments of other programs, filling bytes.
#   python jpegrandom.py SEED out.jpg [count]     count pictures, one after the other; the later ones may count on the tables of the first
import random, struct, sys

ZIGZAG = [0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
          35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63]


def segment(m, data):
    return bytes([0xFF, m]) + struct.pack(">H", len(data) + 2) + data


def table(r, symbols):
    """a code of any shape: (DHT's 16 counts and symbols, {symbol: (code, length)}). One code more is made and left out, the one of ones only"""
    leaves = [0]
    while len(leaves) < len(symbols) + 1:
        i = r.randrange(len(leaves)) if r.random() < 0.9 else leaves.index(min(leaves))
        if leaves[i] < 16:
            leaves[i] += 1
            leaves.append(leaves[i])
    leaves.sort()
    symbols = symbols[:]
    r.shuffle(symbols)
    code, last, codes = 0, 0, {}
    for s, n in zip(symbols, leaves):
        code <<= n - last
        codes[s] = code, n
        code, last = code + 1, n
    counts = bytes(sum(n == k for n in leaves[:-1]) for k in range(1, 17))
    return counts + bytes(symbols), codes


class Bits:
    def __init__(self):
        self.out, self.v, self.n = bytearray(), 0, 0

    def put(self, v, n):
        self.v, self.n = self.v << n | v, self.n + n
        while self.n >= 8:
            b = self.v >> self.n - 8 & 255
            self.out.append(b)
            if b == 255:
                self.out.append(0)
            self.n -= 8
            self.v &= (1 << self.n) - 1

    def end(self, r):
        n = -self.n % 8
        self.put((1 << n) - 1 if r.random() < 0.8 else r.getrandbits(n) if n else 0, n)
        out, self.out = bytes(self.out), bytearray()
        return out


def value(v):
    n = abs(v).bit_length()
    return (v if v >= 0 else v + (1 << n) - 1), n


def picture(r, size=48, tables=None, wild=False):
    """(bytes, facts). tables: a dictionary that keeps them for the next picture.
    wild: values so large that they must be held"""
    tables = {} if tables is None else tables
    w, h = r.randint(1, size), r.randint(1, size)
    parts = r.choice((1, 3, 3))
    hs, vs = (0, 0) if parts == 1 else (r.randint(0, 1), r.randint(0, 1))
    ids = [(1, 2, 3), (0, 1, 2), (7, 7, 9), (82, 71, 66)][r.choice((0, 0, 1, 2, 3))]
    q_of = [r.randint(0, 3) for _ in range(parts)]
    dc_of, ac_of = [r.randint(0, 1) for _ in range(parts)], [r.randint(0, 1) for _ in range(parts)]
    restart = r.choice((0, 0, 1, 2, 3, 7))
    segs = []
    fresh = not tables or r.random() < 0.5
    dqt = b""
    for q in range(4):
        if fresh or ("q", q) not in tables:
            wide = r.random() < 0.3
            tables["q", q] = [r.randint(1, r.choice((3, 40, 255)) if not wide else 700) for _ in range(64)]
            d = bytes([wide << 4 | q]) + (struct.pack(">64H", *tables["q", q]) if wide else bytes(tables["q", q]))
            if r.random() < 0.5:
                segs.append(segment(0xDB, d))
            else:
                dqt += d
    if dqt:
        segs.append(segment(0xDB, dqt))
    dht = b""
    for c in range(2):
        for i in range(2):
            if fresh or (c, i) not in tables:
                symbols = [run << 4 | n for run in range(16) for n in range(1, 11)] + [0, 0xF0] if c else list(range(12))
                t, tables[c, i] = table(r, symbols)
                d = bytes([c << 4 | i]) + t
                if r.random() < 0.5:
                    segs.append(segment(0xC4, d))
                else:
                    dht += d
    if dht:
        segs.append(segment(0xC4, dht))
    ids = [ids[c] for c in range(parts)]
    sampling = [(1 << hs) << 4 | 1 << vs, 0x11, 0x11] if parts == 3 else [r.choice((0x11, 0x22, 0x21))]
    segs.append(segment(r.choice((0xC0, 0xC0, 0xC1)), struct.pack(">BHHB", 8, h, w, parts) + b"".join(bytes([ids[c], sampling[c], q_of[c]]) for c in range(parts))))
    if restart or r.random() < 0.2:
        segs.append(segment(0xDD, struct.pack(">H", restart)))
    adobe = r.choice((None, None, 0, 1)) if parts == 3 else None
    if adobe is not None:
        segs.append(segment(0xEE, b"Adobe" + struct.pack(">HHHB", 100, 0, 0, adobe)))
    for _ in range(r.randint(0, 2)):
        segs.append(segment(r.choice((0xE0, 0xE1, 0xEE, 0xFE)), bytes(r.choice((255, 0xD8, 0xD9, 0, 1, 7)) for _ in range(r.randint(0, 40)))))
    r.shuffle(segs)
    out = b"\xff\xd8" + b"".join(b"\xff" * (r.random() < 0.1) * r.randint(1, 3) + s for s in segs)
    out += segment(0xDA, bytes([parts]) + b"".join(bytes([ids[c], dc_of[c] << 4 | ac_of[c]]) for c in range(parts)) + b"\0\x3f\0")
    across, down = -(-w // (8 << hs)), -(-h // (8 << vs))
    b, pred, intervals = Bits(), [0] * parts, []
    for m in range(across * down):
        if restart and m and m % restart == 0:
            intervals.append(b.end(r))
            pred = [0] * parts
        for c in range(parts):
            for _ in range((1 << hs) * (1 << vs) if c == 0 and parts == 3 else 1):
                q = tables["q", q_of[c]]
                if wild:
                    level = max(-2047, min(2047, pred[c] + r.randint(-2047, 2047)))
                    level = max(pred[c] - 2047, min(pred[c] + 2047, level))
                else:
                    level = int(r.randint(-900, 900) / q[0])
                v, n = value(level - pred[c])
                pred[c] = level
                b.put(*tables[0, dc_of[c]][n])
                b.put(v, n)
                codes, k = tables[1, ac_of[c]], 1
                left = r.choice((0, 1, 3, 8, 63))
                room = 700                                          # so much at most from all others together
                while left and k < 64:
                    run = min(r.choice((0, 0, 0, 1, 2, 5, 15, 16, 20, 40)), 63 - k)
                    n = r.choice((1, 1, 1, 2, 3, 5, 10))
                    v = r.randint(1, (1 << n) - 1)
                    if not wild:
                        v = min(v, int(room / q[k + run]))
                        room -= v * q[k + run]
                    k += run
                    if not v:
                        break
                    while run > 15:
                        b.put(*codes[0xF0])
                        run -= 16
                    v, n = value(v if r.random() < 0.5 else -v)
                    b.put(*codes[run << 4 | n])
                    b.put(v, n)
                    k, left = k + 1, left - 1
                if k < 64:
                    b.put(*codes[0])
    intervals.append(b.end(r))
    for i, d in enumerate(intervals):
        if i:
            out += b"\xff" * r.choice((1, 1, 1, 3)) + bytes([0xD0 + (i - 1) % 8])
        out += d
    out += b"\xff\xd9" + bytes(r.choice((0, 0, 1, 5)))
    return out, dict(w=w, h=h, parts=parts, hs=hs, vs=vs, restart=restart, intervals=len(intervals), across=across, down=down)


def stream(r, count, **how):
    tables = {}
    return b"".join(picture(r, tables=tables, **how)[0] for _ in range(count))


if __name__ == "__main__":
    r = random.Random(int(sys.argv[1]))
    open(sys.argv[2], "wb").write(stream(r, int(sys.argv[3]) if len(sys.argv) > 3 else 1, wild=r.random() < 0.3))
