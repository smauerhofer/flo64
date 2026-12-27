# test.py: judges the simulation of the kernel (make test):
#   python test.py type                typed.txt -> build/typed.bin for forth_tb.v
#   python test.py check build/forth.txt   its tests, the answers at the prompt, and whether every word is in test.fs or typed.txt
import re, sys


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


def like(pattern, text):
    return re.fullmatch("".join({"*": ".*", "?": "."}.get(c) or re.escape(c) for c in pattern), text, re.S) is not None


if sys.argv[1] == "type":
    open("build/typed.bin", "wb").write(b"".join(d for _, d, _ in script()))
    sys.exit()

text = open(sys.argv[2], encoding="latin1").read()
print(text)
wrong = 0
m = re.search(r"(\d+) tests, (\d+) wrong", text)
if not m or m[2] != "0" or "<end;" not in text:
    wrong += 1
    print("WRONG: the tests did not end well")
answers = re.split(r"(?:^|(?<=\n))> ", text)[1:]
for i, (typed, _, want) in enumerate(script()):
    got = answers[i].partition("\n")[2] if i < len(answers) else "(nothing)"
    pattern = "".join(w + "\n" for w in want)
    if not like(pattern, got):
        wrong += 1
        print("WRONG: %s\n  expected %r\n  got      %r" % (typed, pattern, got))
# every word must be used somewhere
source = open("forth.s", encoding="utf8").read()
words = re.findall(r'^\s+(?:HEAD|USERV|COMPARE|LOADW|STOREW|COMMA)\s+w_\w+, "((?:\\.|[^"\\])+)"', source, re.M)
words = [w.replace('\\"', '"').replace("\\\\", "\\") for w in words]
words += re.findall(r"^: (\S+)", open("core.fs", encoding="utf8").read(), re.M)
used = set((open("test.fs", encoding="utf8").read() + open("typed.txt", encoding="utf8").read()).upper().split())
# (these are used through DOES>, S", .", ABORT")
missing = [w for w in words if w not in used and w not in ('(DOES>)', '(S")', '(.")', '(ABORT")')]
if missing:
    wrong += 1
    print("WRONG: without a test: " + " ".join(missing))
print("%d words, %s tests, %d lines typed: %d wrong" % (len(words), m[1] if m else 0, len(script()), wrong))
sys.exit(wrong != 0)
