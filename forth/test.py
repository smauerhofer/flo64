# test.py: judges the simulation of the kernel (make test):
#   python test.py type                typed.txt, cardtyped.txt, screentyped.txt, roomtyped.txt -> build/test.bin, .. for forth_tb.v
#   python test.py fuzz 200 7          build/fuzz.fs: 200 random programs (7: which ones), compiled and interpreted word by word
#   python test.py asm                 build/asmcheck.fs: every instruction, for asm.fs, and its bytes from ../computer/asm.py
#   python test.py check build/test.txt build/tasktest.txt build/fuzz.txt build/cardtest.txt build/loadtest.txt build/screentest.txt build/picture.hex build/filetest.txt build/roomtest.txt build/dirtest.txt build/asmtest.txt build/edittest.txt build/pairtest.txt   its tests, the answers at the prompt, and whether every word is in test.fs or typed.txt
import os, random, re, sys, zlib

sys.path.insert(0, "../computer")
import asm
import image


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
        if s.startswith("{pic}"):
            out[-1][1] += b"\5\0"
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
    only up; <20>: 20 milliseconds; <many>: a report with too many keys, <gone>: the keyboard is pulled out"""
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


def like(pattern, text):
    return re.fullmatch("".join({"*": ".*", "?": "."}.get(c) or re.escape(c) for c in pattern), text, re.S) is not None


if sys.argv[1] == "type":
    for name, out in (("typed.txt", "test"), ("cardtyped.txt", "cardtest"), ("screentyped.txt", "screentest"), ("roomtyped.txt", "roomtest"), ("edittyped.txt", "pairtest")):
        open("build/%s.bin" % out, "wb").write(b"".join(d for _, d, _ in script(name)))
    sys.exit()

if sys.argv[1] == "fuzz":
    fuzz(int(sys.argv[2]), int(sys.argv[3]))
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
for name in (sys.argv[6], *sys.argv[9:15], sys.argv[5]):       # (the start is in the last one)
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
last = screen.rfind("> VSYNC")
said = (screen[:last] + screen[last:].partition("\n")[0]).split("\n")[-46:]     # what the serial port got, up to the line that waits
want = [l.rstrip() for l in said if l][-len(shown):]
if shown != want:
    wrong += 1
    print("WRONG: the picture\n  expected\n%s\n  shown\n%s" % ("\n".join(want), "\n".join(shown)))
lines = 0
for name, said in (("typed.txt", text), ("cardtyped.txt", cards), ("screentyped.txt", screen), ("roomtyped.txt", open(sys.argv[10], encoding="latin1").read()), ("edittyped.txt", open(sys.argv[14], encoding="latin1").read())):
    answers = re.split(r"(?:^|(?<=\n))> ", said)[1:]
    for i, (typed, _, want) in enumerate(script(name)):
        got = answers[i].partition("\n")[2] if i < len(answers) else "(nothing)"
        pattern = "".join(w + "\n" for w in want)
        lines += 1
        if not like(pattern, got):
            wrong += 1
            print("WRONG: %s\n  expected %r\n  got      %r" % (typed, pattern, got))
# every word must be used somewhere
source = open("forth.s", encoding="utf8").read()
words = re.findall(r'^\s+(?:HEAD|USERV|GLOBV|COMPARE|LOADW|STOREW|COMMA)\s+w_\w+, "((?:\\.|[^"\\])+)"', source, re.M)
words = [w.replace('\\"', '"').replace("\\\\", "\\") for w in words]
for name in ("core.fs", "tasks.fs", "wordlists.fs", "asm.fs", "screen.fs", "keyboard.fs", "blocks.fs", "editor.fs", "source/file.fb"):
    s = open(name, encoding="utf8").read()
    words += re.findall(r"^: (\S+)", s, re.M) + re.findall(r"^[^:/\s]\S* (?:CONSTANT|\(USER\)) (\S+)", s, re.M) + re.findall(r"^VARIABLE (\S+)", s, re.M)
words += [w for w in re.findall(r"(?<= )[A-Z0-9]+,(?= |$)", re.sub(r"(?s)(?<!\S): .*?\s;(?!\S)", "", re.sub(r"//.*", "", open("asm.fs", encoding="utf8").read())))]     # those of SERIES and SPLIT:
used = set(" ".join(open(n, encoding="utf8").read() for n in ("tester.fs", "test.fs", "tasktest.fs", "typed.txt", "cardtest.fs", "loadtest.fs", "cardtyped.txt", "loaddemo.fb", "screentest.fs", "screentyped.txt", "filetest.fs", "roomtest.fs", "dirtest.fs", "asmtest.fs", "edittester.fs", "edittest.fs", "pairtest.fs", "edittyped.txt", "build/asmcheck.fs", "roomtyped.txt")).upper().split())
# the helpers in wordlists.fs, screen.fs, keyboard.fs and blocks.fs are tested through the words that use them, and not always by name
source = helpers = ""
for name in ("wordlists.fs", "screen.fs", "keyboard.fs", "blocks.fs", "editor.fs"):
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
used |= {w for w in re.findall(r"^: (\S+)|(?:VARIABLE|CONSTANT|CREATE) (\S+)", helpers, re.M) for w in w if source.split().count(w) > 1} | {"'AUTOLOAD", "(EVAL)", ".ERROR"}
# (these are used through DOES>, S", .", ABORT")
missing = [w for w in words if w not in used and w not in ('(DOES>)', '(S")', '(.")', '(ABORT")')]
if missing:
    wrong += 1
    print("WRONG: without a test: " + " ".join(missing))
print("%d words, %d tests, %s random programs, %d lines typed: %d wrong" % (len(words), (int(m[1]) if m else 0) + (int(t[1]) if t else 0) + blocks, f[1] if f else 0, lines, wrong))
sys.exit(wrong != 0)
