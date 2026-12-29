#!/usr/bin/env python3
"""cardcheck.py: the tests of card.py (make card), without a board.

  python cardcheck.py          against a board written in Python: a new card, older kernels, startup blocks, and every fault it must stop at
  python cardcheck.py sim      against the whole computer in simulation, with the real loader and the real kernel (../computer/build/vl_forthlive)
"""
import contextlib
import io
import os
import queue
import re
import subprocess
import sys
import threading
import time

os.chdir(os.path.dirname(os.path.abspath(__file__)))
import card                             # noqa: E402
import image                            # noqa: E402  (card.py has set the path)


# ================================================================ a board in Python
class Fake:
    """The loader and FORTH, as far as card.py sees them. kind: what is on the card, and what goes wrong"""

    def __init__(self, kernel=None, startup="", fault=""):
        self.kernel, self.startup, self.fault = kernel, startup, fault
        self.out, self.typed, self.got, self.want = b"", b"", b"", None
        self.volume, self.blocks, self.app, self.log, self.starts = "old", {}, False, [], 0

    # ---- as pyserial's
    def read(self, n):
        if not self.out:
            time.sleep(0.002)
        d, self.out = self.out[:7], self.out[7:]        # in small pieces, as from a real port
        return d

    def flush(self):
        pass

    def reset_input_buffer(self):
        self.out = b""

    def write(self, data):
        if self.want:
            self.got += data
            if len(self.got) >= 64 and len(self.got) >= 64 + image.cells(self.got[:64])[2]:
                what, self.want, data, self.got = self.want, None, self.got, b""
                if self.fault == "a lost byte" and what != "loader":
                    data = data[:100] + data[101:] + b"\0"
                self.arrived(what, data)
            return
        for c in data:
            if self.app:
                if c == 27 and self.app != "deaf":
                    self.app = False
                    self.say("bye> ")
            elif c == 13:
                line, self.typed = self.typed.decode(), b""
                self.say(line + "\n" if line else "\n")
                self.do(line)
            elif c != 27:
                self.typed += bytes([c])

    def say(self, s):
        self.out += s.replace("\n", "\r\n").encode()

    def begin(self):
        """S1"""
        self.starts += 1
        self.out, self.typed, self.got, self.want, self.app = b"", b"", b"", None, False
        if self.fault == "dead":
            return
        self.say("\nflo64 boot, hardware 20261229\n")
        if self.kernel and not (self.fault == "the card does not keep" and self.starts > 1):
            self.say("sd card: loading 00029640 bytes to 00010000 .. ok, start at 00010000\n")
            self.forth()
        else:
            self.say("sd card: no image\nSPI flash: no image\nserial port: send the image\n")
            self.want = "loader"

    def forth(self):
        self.say("\nflo64 FORTH, 133836384 bytes free\n")
        if 512 in self.blocks:
            self.say("system block 512\n")
            if self.fault == "a bad system block":
                self.say("NIX ?\n")
        if self.startup:
            self.say("startup block 1100\n")
            self.app = self.startup
        else:
            self.say("> ")

    def arrived(self, what, data):
        if image.total(data[64:]) != image.cells(data[:64])[4]:
            self.say(" bad image\n> ")
        elif what == "loader":
            self.forth()
        else:
            self.say("received %d bytes\n" % (len(data) - 64))
            if what == "INSTALL":
                self.kernel = data
                self.say("installed from block 1 on: a reset boots it\n")
            else:
                self.blocks[int(what)] = data[64:]
                if self.fault == "a full card":
                    self.say(" the card does not answer\n> ")
                    return
            self.say(" ok\n> ")

    def do(self, line):
        self.log.append(line)
        m = re.fullmatch(r'S" (\S+)" NEW-VOLUME', line)
        if m:
            self.volume, self.startup, self.blocks = m[1], "", {}
        elif line == "0 STARTUP":
            self.startup = ""
        elif line == "VOLUME":
            self.say("volume %s startup %s\n  BOOT 1 255\n" % (self.volume, "1100" if self.startup else "0"))
        elif line == "INSTALL" or line.endswith(" RECEIVE"):
            if self.fault == "no INSTALL" and line == "INSTALL":
                self.say("INSTALL ?\n> ")
                return
            self.want = line.split()[0]
            self.say("send the image\n")
            return
        elif line:
            self.say(line + " ?\n> ")
            return
        self.say(" ok\n> ")


def fakes():
    new = image.make(b"new kernel" * 800)
    items = [("file.fb", 512, image.wrap(b"file" * 2000)), ("a.fb", 1100, image.wrap(bytes(range(256)) * 40))]
    wrong = 0
    cases = [  # name, the board, keep, the step where it must stop (None: good), starts
        ("a new card", {}, False, None, 2),
        ("an older kernel", dict(kernel=b"old"), False, None, 3),
        ("an older kernel, --keep", dict(kernel=b"old"), True, None, 3),
        ("an app that starts", dict(kernel=b"old", startup="app"), False, None, 3),
        ("an app that Esc does not end", dict(kernel=b"old", startup="deaf"), False, "the start", 1),
        ("nothing comes", dict(fault="dead"), False, "the start", 1),
        ("no INSTALL", dict(fault="no INSTALL"), False, "INSTALL", 1),
        ("a lost byte", dict(fault="a lost byte"), False, "INSTALL", 1),
        ("the card is full", dict(fault="a full card"), False, "file.fb, block 512", 1),
        ("the card does not keep the kernel", dict(fault="the card does not keep"), False, "the last start", 2),
        ("a system block with a mistake", dict(fault="a bad system block"), False, "the last start", 2),
    ]

    def one(case):
        name, how, keep, stop, starts = case
        f, got = Fake(**how), None
        b = card.Board(f, f.begin, show=lambda d: None)
        b.patience = 0.05 if stop else 1                    # the waits that must run out: shorter
        try:
            card.fill(b, new, items, "mine", wait=3, keep=keep)
        except card.BoardError as e:
            got = e.step
        ok = got == stop and f.starts == starts
        if not stop:
            ok &= f.kernel == new and f.volume == ("old" if keep else "mine") and not f.startup and f.blocks == {i[1]: i[2][64:] for i in items}
        return "%-36s %s%s" % (name, "stops at " + got if got else "done", "" if ok else "   WRONG: %s, %d starts, must stop at %s" % (f.log, f.starts, stop)), ok

    out = [None] * len(cases)

    def work(i):
        out[i] = one(cases[i])
    with contextlib.redirect_stdout(io.StringIO()):
        jobs = [threading.Thread(target=work, args=(i,)) for i in range(len(cases))]
        [j.start() for j in jobs]
        [j.join() for j in jobs]
    for text, ok in out:
        print(text)
        wrong += not ok
    # ---- what it refuses before it touches anything
    os.makedirs("build/card", exist_ok=True)
    small = "build/card/small.bin"
    open(small, "wb").write(bytes(5000))
    for name, args in [("two files at one place", [small + ":600", small + ":601"]), ("a file over the kernel", [small + ":200"]), ("a missing file", ["none.fb:600"]),
                       ("no block", [small]), ("no yes", [small + ":600"]), ("no bitstream", ["--bitstream", "none.fs"]), ("a kernel that is none", ["--kernel", small])]:
        r = subprocess.run([sys.executable, "card.py", "--port", "NONE", *([] if name == "no bitstream" else ["--press"]), *args], input="n\n", capture_output=True, text=True)
        ok = r.returncode != 0 and "NONE" not in r.stderr and r.stderr.startswith("card: ")
        print("%-36s %s%s" % (name, r.stderr.strip()[:90], "" if ok else "   WRONG"))
        wrong += not ok
    return wrong


# ================================================================ the computer in simulation
class Sim:
    def __init__(self):
        self.p = subprocess.Popen(["wsl", "--", "timeout", "1700", "build/vl_forthlive/run", "+long=20000"], cwd="../computer", stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
        self.q, self.seen = queue.Queue(), b""
        threading.Thread(target=self.reader, daemon=True).start()

    def reader(self):
        while d := self.p.stdout.read(4096):
            self.q.put(d)

    def read(self, n):
        try:
            d = self.q.get(timeout=0.05)
        except queue.Empty:
            if self.p.poll() is not None:
                raise card.BoardError("the simulation has ended")
            return b""
        if card.BANNER in (self.seen + d):                  # FORTH takes more ticks for a byte than the loader
            self.pair(8, 10)
        self.seen = (self.seen + d)[-20:]
        return d

    def write(self, data):
        self.p.stdin.write(b"".join(bytes([0, c]) for c in data))

    def pair(self, a, b):
        self.p.stdin.write(bytes([a, b]))

    def flush(self):
        self.p.stdin.flush()

    def reset_input_buffer(self):
        while not self.q.empty():
            self.q.get()

    def begin(self):
        self.pair(8, 0)
        self.pair(7, 0)


def sim():
    t0 = time.time()
    s = Sim()
    b = card.Board(s, s.begin, patience=60)
    items = card.make_items(["source/file.fb:512", "source/pwm.fb:1900", "source/ledit.fb:11000"], "build/card")
    kernel = open("build/%s.img" % os.environ.get("IMG", "forth"), "rb").read()
    try:
        card.fill(b, kernel, items, "flo64")
        b.line("1900 BLOCK W@ 11000 BLOCK W@ = . 12100 BLOCK W@ .", need="-1 0")
        b.line("1900 LOAD", need="PCA")
        b.line("[DEFINED] MKDIR 0<> . [DEFINED] NIX 0<> .", need="-1 0")       # (this card is too small to have a range DIR)
    except card.BoardError as e:
        print("\nWRONG: at %s: %s" % (getattr(e, "step", "the last lines"), e))
        return 1
    finally:
        s.p.stdin.close()
        print("\n%d s" % (time.time() - t0))
    return 0


if __name__ == "__main__":
    n = sim() if sys.argv[1:] == ["sim"] else fakes()
    print("cardcheck: %d wrong" % n)
    sys.exit(n != 0)
