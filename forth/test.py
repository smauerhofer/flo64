# test.py: judges the simulation of the kernel (make test):
#   python test.py type                typed.txt -> build/typed.bin for forth_tb.v
#   python test.py fuzz 200 7          build/fuzz.fs: 200 random programs (7: which ones), compiled and interpreted word by word
#   python test.py check build/test.txt build/tasktest.txt build/fuzz.txt   its tests, the answers at the prompt, and whether every word is in test.fs or typed.txt
import random, re, sys


def script():
    """[(what is typed, the bytes sent, the pattern of the answer or None)]"""
    out = []
    for s in open("typed.txt", encoding="utf8").read().splitlines():
        if s.startswith("#"):
            continue
        if s.startswith("|"):
            out[-1][2].append(s[2:])
            continue
        more = s.startswith("+")
        data = s[more:].encode().decode("unicode_escape").encode("latin1") + b"\r"
        if more:
            out[-1][1] += data
        else:
            out.append([s, b"\1" + data, []])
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


def like(pattern, text):
    return re.fullmatch("".join({"*": ".*", "?": "."}.get(c) or re.escape(c) for c in pattern), text, re.S) is not None


if sys.argv[1] == "type":
    open("build/test.bin", "wb").write(b"".join(d for _, d, _ in script()))
    sys.exit()

if sys.argv[1] == "fuzz":
    fuzz(int(sys.argv[2]), int(sys.argv[3]))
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
answers = re.split(r"(?:^|(?<=\n))> ", text)[1:]
for i, (typed, _, want) in enumerate(script()):
    got = answers[i].partition("\n")[2] if i < len(answers) else "(nothing)"
    pattern = "".join(w + "\n" for w in want)
    if not like(pattern, got):
        wrong += 1
        print("WRONG: %s\n  expected %r\n  got      %r" % (typed, pattern, got))
# every word must be used somewhere
source = open("forth.s", encoding="utf8").read()
words = re.findall(r'^\s+(?:HEAD|USERV|GLOBV|COMPARE|LOADW|STOREW|COMMA)\s+w_\w+, "((?:\\.|[^"\\])+)"', source, re.M)
words = [w.replace('\\"', '"').replace("\\\\", "\\") for w in words]
for name in ("core.fs", "tasks.fs"):
    s = open(name, encoding="utf8").read()
    words += re.findall(r"^: (\S+)", s, re.M) + re.findall(r"^[^:/\s]\S* (?:CONSTANT|\(USER\)) (\S+)", s, re.M) + re.findall(r"^VARIABLE (\S+)", s, re.M)
used = set((open("tester.fs", encoding="utf8").read() + open("test.fs", encoding="utf8").read() + open("tasktest.fs", encoding="utf8").read() + open("typed.txt", encoding="utf8").read()).upper().split())
# (these are used through DOES>, S", .", ABORT")
missing = [w for w in words if w not in used and w not in ('(DOES>)', '(S")', '(.")', '(ABORT")')]
if missing:
    wrong += 1
    print("WRONG: without a test: " + " ".join(missing))
print("%d words, %d tests, %s random programs, %d lines typed: %d wrong" % (len(words), (int(m[1]) if m else 0) + (int(t[1]) if t else 0), f[1] if f else 0, len(script()), wrong))
sys.exit(wrong != 0)
