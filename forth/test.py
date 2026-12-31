# test.py: judges the simulation of the kernel (make test):
#   python test.py type                typed.txt, cardtyped.txt, screentyped.txt, roomtyped.txt -> build/test.bin, .. for forth_tb.v
#   python test.py typed FILE OUT      one such file, for apptest.py
#   python test.py fuzz 200 7          build/fuzz.fs: 200 random programs (7: which ones), compiled and interpreted word by word
#   python test.py float               build/floatcheck.fs, build/funccheck.fs: numbers and exact results, for float.fs
#   python test.py sound               build/sound.blk: the sounds on the card, for playtest.fs
#   python test.py pictures            build/pictures.blk, build/picsums.fs: the JPEG files on the card and their pixels, for pictest.fs (Pillow, ../picture/build/jpegmodel)
#   python test.py jpeg                judges only the run of pictest.fs
#   python test.py asm                 build/asmcheck.fs: every instruction, for asm.fs, and its bytes from ../computer/asm.py
#   python test.py check build/test.txt build/tasktest.txt build/fuzz.txt build/cardtest.txt build/loadtest.txt build/screentest.txt build/picture.hex build/filetest.txt build/roomtest.txt build/dirtest.txt build/asmtest.txt build/edittest.txt build/pairtest.txt build/floattest.txt build/functest.txt build/gfxtest.txt build/gfxpic.hex   its tests, the answers at the prompt, and whether every word is in test.fs or typed.txt
import math, os, random, re, struct, sys, zlib

sys.path.insert(0, "../computer")
import asm
import image
import netsend


def script(name):
    """[(what is typed, the bytes for the bench, the pattern of the answer or None)]"""
    out = []
    for s in open(name, encoding="utf8").read().splitlines():
        if s.startswith("#"):
            continue
        if s.startswith("|"):
            out[-1][2].append(s[2:])
            continue
        more = s.startswith("+")
        s, data = s[more:], b""
        for k, switch in enumerate(("{S2}", "{card}", "{sdsc}"), 1):    # what the bench does before it types, in this order
            if s.startswith(switch):
                s, data = s[len(switch):], data + bytes([2, k])
        m = re.match(r"\{pic(\d*)\}", s)                          # 255: a screen of 640 x 480, then only the picture's clock
        if m:
            out[-1][1] += bytes([5, int(m[1] or 0)])
            continue
        if s.startswith("{kb}"):
            send, data = b"", data + keyboard(s[4:])
        elif s[:1] == "<":
            send = files()[s[1:]]
        else:
            send = s.encode().decode("unicode_escape").encode("latin1") + b"\r"
        data += b"".join(bytes([0, c]) for c in send)
        if more:
            out[-1][1] += data
        else:
            out.append([s, b"\1\0" + data, []])
    return out


def keyboard(text):
    """What the keyboard's module sends when this is typed, in pairs of bytes for the bench. <F1>: a key by its name; <+Shift>, <-Shift>: only down,
    only up; <20>: 20 milliseconds; <f20>: 20 pictures; <many>: a report with too many keys, <gone>: the keyboard is pulled out,
    <m 5 -3 1 2>: the mouse: dx, dy, the wheel, the buttons"""
    names = "Enter Esc BS Tab Space - = [ ] \\ # ; ' ` , . / Caps F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12 Print Scroll Pause Ins Home PgUp Del End PgDn \
Right Left Down Up Num K/ K* K- K+ KEnter K1 K2 K3 K4 K5 K6 K7 K8 K9 K0 K. ISO".split()
    code = dict([(c, 4 + i) for i, c in enumerate("abcdefghijklmnopqrstuvwxyz1234567890")] + [(n, 40 + i) for i, n in enumerate(names)])
    shifted = dict(zip('!@#$%^&*()_+{}|:"~<>?', "1234567890-=[]\\;'`,./"))
    modifiers = {"Ctrl": 1, "Shift": 2, "Alt": 4, "RCtrl": 16, "RShift": 32}
    down, mods, out = [], 0, b""

    def report(keys=None):
        frame = bytes([0x57, 0xAB, 1, mods, 0]) + bytes((keys or down) + [0] * 6)[:6]
        return b"".join(bytes([3, b]) for b in frame)

    for token in re.findall(r"<[^>]+>|.", text):
        name, up = token.strip("<>") if len(token) > 1 else token, True
        if len(token) > 1 and name.isdigit():
            out += bytes([4, int(name)])
        elif name[0] == "f" and name[1:].isdigit():
            out += bytes([6, int(name[1:])])
        elif name.startswith("m "):
            dx, dy, wheel, buttons = (int(n) & 255 for n in name[2:].split())
            out += b"".join(bytes([3, b]) for b in (0x57, 0xAB, 2, buttons, dx, dy, wheel))
        elif name == "many":
            out += report([1] * 6)
        elif name == "gone":
            out += b"".join(bytes([3, b]) for b in (0x57, 0xAB, 0x86))
        elif len(token) > 2 and name[0] in "+-" and len(name) > 1:
            key = name[1:]
            if key in modifiers:
                mods ^= modifiers[key]
            elif name[0] == "+":
                down.append(code[key])
            else:
                down.remove(code[key])
            out += report()
        else:
            shift = len(name) == 1 and (name.isupper() or name in shifted) and not mods & 34
            key = code["Space" if name == " " else shifted.get(name, name.lower()) if len(name) == 1 else name]
            mods ^= 2 * shift
            down.append(key)
            out += report()
            down.remove(key)
            mods ^= 2 * shift
            out += report()
    return out


def files():
    """what the PC sends in cardtyped.txt and roomtyped.txt"""
    program = bytes(i * i >> 3 & 255 for i in range(6000))
    good = image.wrap(open("build/demo.blk", "rb").read()[:4096])
    data = image.wrap(bytes(range(256)))
    return {"song": image.wrap(bytes(i & 255 for i in range(5000))), "blocks": good, "data": data, "bad": data[:200] + bytes([data[200] ^ 1]) + data[201:], "program": image.make(program), "header": good[:20] + b"x" + good[21:64]}


def picture(name):
    """The rows of text in a picture of 1280 x 720 dots: each cell of 8 x 16 dots is looked up in the first font. The colours must be green on black,
    or colour 240 on 32"""
    glyphs = {bytes(8): " "}
    for i, row in enumerate([bytes.fromhex(l) for l in open("../display/fonts.hex") if not l.startswith("//")][:256]):
        glyphs.setdefault(row, chr(i))
    colours = [l.strip()[2:].lower() for l in open("../display/palette.hex") if re.match("[0-9a-fA-F]{8}", l)]
    dots = open(name).read().split() if os.path.exists(name) else []
    if len(dots) != 1280 * 720:
        return ["(%d dots)" % len(dots)]
    out, inks = [], set()
    for row in range(45):
        s = ""
        for col in range(160):
            at = [(row * 16 + y) * 1280 + col * 8 for y in range(16)]
            cell = [dots[i:i + 8] for i in at]
            if cell[::2] != cell[1::2]:
                s += "?"
                continue
            seen = set(sum(cell, []))
            for ink, paper in ((0xA6, 0), (240, 32)):
                if seen <= {colours[ink], colours[paper]}:
                    s += glyphs.get(bytes(sum((d == colours[ink]) << 7 - x for x, d in enumerate(l)) for l in cell[::2]), "?")
                    inks.add(ink if seen == {colours[ink], colours[paper]} else None)
                    break
            else:
                s += "?"
        out.append(s.rstrip())
    if not {0xA6, 240} <= inks:
        out.append("(a colour is missing)")
    while out and not out[-1]:
        out.pop()
    return out


def fuzz(count, seed):
    """Random programs. Each is run twice, on the same stack: interpreted word by word, where the peephole has nothing to do, and compiled, in
    two words of which the second may copy the first. IF .. is a word of its own for the interpreter: SEL"""
    rnd = random.Random(seed)
    one = "DUP DROP NEGATE INVERT 1+ 1- 2* 2/ CELL+ CELLS ABS 0= 0<> 0< 0>= 0> 0<= PCNT CLZ".split()
    two = "+ - AND OR XOR * = <> < > <= >= U< U> U<= U>= SWAP OVER NIP TUCK MIN MAX UMIN UMAX 2DUP 2DROP UM* M* D2* UM+".split()
    often = "+ - AND OR XOR DUP DROP SWAP OVER * = <".split()
    change = dict(DUP=1, OVER=1, TUCK=1, DROP=-1, **{"2DUP": 2, "2DROP": -2, "SWAP": 0, "UM*": 0, "M*": 0, "D2*": 0, "UM+": 0})
    after = "+ - AND OR XOR * = <> < > <= >= U< U> U<= U>= U/ UMOD MIN".split()
    values = [0, 1, -1, 2, 4, 8, -8, 16, 5, 127, -128, 128, 255, 256, 1000, 32767, -32768, 65536, 1 << 23, 1 << 31, 1 << 32, 1 << 62, -1 << 63,
              0x123456789ABCDEF0, 63, 64]
    out = [""": SEL ( x f -- y )  IF 1+ ELSE 2* THEN ;
: STUFF 11 -7 $123456789A 3 0 -1 5 100 ;
CREATE TXT 4 CELLS ALLOT
: BOTH ( a n a n -- )  TXT 2!  TXT 16 + 2!  T{ STUFF TXT 16 + 2@ EVALUATE ->
  TXT 2@ EVALUATE STUFF S" W2" EVALUATE }T ;
"""]
    for _ in range(count):
        depth, a, b = 8, [], []
        for _ in range(rnd.randint(4, 14)):
            r = rnd.random()
            if r < 0.35:
                n = str(rnd.choice(values))
                if rnd.random() < 0.7:             # with the word that may take it
                    w = rnd.choice(after)
                    if w in ("U/", "UMOD") and n == "0":
                        w = "+"
                    if rnd.random() < 0.3:
                        n, w = str(rnd.randint(0, 63)), rnd.choice("LSHIFT RSHIFT ARSHIFT LROTATE RROTATE".split())
                    a.append(n + " " + w); b.append(n + " " + w)
                else:
                    a.append(n); b.append(n); depth += 1
            elif r < 0.45 and depth > 3:
                a.append("SEL"); b.append("IF 1+ ELSE 2* THEN"); depth -= 1
            else:
                w = rnd.choice(rnd.choice([one, two, often, often]))
                k = change.get(w, -1 if w in two or w in often else 0)
                if depth + k < 3:
                    continue
                a.append(w); b.append(w); depth += k
        cut = rnd.randint(0, len(b))
        out.append('S" %s" S" : W1 %s ; : W2 %s W1 %s ;" BOTH\n' % (" ".join(a), " ".join(b[cut // 2:cut]), " ".join(b[:cut // 2]), " ".join(b[cut:])))
    out.append("CR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR\n")
    open("build/fuzz.fs", "w", newline="\n").write("".join(out))


def asmcheck():
    """build/asmcheck.fs: every instruction of asm.py for asm.fs, with the bytes that asm.py makes of it; then programs, for the line rule"""
    rnd, a = random.Random(5), asm.Asm()
    a.begin()
    a.first, a.at, a.pc = False, 0, 0
    every, file = list(asm.REG), [r for r, n in asm.REG.items() if n < 0x24]
    near = file + ["PC"]                           # those that do not count as outside the register file
    address = file + ["PC", "PSP", "RSP", "FP", "LSP"]
    pick, cond = rnd.choice, lambda: rnd.choice(list(asm.COND))
    signed = lambda bits: pick([0, 1, -1, (1 << bits - 1) - 1, -1 << bits - 1, rnd.randrange(-1 << bits - 1, 1 << bits - 1)])
    unsigned = lambda bits: pick([0, 1, (1 << bits) - 1, rnd.randrange(1 << bits)])
    pair = lambda: pick([(pick(every), pick(near)), (pick(near), pick(every))])
    kinds = {}                                     # the operands of each instruction

    def kind(names, make):
        kinds.update({n: make for n in names})

    kind(list(asm.ONE) + asm.FLAG + asm.FP1 + asm.FP2 + asm.DIV + list(asm.BOTH), lambda: [])
    for n, bits in (("LIT8", 8), ("LIT16", 16), ("LIT24", 24)):
        kind([n], lambda bits=bits: [signed(bits)])
    for n, bits in (("LITX24", 24), ("ENTER", 8), ("ENTER2", 16), ("ENTER3", 24), ("INTR", 8), ("EXC", 8), ("SCF", 5)):
        kind([n], lambda bits=bits: [unsigned(bits)])
    kind(asm.SHIFTI, lambda: [unsigned(6)])
    kind(["TTAG"], lambda: [unsigned(8), unsigned(8)])
    kind(["SET", "SETB"], lambda: [cond()])
    kind(["SET2", "SETB2"], lambda: [pick(file), cond()])
    kind(["MOVR"] + [n + "R" for n in asm.ALU], lambda: pick([["T", pick(every)], [pick(every), "T"]]))
    kind(["INCR", "INCWR", "DECR", "DECWR"], lambda: [pick(every)])
    kind(["ADDI2", "CMPI2", "MOVI2"], lambda: [pick([r for r in every if r != "PC"]), signed(8)])
    kind(["MOV2"], lambda: [pick(every), pick(every)])
    kind([n + "2" for n in asm.ALU], lambda: list(pair()))
    kind([n + "3" for n in asm.ALU], lambda: [pick([r for r in every if r != "PC"]), *pair()])
    kind(["ABS", "CLZ", "PCNT"] + [n + "2" for n in asm.SHIFT + asm.MINMAX + asm.FP1 + asm.FP2 + asm.DIV], lambda: [pick(file), pick(file)])
    kind([n + "3" for n in asm.SHIFT + asm.MINMAX + asm.DIV + asm.FP2 + ["FMA", "FMS", "FNMA"] if n != "FCMP"], lambda: [pick(file) for _ in "123"])
    for n, (k, size, _) in asm.MEM.items():
        def three(k=k, size=size):
            if rnd.random() < 0.5:
                return [pick(file), pick(address), signed(8) << size]
            base, off = (pick(address), pick(file)) if k == 4 else (pick(address[-5:]), pick(file))
            return pick([[pick(file), base, off], [pick(file), pick(file), pick([r for r in every if r not in near])]])
        kind([n], lambda: [pick(file), pick(address)])
        kind([n + "3"], three)
    at = lambda bits, step=1: "@%d" % (rnd.randrange(-1 << bits - 1, (1 << bits - 1) - 8) * step + (0 if step > 1 else 4))
    for bits, names in ((8, ["JSRS", "JMPS"]), (16, ["JSR", "JMP"]), (24, ["JSRL", "JMPL"])):
        kind(names, lambda bits=bits: [at(bits)])
    kind(["JSRM", "JMPM"], lambda: [at(24, 32)])
    kind(["CBR"], lambda: [cond(), at(12)])
    kind(["CBRL"], lambda: [cond(), at(20)])
    kind(["CJMPL"], lambda: [cond(), "@%d" % rnd.randrange(32)])
    kind(["UNEXT"], lambda: ["@%d" % rnd.randrange(32)])
    kind(["NEXT2"], lambda: [pick(file), at(8)])
    kind(["NEXT3"], lambda: [pick(file), at(16)])
    code = lambda op, args: a.code(op, [str(x).lstrip("@") for x in args])
    said = lambda op, args: " ".join(["AREA %s +" % x[1:] if str(x)[0] == "@" else str(x) for x in args] + [op + ","])
    out = []

    def one(op, args):
        out.append("0 X %s $%X Y" % (said(op, args), int.from_bytes(bytes(code(op, args)), "little")))

    for op, make in kinds.items():
        for args in {tuple(make()) for _ in range(4 if make() else 1)}:
            one(op, args)
    for r in every:
        one("MOV2", [r, pick(every)])
    for c in asm.COND:
        one("SET", [c])
    # programs of 14 instructions from any place in a line on. An instruction that does not fit is cut off if only zeros are lost
    # (not a jump), else a SKIP comes before it
    jumps = ("JSR", "JMP", "CBR", "CBRL", "NEXT3")
    plain = [op for op in kinds if op not in ("CJMPL", "UNEXT", "NEXT2", "JSRS", "JMPS", "JSRM", "JMPM", "JSRL", "JMPL")]
    for _ in range(40):
        start, mem, words = rnd.randrange(32), b"", []
        a.pc = start
        for _ in range(14):
            op = pick(plain) if rnd.random() < 0.7 else pick(["LIT16", "LIT24", "LITX24", "ENTER2", "CBRL"])
            args = kinds[op]()
            if op in jumps:
                args[-1] = "@%d" % rnd.randrange(0, 512)
            words.append(said(op, args))
            b, left = bytes(code(op, args)), 32 - a.pc % 32
            if len(b) > left:
                if op in jumps or any(b[left:]):
                    mem += b"\x3c" + bytes(left - 1)
                    a.pc += left
                    b = bytes(code(op, args))
                else:
                    b = b[:left]
            mem += b
            a.pc += len(b)
        out.append("%d X %s\n%d %d $%X Z" % (start, "\n  ".join(words), start, a.pc, zlib.crc32(mem)))
    open("build/asmcheck.fs", "w", newline="\n").write(">IN @ FROM !\n%s\nPREVIOUS\nCR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR\n" % "\n".join(out))
    print("%d instructions, %d checks" % (len(kinds), len(out)))


def gfxcheck(name):
    """The picture that gfxtest.fs draws: places of it and their colours; how many are wrong"""
    dots = open(name).read().split() if os.path.exists(name) else []
    if len(dots) != 1280 * 720:
        print("WRONG: the graphics' picture has %d dots" % len(dots))
        return 1
    # the paper is colour $20, a grey; the copper makes it blue below line 299, dark red below 499, grey below 700
    wrong = 0
    for x, y, want, what in (
            (10, 299, "222222", "paper"), (10, 300, "0000ff", "the copper, blue"), (10, 499, "0000ff", "blue"), (10, 500, "800000", "dark red"), (1270, 700, "800000", "dark red"), (1270, 701, "404040", "grey"),
            (99, 100, "222222", "left of the rectangle"), (100, 100, "c04020", "the rectangle"), (299, 119, "c04020", "its right edge"), (300, 119, "222222", "right of it"), (120, 249, "c04020", "its last line"),
            (200, 200, "df9f8f", "the rectangle through the white one"), (320, 200, "515151", "the paper through the white one"), (349, 269, "515151", "its corner"), (350, 269, "222222", "beside it"),
            (400, 100, "00ff00", "the frame"), (409, 120, "00ff00", "the frame"), (410, 110, "222222", "in the frame"), (459, 139, "00ff00", "its corner"),
            (500, 100, "00ffff", "the line"), (550, 150, "00ffff", "the line"), (599, 199, "00ffff", "the line's end"), (551, 150, "222222", "beside the line"),
            (700, 150, "ffff00", "the disc"), (750, 150, "ffff00", "its right end"), (751, 150, "222222", "beside it"), (736, 186, "222222", "beside it"),
            (800, 400, "c04020", "the copy"), (900, 500, "df9f8f", "the copy"), (999, 400, "c04020", "the copy's right edge"), (1000, 400, "0000ff", "right of the copy"),
            (200, 400, "00ff00", "sprite 0"), (208, 400, "ff0000", "sprite 0"), (215, 411, "ff0000", "sprite 0"), (212, 412, "0000ff", "its hole"), (211, 415, "ff0000", "sprite 0"), (216, 405, "0000ff", "beside it"),
            (260, 400, "ff0000", "sprite 1, turned round"), (323, 431, "00ff00", "sprite 1, 4 times as large"), (291, 431, "ff0000", "sprite 1"), (260, 463, "0000ff", "its hole"),
            (326, 442, "007f7f", "sprite 2, half through"), (331, 441, "7f007f", "sprite 2"), (331, 451, "7f7f00", "sprite 2 before sprite 3"), (341, 461, "ff0000", "sprite 3"),
            (900, 520, "00ff00", "sprite 4"), (1270, 645, "800000", "the text window")):
        got = dots[y * 1280 + x].lower()
        if max(abs(int(got[i:i + 2], 16) - int(want[i:i + 2], 16)) for i in (0, 2, 4)) > 1:
            wrong += 1
            print("WRONG: the picture at %d %d (%s): %s, not %s" % (x, y, what, got, want))
    # "Graphics" at 100 300, white, in the font 8 of 8 x 16: every row of font 0 twice
    glyphs = [bytes.fromhex(l) for l in open("../display/fonts.hex") if not l.startswith("//")]
    for i, c in enumerate(b"Graphics"):
        for y in range(16):
            for x in range(8):
                want = "ffffff" if glyphs[c][y // 2] >> 7 - x & 1 else "0000ff"
                if dots[(300 + y) * 1280 + 100 + 8 * i + x].lower() != want:
                    print("WRONG: the picture's letter %c, row %d" % (c, y))
                    return wrong + 1
    return wrong


def floatcheck():
    """build/floatcheck.fs: numbers and what float.fs must make of them. Arithmetic, reading and printing: exact, as Python has them.
    build/funccheck.fs: the functions, worked out here with 420 decimals; NEAR says how many units in the last place may be missing"""
    import decimal as d
    d.getcontext().prec = 420
    D, rnd, out = d.Decimal, random.Random(8), []
    bits = lambda x: struct.unpack("<Q", struct.pack("<d", x))[0]
    real = lambda b: struct.unpack("<d", struct.pack("<Q", b))[0]
    h = lambda x: "$%X" % bits(float(x))
    pick, uni = rnd.choice, rnd.uniform

    def write(name, lines):
        open("build/%s.fs" % name, "w", newline="\n").write("%s\nCR TESTS @ . .( tests, ) WRONG @ . .( wrong) CR\n" % "\n".join(lines))
        print(name, len(lines), "lines")

    def series(x, term):                           # the sum of term(n, the last one) until it no longer matters
        s = t = x
        n = 0
        while abs(t) > abs(s) * D(10) ** -80 + D(10) ** -400:
            n += 1
            t = term(n, t)
            s += t
        return s

    def atan(x):
        if x < 0:
            return -atan(-x)
        if x > 1:
            return pi / 2 - atan(1 / x)
        if x > D("0.1"):
            return 2 * atan(x / (1 + (1 + x * x).sqrt()))
        p = x
        s, n = x, 1
        while abs(p) > D(10) ** -80 * abs(x) and p:
            p, n = -p * x * x, n + 2
            s += p / n
        return s

    pi = 0
    for n, k in ((5, 16), (239, -4)):
        t, s, i = D(1) / n, D(0), 1
        while t > D(10) ** -418:
            s, t, i = s + (t if i % 4 == 1 else -t) / i, t / (n * n), i + 2
        pi += k * s

    def sincos(x):
        x = D(x)
        n = int((x / (pi / 2)).to_integral_value())
        y = x - n * pi / 2
        s = series(y, lambda i, t: -t * y * y / (2 * i * (2 * i + 1))) if y else y
        c = series(D(1), lambda i, t: -t * y * y / (2 * i * (2 * i - 1)))
        return [(s, c), (c, -s), (-s, -c), (-c, s)][n % 4]

    # reading
    texts = ["0E", "-0E", "1E", "-2E", "1.5E0", "1E-3", ".5E", "1.E5", "+3e+2", "9007199254740993E", "9007199254740993.0000000000000000000000000000001E", "1.7976931348623157E308",
             "1.7976931348623158079E308", "4.9E-324", "2.4703282292062328E-324", "2.4703282292062327E-324", "2.2250738585072011E-308", "2.2250738585072014E-308", "1E-400", "1E22", "1E23", "123456789012345678901234567890E",
             "0.000000000000000000000000000000000001E", "1E-99999999", "0E99999999", "8.5E-5000"]
    # half way between two denormals, with all its digits: also those behind some 750 decide
    d.getcontext().prec = 1200
    half = "{:f}".format((2 * 12345 + 1) * D(2) ** -1075)[2:].lstrip("0")
    shift = len("{:f}".format((2 * 12345 + 1) * D(2) ** -1075)) - 2
    d.getcontext().prec = 420
    long = [half + "E-%d" % shift, half + "0" * 80 + "1E-%d" % (shift + 81), half[:-1] + "4" + "9" * 90 + "E-%d" % (shift + 90)]
    for _ in range(60):
        texts.append("%s%s%sE%d" % (pick(["", "-"]), rnd.randrange(10 ** rnd.randrange(1, 25)), pick(["", ".", ".%d" % rnd.randrange(10 ** rnd.randrange(1, 12))]), rnd.randrange(-330, 285)))
    for _ in range(30):                            # those half way between two floats, and beside them
        m, e = rnd.randrange(2 ** 53, 2 ** 54) | 1, rnd.randrange(-60, 100)
        texts.append("{:f}E".format(D(m) * D(2) ** e + pick([0, 0, D(10) ** -70, -D(10) ** -70])))
    texts = [t for t in texts if len(t) < 170]
    for t in texts:
        out.append('$%X S" %s" IN' % (bits(float(t + ("0" if t[-1] in "Ee" else ""))), t))
    for t in long:                                 # longer than a string of S" may be
        out.append("$%X TEXT %s\n%s" % (bits(float(t)), "\n".join("+T " + t[i:i + 100] for i in range(0, len(t), 100)), "LONG"))
    # printing: the shortest text that is this number again, as Python's
    shown = [1.0, 0.1, 100.0, 1e21, 1e22, 1e-6, 1e-7, 123456.789, -0.00125, 5e-324 * 0 + 1.7976931348623157e308, 2.2250738585072014e-308, 1 / 3, 2 / 3, 9007199254740992.0, 0.5, 1e23, 9.5e-5, 4503599627370497.5]
    shown += [real(rnd.randrange(0x0010000000000000, 0x7FF0000000000000)) for _ in range(40)] + [uni(-1000, 1000) for _ in range(20)] + [round(uni(0, 1e6), rnd.randrange(6)) for _ in range(20)]
    for v in shown:
        sign, digits, e = D(repr(v)).normalize().as_tuple()
        s = "".join(map(str, digits))
        X = len(s) - 1 + e
        fs = "-" * sign + s[0] + ("." + s[1:] if len(s) > 1 else "") + "E%d" % X
        f = fs if not -7 <= X < 21 else "-" * sign + ("{:f}".format(D(s + "E%d" % e)) + ("." if e >= 0 else ""))
        out.append('%s S" %s" S" %s" OUT' % (h(v), f, fs))
    # one instruction each: the FPU has its own tests, here only a few numbers
    for _ in range(12):
        a, b = uni(-9, 9), uni(-9, 9)
        out.append("%s %s F+ %s SAME %s %s F- %s SAME %s %s F* %s SAME %s %s F/ %s SAME" % sum(((h(a), h(b), h(v)) for v in (a + b, a - b, a * b, a / b)), ()))
        out.append("%s %s FMIN %s SAME %s %s FMAX %s SAME %s FSQRT %s SAME" % (h(a), h(b), h(min(a, b)), h(a), h(b), h(max(a, b)), h(abs(a)), h(math.sqrt(abs(a)))))
        for w, v in (("FLOOR", math.floor(a)), ("FCEIL", math.ceil(a)), ("FTRUNC", math.trunc(a)), ("FROUND", round(a))):
            out.append("%s %s %s F= TRUE SAME" % (h(a), w, h(v)))
        out.append("%s SF@! $%X SAME" % (h(a), bits(struct.unpack("<f", struct.pack("<f", a))[0])))
    write("floatcheck", out)
    # the functions
    out = ["VARIABLE WORST", ": NEAR ( r1 r2 n -- )  >R - ABS DUP R@ <= DUP IF OVER WORST @ MAX WORST ! THEN  DUP 0= IF CR OVER . .\"  units: \" THEN CHECKED DROP RDROP ;   // in units in the last place", ">IN @ FROM !"]

    def near(n, call, value):
        out.append("%s %s %d NEAR" % (call, h(value), n))

    exps = [0.0, 1.0, -1.0, 1e-20, 709.7, -745.0, -720.3, 0.5, 0.34657, 0.34658] + [uni(-20, 20) for _ in range(15)] + [uni(-740, 709) for _ in range(15)]
    for x in exps:
        near(2, h(x) + " FEXP", D(x).exp())
    logs = [1.0, 2.0, 10.0, 0.5, 5e-324, 1e-310, 1.7976931348623157e308, 1.0000000000000002, 0.9999999999999999, 1.4142135623730951, 1.4142135623730954] + [real(rnd.randrange(1, 0x7FF0000000000000)) for _ in range(12)] + [uni(0.5, 2) for _ in range(15)]
    for x in logs:
        near(0, h(x) + " FLN", D(x).ln())
        near(0, h(x) + " FLOG", D(x).log10())
    for k in list(range(0, 23)) + [100, 200, 307, 308]:
        near(0, "1E%d FLOG" % k, k)
    angles = [0.0, 1e-300, 1e-9, 0.7853981633974483, 0.7853981633974484, 1.5707963267948966, 3.141592653589793, 6.283185307179586, 1e22, 1.7976931348623157e308, 6381956970095103.0 * 2.0 ** 797, 100.0, 5.0, 2.0 ** 60]
    angles += [uni(-7, 7) for _ in range(20)] + [real(rnd.randrange(0x3FF0000000000000, 0x7FF0000000000000)) for _ in range(12)]
    for x in angles:
        s, c = sincos(x)
        near(2, h(x) + " FSIN", s)
        near(2, h(x) + " FCOS", c)
        near(4, h(x) + " FTAN", s / c)
    tans = [0.0, 1.0, -1.0, 0.4374, 0.4376, 2.4374, 2.4376, 1e-9, 1e300] + [uni(-5, 5) for _ in range(20)]
    for x in tans:
        near(2, h(x) + " FATAN", atan(D(x)))
    for _ in range(24):
        x, y = pick([uni(-3, 3), uni(-1e9, 1e9), pick([-1, 1]) * 1e-200, 0.0]), uni(-3, 3)
        a = atan(D(y) / D(x)) if x else pi / 2 * (1 if y > 0 else -1)
        near(3, "%s %s FATAN2" % (h(y), h(x)), a + (0 if x >= 0 else pi if y >= 0 else -pi))
    for x in [0.0, 1.0, -1.0, 0.5, -0.5, 0.9999999, 1e-9] + [uni(-1, 1) for _ in range(12)]:
        r = ((1 - D(x)) * (1 + D(x))).sqrt()
        asin = atan(D(x) / r) if r else pi / 2 * int(x)
        near(3, h(x) + " FASIN", asin)
        near(3, h(x) + " FACOS", pi / 2 - asin)
    powers = [(2.0, 0.5), (10.0, -1.0), (2.0, -1074.0), (2.0, 1023.0), (10.0, 308.0), (1.0000001, 1e9), (0.9999999999, -1e12), (-2.0, 33.0), (-2.0, 34.0), (-3.0, -35.0), (5e-324, 0.25), (-1.5, 3.0), (3.0, 32.0)]
    powers += [(uni(0, 10), uni(-20, 20)) for _ in range(20)] + [(10 ** uni(-30, 30), uni(-10, 10)) for _ in range(12)]
    for x, y in powers:
        v = abs(D(x)) ** D(y)
        near(3, "%s %s F**" % (h(x), h(y)), v if x > 0 or y % 2 == 0 else -v)
    for x in [-3.0, 0.0, 22.0, 100.0, -307.0, 0.5, 2.5, -100.25]:
        near(3 if x % 1 else 0, h(x) + " FALOG", D(10) ** D(x))
    out.append("CR WORST @ . .( units in the last place)")
    write("funccheck", out)


def left(i):
    return i * 37 % 0x4000 + 1


def right(i):
    return -(i % 2900 * 11 + 1)


def soundfiles():
    """build/sound.blk: file.fb's blocks, and from block 1500 on the sounds of playtest.fs"""
    def wav(chans, rate, bits, data, extra=b"", tag=1):
        fmt = struct.pack("<HHIIHH", tag, chans, rate, rate * chans * bits // 8, chans * bits // 8, bits) + (b"\x16\0" + bytes(22) if tag != 1 else b"")
        body = b"WAVE" + extra + b"fmt " + struct.pack("<I", len(fmt)) + fmt
        body += b"data" + struct.pack("<I", len(data)) + data
        return b"RIFF" + struct.pack("<I", len(body)) + body

    def s16(n, both=True):
        return b"".join(struct.pack("<hh", left(i), right(i)) if both else struct.pack("<h", right(i)) for i in range(n))
    odd = b"LIST" + struct.pack("<I", 4041) + b"x" * 4042      # so that a sample lies in two blocks
    a = wav(2, 48000, 16, s16(700), odd)
    assert a.index(b"data") + 8 == 4094
    files = [(1500, a), (1502, wav(1, 24000, 8, bytes(right(i) & 255 for i in range(300)))), (1503, wav(1, 48000, 16, s16(300, False), tag=0xFFFE)),
             (1504, wav(2, 48000, 8, bytes(b for i in range(200) for b in (left(i) & 255, right(i) & 255)))), (1505, s16(300)),
             (1506, wav(2, 96000, 16, s16(10))), (1507, b"RIFX" + bytes(96)), (1508, wav(2, 48000, 24, bytes(56))), (1509, wav(2, 48000, 16, s16(8000)))]
    print("sounds: " + " ".join("%d:%d" % (n, len(f)) for n, f in files))
    out = bytearray(open("build/file.blk", "rb").read())
    for n, f in files:
        out += bytes((n - 1024) * 4096 - len(out)) + f
    out += bytes(-len(out) % 4096)
    open("build/sound.blk", "wb").write(out)


PICS = 1500                                         # the pictures' first block on the card


def picfiles():
    """build/pictures.blk: file.fb's blocks, and from block 1500 on the JPEG files of pictest.fs; build/picsums.fs: where they are, and the sums of
    the pixels that ../picture/jpegmodel.c gives; build/picshown.raw: the picture that the screen must show at the end"""
    import io, subprocess
    from PIL import Image

    def drawn(w, h):                                # colours that run, stripes and a disc
        m = Image.new("RGB", (w, h))
        m.putdata([(255 - x * 255 // w, 40, 200) if (x - w // 2) ** 2 + (y - h // 2) ** 2 < (h // 3) ** 2 else
                   (x * 255 // w, y * 255 // h, 255 if x // 9 % 5 == 0 else 60) for y in range(h) for x in range(w)])
        return m

    def jpeg(m, **k):
        f = io.BytesIO()
        m.save(f, "JPEG", **k)
        return f.getvalue()

    def model(data, shrink=0, fmt=2):               # the pixels, the lines about each picture: [kind, width, height, .., error, blocks left out]
        open("build/pic.jpg", "wb").write(data)
        subprocess.run(["../picture/build/jpegmodel", "build/pic.jpg", "build/pic.raw", "shrink=%d" % shrink, "fmt=%d" % fmt, "info=build/pic.info"], check=True, stdout=subprocess.DEVNULL)
        return open("build/pic.raw", "rb").read(), [[int(x, 16) for x in l.split()] for l in open("build/pic.info")]

    def total(raw, fmt=2):                          # SUMMED in pictest.fs
        s = 0
        for p in struct.unpack("<%d%s" % (len(raw) // (2 * fmt), "HI"[fmt - 1]), raw):
            s = (s ^ p) * 0x9E3779B97F4A7C15 & (1 << 64) - 1
        return s

    def stretched(raw, w, h, w2, h2):
        p = struct.unpack("<%dI" % (w * h), raw)
        return struct.pack("<%dI" % (w2 * h2), *(p[(2 * y + 1) * h // (2 * h2) * w + (2 * x + 1) * w // (2 * w2)] for y in range(h2) for x in range(w2)))

    a, b = jpeg(drawn(61, 43), quality=90, subsampling=0), jpeg(drawn(150, 101), quality=80, subsampling=2)
    c = jpeg(drawn(120, 80), quality=85, subsampling=2, restart_marker_blocks=5)
    large, last = jpeg(drawn(1500, 90), quality=70, subsampling=1), jpeg(drawn(1400, 700), quality=80, subsampling=2)
    grey = jpeg(drawn(97, 33).convert("L"), quality=75)
    progressive = jpeg(drawn(61, 43), progressive=True)
    r = random.Random(1)
    while True:                                     # some of its blocks are lost, and not the first ones
        hurt = bytearray(c)
        for _ in range(3):
            hurt[r.randrange(len(c) // 2, len(c) - 20)] = r.randrange(255)
        raw, info = model(bytes(hurt))
        if len(info) == 1 and info[0][4:] and info[0][-2] == 3 and info[0][-1] > 1:
            break
    cut = b[:len(b) // 2]
    files = dict(A=a, B=b, HURT=bytes(hurt), CUT=cut, LARGE=large, LAST=last, GREY=grey, PROG=progressive, NONE=bytes(range(200)) * 30, HEAD=a[:100],
                 FILM=a + b"between" + b + grey + a, MIX=progressive + a)
    out, at, text = bytearray(open("build/file.blk", "rb").read()), PICS, ""
    assert len(out) <= (1100 - 1024) * 4096
    for name, f in files.items():
        out += bytes((at - 1024) * 4096 - len(out)) + f
        text += "%d CONSTANT %s-AT   %d CONSTANT %s-LEN\n" % (at, name, len(f), name)
        at += (len(f) + 4095) // 4096
    text += "%d CONSTANT PICS-END\n" % at
    open("build/pictures.blk", "wb").write(out + bytes(-len(out) % 4096))
    for name, f, shrink, fmt in (("A0", a, 0, 2), ("A1", a, 1, 1), ("B0", b, 0, 2), ("B2", b, 2, 2), ("B3", b, 3, 1), ("GREY0", grey, 0, 2), ("LARGE1", large, 1, 2), ("HURT0", bytes(hurt), 0, 2), ("CUT0", cut, 0, 2)):
        raw, info = model(f, shrink, fmt)
        assert len(info) == 1
        text += "$%X CONSTANT %s-SUM   %d CONSTANT %s-BAD\n" % (total(raw, fmt), name, max(info[0][-1], info[0][-2] != 0), name)
    text += "$%X CONSTANT SMALL-SUM\n" % total(stretched(model(b, 3)[0], 19, 13, 10, 6))      # 150 x 101 into 10 x 30 pixels
    open("build/picsums.fs", "w", newline="\n").write(text)
    open("build/picshown.raw", "wb").write(model(last, 1)[0])
    print("pictures: " + " ".join("%s:%d" % (n, len(f)) for n, f in files.items()))


def piccheck(name):
    """The screen at the end of pictest.fs: a picture of 1400 x 700 pixels at half its size, in the middle, black around it; the text's rows are left out"""
    dots = open(name).read().split() if os.path.exists(name) else []
    if len(dots) != 1280 * 720:
        print("WRONG: the JPEG's picture has %d dots" % len(dots))
        return 1
    p = struct.unpack("<%dI" % (700 * 350), open("build/picshown.raw", "rb").read())
    bad = [(x, y) for y in range(640) for x in range(1280)
           if int(dots[y * 1280 + x], 16) != (p[(y - 185) * 700 + x - 290] & 0xFFFFFF if 290 <= x < 990 and 185 <= y < 535 else 0)]
    if bad:
        print("WRONG: the JPEG's picture, %d dots, the first at %d %d: %s" % (len(bad), *bad[0], dots[bad[0][1] * 1280 + bad[0][0]]))
    return bool(bad)


US, PEER, ROUTER = bytes.fromhex("021122334455"), bytes.fromhex("0a5b6c7d8e9f"), bytes.fromhex("0affeeddccbb")
ALL = b"\xff" * 6


def netsum(b):
    b += b"\0" * (len(b) & 1)
    s = sum(struct.unpack(">%dH" % (len(b) // 2), b))
    while s >> 16:
        s = (s & 0xFFFF) + (s >> 16)
    return s ^ 0xFFFF


def ip4(s):
    return bytes(map(int, s.split(".")))


def packet(dst, src, proto, to, frm, data, options=b"", frag=0x4000, wrong=0, ident=0, longer=0):
    """a frame with an IP packet"""
    h = lambda c: struct.pack(">BBHHHBBH", 0x45 + len(options) // 4, 0, 20 + len(options) + len(data) + longer, ident, frag, 64, proto, c) + ip4(frm) + ip4(to) + options
    return dst + src + b"\x08\0" + h(netsum(h(0)) ^ wrong) + data


def icmp(kind, ident, seq, data, wrong=0):
    m = lambda c: struct.pack(">BBHHH", kind, 0, c, ident, seq) + data
    return m(netsum(m(0)) ^ wrong)


def udp(to, frm, dport, sport, data, wrong=0, none=False, n=0):
    n = n or 8 + len(data)
    m = lambda c: struct.pack(">HHHH", sport, dport, n, c) + data
    c = netsum(ip4(frm) + ip4(to) + struct.pack(">HH", 17, n) + m(0)) or 0xFFFF
    return m(0 if none else c ^ wrong)


def arp(dst, src, op, smac, sip, tmac, tip):
    return dst + src + struct.pack(">HHHBBH", 0x806, 1, 0x800, 6, 4, op) + smac + ip4(sip) + tmac + ip4(tip)


def zerosum():
    """two bytes whose UDP checksum is 0, which goes out as $FFFF"""
    return udp("10.0.0.9", "10.0.0.7", 777, 5000, b"\0\0")[6:8]


def netframes():
    """build/netframes.fs: frames from others, that nettest.fs sends so that they come back to it"""
    me, peer = "10.0.0.7", "10.0.0.9"
    echo = lambda **k: packet(US, PEER, 1, me, peer, icmp(8, 0x1234, 5, bytes(range(33)), k.pop("bad", 0)), **k)
    dgram = lambda text, u={}, **k: packet(US, PEER, 17, me, peer, udp(me, peer, 5000, 777, text, **u), **k)
    frames = {
        "ARP-ASKS": arp(ALL, PEER, 1, PEER, peer, bytes(6), me), "ARP-OTHER": arp(ALL, PEER, 1, PEER, "10.0.0.8", bytes(6), "10.0.0.77"),
        "ARP-ROUTER": arp(ALL, ROUTER, 1, ROUTER, "10.0.0.1", bytes(6), me), "ARP-ODD": arp(ALL, PEER, 1, PEER, "10.0.0.8", bytes(6), me).replace(b"\x06\x04", b"\x06\x05"),
        "ECHO": echo(), "ECHO-OPTIONS": echo(options=b"\x01\x01\x01\0"), "ECHO-BAD": echo(bad=0x100), "ECHO-HEAD": echo(wrong=1), "ECHO-PART": echo(frag=0x2000),
        "ECHO-LONG": echo(longer=40), "ECHO-ALL": packet(ALL, PEER, 1, "10.0.0.255", peer, icmp(8, 1, 2, b"abcd")), "ECHO-OTHER": packet(US, PEER, 1, "10.0.0.8", peer, icmp(8, 1, 2, b"abcd")),
        "UDP-GOOD": dgram(b"hello"), "UDP-NOSUM": dgram(b"nosum", {"none": True}), "UDP-BAD": dgram(b"wrong", {"wrong": 1}), "UDP-LONG": dgram(b"wrong", {"n": 200}),
        "UDP-SHORT": dgram(b"short", {"none": True, "n": 33}, longer=20), "UDP-EMPTY": dgram(b""), "UDP-OPTIONS": dgram(b"options!", options=b"\x01\x01\x01\0")}
    options = bytes.fromhex("3501") + b"%c" + bytes.fromhex("00 3604 0a000001 3304 00015180 0104 ffffff00 0308 0a000001 0a000002 0604 0a000002 ff")
    with open("build/netframes.fs", "w", newline="\n") as f:
        for name, b in list(frames.items()) + [("DH-GIVES", options.replace(b"%c", b"\2")), ("ZERO-SUM", zerosum())]:
            f.write("CREATE %s %d ,\n" % (name, len(b)))
            for i in range(0, len(b), 24):
                f.write(" ".join("%d C," % c for c in b[i:i + 24]) + "\n")
    return frames


def wire(name, injected):
    """(wrong, the frames that we sent, without the packets' numbers)"""
    wrong, seen = 0, []
    for i, l in enumerate(open(name).read().split()):
        b = bytes.fromhex(l)
        def bad(what):
            print("WRONG: frame %d: %s: %s" % (i, what, l[:200]))
            return 1
        if b[:8] != b"\x55" * 7 + b"\xd5" or len(b) < 72 or zlib.crc32(b[8:-4]) != struct.unpack("<I", b[-4:])[0]:
            wrong += bad("preamble, length or checksum")
            continue
        b = b[8:-4]
        if any(b == x + bytes(max(0, 60 - len(x))) for x in injected):
            continue
        if b[6:12] != US:
            wrong += bad("not from us")
        if b[12:14] == b"\x08\x06":
            seen.append(b[:42])
            continue
        n = struct.unpack(">H", b[16:18])[0]
        if b[12:15] != b"\x08\0\x45" or netsum(b[14:34]) or n + 14 > len(b) or b[22] != 64:
            wrong += bad("the IP header")
            continue
        p, frm, to = b[34:14 + n], b[26:30], b[30:34]
        if b[23] == 17 and (struct.unpack(">H", p[4:6])[0] != len(p) or p[6:8] == b"\0\0" or netsum(frm + to + b"\0\x11" + p[4:6] + p)) or b[23] == 1 and netsum(p) or b[23] == 6 and netsum(frm + to + b"\0\6" + struct.pack(">H", len(p)) + p):
            wrong += bad("the checksum or the length of UDP, TCP or ICMP")
        seen.append(b[:18] + b"\0\0" + b[20:24] + b"\0\0" + b[26:14 + n])      # without its number and the header's checksum
    return wrong, seen


def netcheck(name):
    """all frames that went out: each must be right in itself, and the answers to netframes() are these"""
    wrong, seen = wire(name, set(netframes().values()))
    def want(what, f, times=1):
        if f[12:14] == b"\x08\0":
            f = f[:18] + b"\0\0" + f[20:24] + b"\0\0" + f[26:]
        if seen.count(f) != times:
            print("WRONG: %s: %d times, not %d" % (what, seen.count(f), times))
            return 1
        return 0
    me, peer, data = "10.0.0.7", "10.0.0.9", bytes(range(33))
    wrong += want("ARP to all", arp(ALL, US, 1, US, me, bytes(6), me)) + want("ARP to itself", arp(US, US, 2, US, me, US, me))
    wrong += want("ARP's answer", arp(PEER, US, 2, US, me, PEER, peer)) + want("ARP's answer to the router", arp(ROUTER, US, 2, US, me, ROUTER, "10.0.0.1"))
    wrong += want("ARP for nobody", arp(ALL, US, 1, US, me, bytes(6), "10.0.0.55"), 4)
    wrong += want("the echo", packet(PEER, US, 1, peer, me, icmp(0, 0x1234, 5, data)), 2)
    wrong += sum(f[23] == 1 and f[34] == 0 and f[:6] == PEER for f in seen) != 2
    wrong += want("UDP to the peer", packet(PEER, US, 17, peer, me, udp(peer, me, 777, 5000, b"Hallo"))) + want("UDP through the router", packet(ROUTER, US, 17, "8.8.4.4", me, udp("8.8.4.4", me, 53, 5000, b"Hallo")))
    wrong += want("a checksum of 0", packet(PEER, US, 17, peer, me, udp(peer, me, 777, 5000, zerosum())))
    wrong += want("UDP to all", packet(ALL, US, 17, "10.0.0.255", me, udp("10.0.0.255", me, 777, 5000, b"")))
    dh = [f[42:] for f in seen if f[34:38] == b"\0\x44\0\x43" and f[:6] == ALL and f[26:34] == bytes(4) + b"\xff" * 4]
    head = lambda x: b"\1\1\6\0" + x[4:8] + b"\0\0\x80\0" + bytes(16) + US + bytes(202) + bytes.fromhex("63825363")
    tail = [bytes.fromhex("350101 3703010306 ff"), bytes.fromhex("350103 36040a000001 32040a00000c 3703010306 ff")]
    if len(dh) != 2 or any(x != (head(x) + t).ljust(300, b"\0") for x, t in zip(dh, tail)) or dh[0][4:8] != dh[1][4:8]:
        wrong += 1
        print("WRONG: DHCP's messages: " + " ".join(x.hex() for x in dh)[:1500])
    return int(wrong)


def tcp(to, frm, dport, sport, seq, ack, bits, data=b"", room=16384, options=b"", wrong=0):
    m = lambda c: struct.pack(">HHIIBBHHH", sport, dport, seq & 0xFFFFFFFF, ack & 0xFFFFFFFF, 80 + len(options) * 4, bits, room, c, 0) + options + data
    return m(netsum(ip4(frm) + ip4(to) + struct.pack(">HH", 6, 20 + len(options) + len(data)) + m(0)) ^ wrong)


FIN, SYN, RST, PSH, ACK = 1, 2, 4, 8, 16
THEIRS, OURS = 0xFFFFFFFD, 0xFFFFFFF0                # the first numbers: both sides wrap soon
FILLED = bytes(i * 7 + (i >> 8) & 255 for i in range(20000))


def inetframes():
    """build/inetframes.fs: what inettest.fs hears from others"""
    me, peer = "10.0.0.7", "10.0.0.9"
    q = b"\0\0\1\0\0\1\0\0\0\0\0\0" + b"\3www\7example\3org\0\0\1\0\1"
    reply = lambda flags, n, rest: b"\0\0" + struct.pack(">HHH", flags, 1, n) + q[8:] + rest
    record = lambda kind, data: b"\xc0\x0c" + struct.pack(">HHIH", kind, 1, 300, len(data)) + data
    good = record(5, b"\4host\xc0\x10") + b"\4host\xc0\x10" + record(1, bytes([93, 184, 216, 34]))[2:]
    data = bytes(i * 5 + (i >> 8) & 255 for i in range(1104))
    img = image.wrap(data)
    d = netsend.pieces(img)
    prog = image.make(bytes(range(200)))
    tf = lambda b: packet(US, PEER, 17, me, peer, udp(me, peer, 69, 2000, b))
    def seg(seq, bits, data=b"", ack=1, sport=4000, dport=80, room=1200, **k):
        return packet(US, PEER, 6, me, peer, tcp(me, peer, dport, sport, THEIRS + seq, OURS + ack if bits & ACK else 0, bits, data, room, **k))
    frames = {
        "DN-ASKS": q, "DN-GOOD": reply(0x8180, 2, good), "DN-NONE": reply(0x8183, 0, b""), "DN-CUT": reply(0x8180, 1, good[-16:-2]), "DN-ODD": reply(0x8180, 1, record(28, bytes(16))),
        "TF-DATA": data, "TF-ASK": tf(netsend.asks("a.blk")), "TF-1": tf(d[0]), "TF-2": tf(d[1]), "TF-3": tf(d[2]), "TF-BAD": tf(d[2][:-1] + b"?"), "TF-PROG": prog, "TF-P": tf(netsend.pieces(prog)[0]),
        "TC-NOPORT": seg(0, SYN, dport=82), "TC-NOACK": seg(5, ACK, b"abc", dport=82), "TC-NORST": seg(5, RST, dport=82),
        "TC-SYN": seg(0, SYN, options=b"\1\2\4\3\xe8\0\0\0"), "TC-ACK": seg(1, ACK), "TC-BAD": seg(1, ACK, b"wrong", wrong=1), "TC-LATE": seg(6, ACK, b"world"),
        "TC-DATA": seg(1, ACK | PSH, b"hello"), "TC-OVER": seg(4, ACK, b"lo, you"), "TC-GOT1": seg(11, ACK, ack=1201, room=5000), "TC-GOT2": seg(11, ACK, ack=1501),
        "TC-FUTURE": seg(11, ACK, b"no", ack=1600), "TC-RSTBAD": seg(1, RST), "TC-FIN": seg(11, FIN | ACK, b"!", ack=1501), "TC-LAST": seg(13, ACK, ack=1502),
        "TC-RST1": seg(1, RST), "TC-SYN2": seg(0, SYN, sport=4001), "TC-ACK2": seg(1, ACK, sport=4001), "TC-RST2": seg(1, RST | ACK, sport=4001),
        "TC-ANSWER": seg(0, SYN | ACK, sport=7000, dport=3000), "TC-WRONG": seg(0, SYN | ACK, sport=7000, dport=3000, ack=2), "TC-NO": seg(0, RST | ACK, sport=7000, dport=3000)}
    fsfile("build/inetframes.fs", frames)
    return frames


def fsfile(name, frames):
    with open(name, "w", newline="\n") as f:
        for name, b in frames.items():
            f.write("CREATE %s %d ,\n" % (name, len(b)))
            for i in range(0, len(b), 24):
                f.write(" ".join("%d C," % c for c in b[i:i + 24]) + "\n")


def inetcheck(name):
    me, peer = "10.0.0.7", "10.0.0.9"
    wrong, seen = wire(name, set(inetframes().values()))
    def want(what, f, times=1):
        if f[12:14] == b"\x08\0":
            f = f[:18] + b"\0\0" + f[20:24] + b"\0\0" + f[26:]
        if seen.count(f) != times:
            print("WRONG: %s: %d times, not %d" % (what, seen.count(f), times))
            return 1
        return 0
    def out(seq, bits, data=b"", ack=1, room=16384, dport=4000, sport=80, **k):
        return packet(PEER, US, 6, peer, me, tcp(peer, me, dport, sport, OURS + seq, THEIRS + ack if bits & ACK else 0, bits, data, room, **k))
    mss = b"\2\4\5\xb4"
    wrong += want("RST for a SYN", packet(PEER, US, 6, peer, me, tcp(peer, me, 4000, 82, 0, THEIRS + 1, RST | ACK))) + want("RST for an ACK", out(1, RST, sport=82))
    wrong += want("SYN ACK", out(0, SYN | ACK, options=mss), 4) + want("SYN ACK to the second one", out(0, SYN | ACK, dport=4001, options=mss))
    wrong += want("ACK of what is missing", out(1, ACK)) + want("ACK of hello", out(1, ACK, ack=6, room=16379), 2) + want("ACK of the overlap", out(1, ACK, ack=11, room=16374))
    wrong += want("there is room again", out(1, ACK, ack=11))
    for a, b in ((0, 1000), (1000, 1200), (1200, 1500)):
        wrong += want("the bytes from %d" % a, out(1 + a, ACK | PSH, FILLED[a:b], ack=11))
    wrong += want("ACK of nonsense", out(1501, ACK, ack=11), 3) + want("ACK of FIN", out(1501, ACK, ack=13, room=16383), 2)
    wrong += want("our FIN", out(1501, FIN | ACK, ack=13)) + want("RST for the late ACK", out(1502, RST)) + want("RST for the ACK of the first one", out(1, RST))
    call = lambda *a, **k: out(*a, dport=7000, sport=3000, **k)
    wrong += want("our ACK", call(1, ACK)) + want("RST for a wrong answer", call(2, RST)) + want("RST when nobody hears us", call(7, RST | ACK))
    for what, f, least, most in (("our SYN", call(0, SYN, options=mss), 5, 7), ("the five bytes", call(1, ACK | PSH, FILLED[:5]), 4, 20), ("our FIN again", call(6, FIN | ACK), 4, 4)):
        f = f[:18] + b"\0\0" + f[20:24] + b"\0\0" + f[26:]
        if not least <= seen.count(f) <= most:
            wrong += 1
            print("WRONG: %s: %d times" % (what, seen.count(f)))
    tf = lambda b: packet(PEER, US, 17, peer, me, udp(peer, me, 2000, 69, b))
    for what, b, least in [("block %d confirmed" % i, struct.pack(">HH", 4, i), n) for i, n in enumerate((3, 2, 2, 1))] + [("the error", b"\0\5\0\0bad image\0", 1)]:
        f = tf(b)
        if seen.count(f[:18] + b"\0\0" + f[20:24] + b"\0\0" + f[26:]) < least:
            wrong += 1
            print("WRONG: TFTP: %s: too few" % what)
    return int(wrong)


def soundcheck(name, files):
    """what the bench has heard against what soundtest.fs plays, or playtest.fs (files): the sounds in their order, each sample"""
    heard = [int(l, 16) for l in open(name).read().split() if len(l) == 8]
    wrong, at = 0, 0

    def both(l, r):
        return (r & 0xFFFF) << 16 | l & 0xFFFF

    def bytes8(x):
        return ((x & 255) - 128) * 256

    def expect(what, sound, behind=0):
        """the next sound that is heard must be this one, then silence"""
        nonlocal wrong, at
        while at < len(heard) and heard[at] == 0:
            at += 1
        got = heard[at:at + len(sound)]
        at += len(sound)
        if got != sound or behind is not None and heard[at:at + 1] != [behind]:
            wrong += 1
            k = next((i for i, (x, y) in enumerate(zip(got, sound)) if x != y), len(got))
            print("WRONG: heard, %s: from sample %d on %s for %s" % (what, k, ["%08x" % x for x in heard[at - len(sound) + k:][:4]], ["%08x" % x for x in sound[k:][:4]]))
            while at < len(heard) and any(heard[at:at + 8]):
                at += 1
    s16 = lambda n: [both(left(i), right(i)) for i in range(n)]
    if not files:
        at = heard.index(both(2500, 5000)) if both(2500, 5000) in heard else 0       # (short tones come before it)
        expect("the tone", [both(v // 2, v) for i in range(96) for v in [-5000 if i // 10 % 2 else 5000]])
        expect("SAMPLE2", s16(150))
        expect("SAMPLE", [both(right(i), right(i)) for i in range(40)])
        expect("the ring", s16(1500) + [both(5, 6), both(7, 8)])
        expect("before the gap", s16(100))
        expect("behind the gap", s16(50))
        expect("the late interrupt", s16(900))
        return wrong
    expect("a.wav", s16(700))
    expect("c.wav", [both(right(i), right(i)) for i in range(300)])
    expect("d.wav", [both(bytes8(left(i)), bytes8(right(i))) for i in range(200)])
    expect("e.pcm", s16(300))
    n = 0
    while at < len(heard) and heard[at] == 0:
        at += 1
    long = s16(8000)
    while n < 8000 and heard[at + n:at + n + 1] == [long[n]]:
        n += 1
    if not 500 < n < 4000 or any(heard[at + n:at + n + 8]):
        wrong += 1
        print("WRONG: heard, the task's long.wav: %d samples, then %s" % (n, heard[at + n:at + n + 3]))
    at += n
    # 24,000 samples a second: between two of them one in the middle
    b = [bytes8(right(i)) for i in range(300)]
    line = [v for x, y in zip([0] + b, b + [0]) for v in ((x + y) // 2, y)]
    line = line[:-1]
    expect("b.wav", [both(v, v) for v in line])
    return wrong


def like(pattern, text):
    return re.fullmatch("".join({"*": ".*", "?": "."}.get(c) or re.escape(c) for c in pattern), text, re.S) is not None


if sys.argv[1] == "type":
    for name, out in (("typed.txt", "test"), ("cardtyped.txt", "cardtest"), ("screentyped.txt", "screentest"), ("roomtyped.txt", "roomtest"), ("edittyped.txt", "pairtest"), ("gfxtyped.txt", "gfxtest"), ("mousetyped.txt", "mousetest"), ("pictyped.txt", "pictest")):
        open("build/%s.bin" % out, "wb").write(b"".join(d for _, d, _ in script(name)))
    sys.exit()

if sys.argv[1] == "typed":
    open(sys.argv[3], "wb").write(b"".join(d for _, d, _ in script(sys.argv[2])))
    sys.exit()

if sys.argv[1] == "net":
    netframes()
    inetframes()
    sys.exit()
if sys.argv[1] == "inet":                          # only this run
    text = open("build/inettest.txt", encoding="latin1").read()
    print(text)
    wrong = inetcheck("build/iframes.txt") + (re.search(r"\d+ tests, 0 wrong", text) is None)
    print("inettest: %d wrong" % wrong)
    sys.exit(wrong != 0)
if sys.argv[1] == "sound":
    soundfiles()
    sys.exit()
if sys.argv[1] == "pictures":
    picfiles()
    sys.exit()
if sys.argv[1] == "jpeg":                          # only this run
    text = open("build/pictest.txt", encoding="latin1").read()
    print(text)
    wrong = piccheck("build/picshown.hex") + (re.search(r"\d+ tests, 0 wrong", text) is None)
    print("pictest: %d wrong" % wrong)
    sys.exit(wrong != 0)

if sys.argv[1] == "fuzz":
    fuzz(int(sys.argv[2]), int(sys.argv[3]))
    sys.exit()

if sys.argv[1] == "float":
    floatcheck()
    sys.exit()

if sys.argv[1] == "asm":
    asmcheck()
    sys.exit()

text = open(sys.argv[2], encoding="latin1").read()
print(text)
fuzzed = open(sys.argv[4], encoding="latin1").read()
f = re.search(r"(\d+) tests, (\d+) wrong", fuzzed)
wrong = 0
m = re.search(r"(\d+) tests, (\d+) wrong", text)
if not m or m[2] != "0" or "<end;" not in text:
    wrong += 1
    print("WRONG: the tests did not end well")
if not f or f[2] != "0" or f[1] != "200" or "<end;" not in fuzzed:
    wrong += 1
    print("WRONG: the random programs\n" + fuzzed[:3000])
tasks = open(sys.argv[3], encoding="latin1").read()
t = re.search(r"(\d+) tests, (\d+) wrong", tasks)
if not t or t[2] != "0" or "<end;" not in tasks:
    wrong += 1
    print("WRONG: the tasks\n" + re.sub(r"\.{9,}", "...", tasks)[:3000])
blocks = 0
for name in (sys.argv[6], *sys.argv[9:18], sys.argv[19], sys.argv[21], sys.argv[23], sys.argv[24], sys.argv[25], sys.argv[27], sys.argv[29], sys.argv[5]):       # (the start is in the last one)
    cards = open(name, encoding="latin1").read()
    c = re.search(r"(\d+) tests, (\d+) wrong", cards)
    blocks += int(c[1]) if c else 0
    if not c or c[2] != "0" or "<end;" not in cards:
        wrong += 1
        print("WRONG: %s\n%s" % (name, cards[:3000]))
if not like("*bytes free\nsystem block 512\nsys startup block 600\nstarted nosuch ? in block 600 line 5 \n", cards.partition("\n> ")[0] + "\n"):
    wrong += 1
    print("WRONG: the start with the blocks SYSTEM and STARTUP")
screen = open(sys.argv[7], encoding="latin1").read()
c = re.search(r"(\d+) tests, (\d+) wrong", screen)
blocks += int(c[1]) if c else 0
if not c or c[2] != "0" or "<end;" not in screen:
    wrong += 1
    print("WRONG: the screen and the keyboard\n" + screen[:3000])
shown = picture(sys.argv[8])
last = screen.rfind("> FRAMES @ VSYNC")
said = (screen[:last] + screen[last:].partition("\n")[0]).split("\n")[-46:]     # what the serial port got, up to the line that waits
want = [l.rstrip() for l in said if l][-len(shown):]
if shown != want:
    wrong += 1
    print("WRONG: the picture\n  expected\n%s\n  shown\n%s" % ("\n".join(want), "\n".join(shown)))
lines = 0
for name, said in (("typed.txt", text), ("cardtyped.txt", cards), ("screentyped.txt", screen), ("roomtyped.txt", open(sys.argv[10], encoding="latin1").read()), ("edittyped.txt", open(sys.argv[14], encoding="latin1").read()), ("gfxtyped.txt", open(sys.argv[17], encoding="latin1").read()), ("mousetyped.txt", open(sys.argv[23], encoding="latin1").read()), ("pictyped.txt", open(sys.argv[29], encoding="latin1").read())):
    answers = re.split(r"(?:^|(?<=\n))> ", said)[1:]
    for i, (typed, _, want) in enumerate(script(name)):
        got = answers[i].partition("\n")[2] if i < len(answers) else "(nothing)"
        pattern = "".join(w + "\n" for w in want)
        lines += 1
        if not like(pattern, got):
            wrong += 1
            print("WRONG: %s\n  expected %r\n  got      %r" % (typed, pattern, got))
wrong += gfxcheck(sys.argv[18])
wrong += soundcheck(sys.argv[20], False) + soundcheck(sys.argv[22], True)
wrong += netcheck(sys.argv[26]) + inetcheck(sys.argv[28])
wrong += piccheck(sys.argv[30])
# every word must be used somewhere
source = open("forth.s", encoding="utf8").read()
words = re.findall(r'^\s+(?:HEAD|USERV|GLOBV|COMPARE|LOADW|STOREW|COMMA)\s+w_\w+, "((?:\\.|[^"\\])+)"', source, re.M)
words = [w.replace('\\"', '"').replace("\\\\", "\\") for w in words]
for name in ("core.fs", "tasks.fs", "wordlists.fs", "asm.fs", "screen.fs", "keyboard.fs", "blocks.fs", "editor.fs", "source/file.fb"):
    s = open(name, encoding="utf8").read()
    words += re.findall(r"^: (\S+)", s, re.M) + re.findall(r"^[^:/\s]\S* (?:CONSTANT|\(USER\)) (\S+)", s, re.M) + re.findall(r"^VARIABLE (\S+)", s, re.M)
for name in ("float.fs", "perf.fs", "graphics.fs", "sound.fs", "mouse.fs", "devices.fs", "picture.fs", "net.fs", "inet.fs"):               # (several to a line)
    words += re.findall(r"(?<!\S)(?::|CODE|CONSTANT|VARIABLE|CREATE|USER|WHOLE:) (\S+)", re.sub(r"//.*", "", open(name, encoding="utf8").read()))
words += [w for w in re.findall(r"(?<= )[A-Z0-9]+,(?= |$)", re.sub(r"(?s)(?<!\S): .*?\s;(?!\S)", "", re.sub(r"//.*", "", open("asm.fs", encoding="utf8").read())))]     # those of SERIES and SPLIT:
used = set(" ".join(open(n, encoding="utf8").read() for n in ("tester.fs", "test.fs", "tasktest.fs", "typed.txt", "cardtest.fs", "loadtest.fs", "cardtyped.txt", "loaddemo.fb", "screentest.fs", "screentyped.txt", "filetest.fs", "roomtest.fs", "dirtest.fs", "asmtest.fs", "edittester.fs", "edittest.fs", "pairtest.fs", "edittyped.txt", "build/asmcheck.fs", "floattest.fs", "build/floatcheck.fs", "build/funccheck.fs", "gfxtest.fs", "gfxtyped.txt", "roomtyped.txt", "soundtest.fs", "playtest.fs", "mousetest.fs", "mousetyped.txt", "devtest.fs", "nettest.fs", "inettest.fs", "pictest.fs", "pictyped.txt")).upper().split())
# the helpers in wordlists.fs, screen.fs, keyboard.fs, blocks.fs, float.fs and perf.fs are tested through the words that use them, and not always by name
source = helpers = ""
for name in ("wordlists.fs", "screen.fs", "keyboard.fs", "blocks.fs", "editor.fs", "float.fs", "perf.fs", "graphics.fs", "sound.fs", "mouse.fs", "devices.fs", "picture.fs", "net.fs", "inet.fs"):
    s = re.sub(r"// .*", "", open(name, encoding="utf8").read())
    source += s
    helpers += "".join(re.findall(r"^SYSTEM-WORDLIST (?:CURRENT !|SET-CURRENT)$(.*?)^\S+-WORDLIST (?:CURRENT !|SET-CURRENT)$", s, re.M | re.S))
s = re.sub(r"(?m)^// .*|\\s// .*", "", open("source/file.fb", encoding="utf8").read())      # and so FILE's
source += s
helpers += s[s.index("VOCABULARY FILE"):s.index("FORTH-WORDLIST SET-CURRENT")] + "VARIABLE S-FORMAT"
s = open("editor.fs", encoding="utf8").read()      # and the editor's
helpers += "\n" + s[s.index("VOCABULARY EDITOR"):s.index("FORTH-WORDLIST SET-CURRENT")]
s = re.sub(r"//.*", "", open("asm.fs", encoding="utf8").read())      # and the assembler's, but for the instructions
used |= {w for w in re.findall(r"^: (\S+[^,\s])\s|VARIABLE (\S+)", s, re.M) for w in w if s.split().count(w) > 1} | set("LE, INS, JUMP, JUMPM, SHORTEST, LOCAL, OPEN,".split())
used |= {w for w in re.findall(r"^: (\S+)|(?:VARIABLE|CONSTANT|CREATE|CODE|USER) (\S+)", helpers, re.M) for w in w if source.split().count(w) > 1} | {"'AUTOLOAD", "(EVAL)", ".ERROR", "'FLOAT", "SND-VARS", "MOUSE-VARS", "WHOLE:", ".PERF", "PERF-IO"}
# (these are used through DOES>, S", .", ABORT")
missing = [w for w in words if w not in used and w not in ('(DOES>)', '(S")', '(.")', '(ABORT")')]
if missing:
    wrong += 1
    print("WRONG: without a test: " + " ".join(missing))
print("%d words, %d tests, %s random programs, %d lines typed: %d wrong" % (len(words), (int(m[1]) if m else 0) + (int(t[1]) if t else 0) + blocks, f[1] if f else 0, lines, wrong))
sys.exit(wrong != 0)
