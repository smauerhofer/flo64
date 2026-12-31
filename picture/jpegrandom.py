# jpegrandom.py: JPEG pictures of random values that use everything the decoder takes (jpeg.md): all samplings, tables of any shape, 8 and 16 bits
# in DQT, restart intervals, segments of other programs, filling bytes.
#   python jpegrandom.py SEED out.jpg [count [hurt | heads]]     count pictures, one after the other; the later ones may count on the tables of the first.
#                                                        hurt: many are damaged, and the file is cut off;
#                                                        heads: small ones, each with a fault in a segment that somebody could have written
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
                    if wild and r.random() < 0.2:                   # just at the limit
                        v = min(1023, (2047 + q[k + run]) // q[k + run])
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


def damaged(r, count):
    out = b""
    for _ in range(count):
        data, facts = picture(r, wild=r.random() < 0.3)
        data, scan, kind = bytearray(data), data.rindex(b"\xff\xda"), r.randrange(8)
        marks = [i for i in range(scan, len(data) - 1) if data[i] == 0xFF and 0xD0 <= data[i + 1] <= 0xD7]
        if kind == 0:                                               # the header: any byte, or one of a segment's first ones
            data[r.randrange(2, scan + 8)] = r.choice((0, 1, 0xFF, r.randrange(256)))
        elif kind == 1:
            i = r.choice([i for i in range(2, scan + 1) if data[i] == 0xFF and data[i + 1] >= 0xC0])
            data[min(i + r.randrange(12), len(data) - 1)] = r.choice((0, 1, 3, 0xC2, 0xFF, 0xD9, 0xE0, r.randrange(256)))
        elif kind == 2:                                             # the data
            for _ in range(r.randint(1, 3)):
                data[r.randrange(scan + 14, len(data))] = r.choice((0, 0xFF, r.randrange(256)))
        elif kind == 3 and marks:                                   # intervals or their markers are gone, or something is before a marker
            i = r.choice(marks)
            j = r.choice([m for m in marks if m >= i][:5])
            data[i:j + r.choice((0, 2))] = r.choice((b"", b"\x55", b"\xff\x00", b"\xff\xe1", b"\xff\xff"))
        elif kind == 4 and marks:                                   # another marker
            data[r.choice(marks) + 1] = r.choice((0xD0, 0xD3, 0xD7, 0xD8, 0xD9, 0xE1, 0))
        elif kind == 5 and r.random() < 0.3:                        # cut off, the next picture follows
            del data[r.randrange(2, len(data)):]
        elif kind == 6:                                             # something between two pictures
            data += bytes(r.choice((0xFF, 0xD8, 0, 7)) for _ in range(r.randrange(6)))
        out += data
    return out[:-r.randrange(1, 1000)] + cut_off(r)


def cut_off(r):
    """nothing, or the beginning of a picture with restart markers"""
    while r.random() < 0.8:
        data, facts = picture(r, size=100)
        if facts["restart"] and facts["intervals"] > 9:
            return data[:r.randrange(data.rindex(b"\xff\xda") + 14, len(data))]
    return b""


def heads(r, count):
    out, tables = b"", {}
    for number in range(count):
        data, facts = picture(r, size=20, tables=tables)            # later ones may use a table that was damaged
        segs, at = [], 2
        while True:                                                 # [marker, length, bytes]
            while data[at + 1] == 0xFF:
                at += 1
            n = data[at + 2] << 8 | data[at + 3]
            segs.append([data[at + 1], n, bytearray(data[at + 4:at + 2 + n])])
            at += 2 + n
            if segs[-1][0] == 0xDA:
                break
        pick = lambda *m: r.choice([s for s in segs if s[0] in m] or segs)
        what = r.randrange(18) if number else 9                     # the first one without one of its tables: later ones have the older ones
        if what in (0, 1, 16, 17) and any(s[0] == 0xC4 for s in segs):                                          # a symbol of a Huffman table, a count
            s = pick(0xC4)[2]
            cls = s[0] >> 4
            total = sum(s[1:17])
            if what != 1:
                for _ in range(r.choice((1, 40, 300))):
                    s[17 + r.randrange(total)] = r.choice((0x0C, 0x0D, 0x0F, 0xFF, 0x30, 0xE0)) if not cls else r.choice((0x0B, 0x1B, 0x0F, 0x10, 0x70, 0xE0, 0, 1, 0x11))
            else:
                s[r.randrange(1, 17)] = r.choice((0, 1, 2, 3, 17, 255))
        elif what == 2:
            s = pick(0xDB, 0xC4, 0xC0, 0xC1, 0xDA, r.choice((0xDD, 0xDB)))
            s[1] = max(0, s[1] + r.choice((-65, -17, -16, -2, -1, 1, 2)))
        elif what in (3, 4):                                        # SOF
            s = pick(0xC0, 0xC1)
            i = r.randrange(len(s[2]))
            s[2][i] = r.choice((0, 1, 2, 3, 4, 8, 12, 0x11, 0x12, 0x21, 0x22, 0x13, 0x14, 0x41, 0x31))
            if r.random() < 0.2:
                s[2][1:5] = r.choice((b"\0\0\0\5", b"\0\5\0\0", b"\0\0\0\0"))
            if r.random() < 0.2:
                s[0] = r.choice((0xC2, 0xC3, 0xC5, 0xC8, 0xC9, 0xCC, 0xCF))
        elif what in (5, 6):                                        # SOS
            s = segs[-1]
            s[2][r.randrange(len(s[2]) - 3)] = r.choice((0, 1, 2, 3, 4, 0x10, 0x11, 0x20, 0x02, 0x80, 0x08))
        elif what == 7:                                             # a marker without a length
            segs.insert(r.randrange(len(segs)), [r.choice((0x01, 0x01, 0xD0, 0xD7, 0xD8, 0xD9, 0x00)), -1, b""])
        elif what == 8:                                             # nearly Adobe's
            d = bytearray(b"Adobe" + bytes(7))
            d[11] = r.choice((0, 0, 1, 2))
            if r.random() < 0.4:
                d[r.randrange(6)] ^= 1
            d = d[:11] if r.random() < 0.3 else d + bytes(r.randrange(3))
            segs.insert(r.randrange(len(segs)), [0xEE, len(d) + 2, d])
        elif what == 9 and len(segs) > 3:
            segs.remove(pick(0xDB, 0xC4, 0xC0, 0xC1))
        elif what == 10:                                            # which table, and how wide
            pick(0xDB, 0xC4)[2][0] = r.choice((0, 1, 2, 3, 4, 8, 0x10, 0x11, 0x12, 0x13, 0x20, 0x80))
            if r.random() < 0.3:                                    # looks like the next picture's beginning, but the FF belongs to the table
                segs[0][2][:2] = b"\xff\xd8"
        elif what == 11:
            n = r.choice((0, 1, 2, 3, 5))
            segs.insert(r.randrange(len(segs)), [r.choice((0xDB, 0xC4, 0xC0, 0xDD, 0xDA, 0xE3)), n, bytes(max(0, n - 2))])
        out += b"\xff\xd8"
        for m, n, body in segs:
            out += bytes([0xFF, m]) + (b"" if n < 0 else struct.pack(">H", n) + bytes(body))
        out += data[at:]
    return out + cut_off(r)


if __name__ == "__main__":
    r = random.Random(int(sys.argv[1]))
    count = int(sys.argv[3]) if len(sys.argv) > 3 else 1
    kind = sys.argv[4] if len(sys.argv) > 4 else ""
    data = damaged(r, count) if kind == "hurt" else heads(r, count) if kind == "heads" else stream(r, count, wild=r.random() < 0.3)
    with open(sys.argv[2], "wb") as f:
        f.write(data)
