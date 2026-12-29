#!/usr/bin/env python3
"""card.py: a new card for the flo64 in one go (make card). apps.md, "All of it at once".

  python card.py --port COM4 --kernel build/forth.img --bitstream ../computer/build/flo64.fs ITEM ..

  ITEM is FILE:BLOCK: a .fb or .scm file is made into source blocks first (blocks.py), any other goes onto the card as it is.

The PC types the FORTH words over the serial port. There is nothing to type on the board:

  1. the bitstream goes into the FPGA until the power is off (--burn: into the flash, too, where it stays). --press: no bitstream, you
     press S1 when asked. Then the computer starts.
  2. The boot loader finds no kernel and asks for one over the serial port: it gets it. Or an older kernel starts, from the card or the
     flash: that one installs the new one, and the computer starts again, so that the new kernel does the rest.
  3. S" flo64" NEW-VOLUME, INSTALL, and u RECEIVE for each ITEM. --keep: no NEW-VOLUME, the card keeps its volume and all other blocks.
  4. The computer starts again and must take FORTH from the card.

A startup block (an app that starts at once) is ended with Esc and removed, 0 STARTUP. Invaders and Barrel Climb look at the keyboard's keys:
press Esc there. Or hold S2 at the start: then the kernel comes over the serial port, and no startup block is loaded.

The first error that the board answers stops it. It never builds a bitstream. Needs pyserial, and openFPGALoader but for --press.
"""
import argparse
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "computer"))
import image                            # noqa: E402
import send                             # noqa: E402

ASK = send.ASK                          # "send the image"
BANNER = b"flo64 FORTH"
STARTUP = b"startup block "             # COLD loads one (with S2 it says "no startup block" and ends the line)
PROMPT = re.compile(rb"(^|\n)> $")
BOOT_ROOM = 255 * 4096


class BoardError(Exception):
    pass


class Board:
    """What the PC does with FORTH at the other end. port: read, write, flush, reset_input_buffer as in pyserial. start(): the computer
    starts anew. patience: how much slower than a real one it is (a simulation)."""

    def __init__(self, port, start, patience=1, show=send.show):
        self.port, self.start_it, self.patience, self.show = port, start, patience, show
        self.text = b""                 # what the board has said since the last mark

    def read(self):
        data = self.port.read(4096)
        if data:
            self.text += data
            self.show(data)
        return data

    def put(self, data):
        self.text = b""
        self.port.write(data)
        self.port.flush()

    def wait_for(self, whats, timeout):
        """until it has said one of whats: that one"""
        end = time.time() + timeout * self.patience
        while True:
            for w in whats:
                if w in self.text:
                    return w
            if time.time() > end:
                raise BoardError("no %s within %g s" % (" or ".join('"%s"' % w.decode() for w in whats), timeout))
            self.read()

    def wait_prompt(self, timeout):
        """until "> " stands at the beginning of a line, and nothing follows: what it said"""
        end, quiet = time.time() + timeout * self.patience, None
        while True:
            if self.read():
                quiet = None
            text = self.text.replace(b"\r\n", b"\n").replace(b"\r", b"\n")
            if PROMPT.search(text):
                quiet = quiet or time.time()
                if time.time() - quiet > 0.3:
                    return text.decode("latin-1")
            if time.time() > end:
                raise BoardError("no prompt within %g s" % timeout)

    def line(self, line, timeout=20, need=None):
        """types a line; the answer must end with ok, and hold need"""
        self.put(line.encode("latin-1") + b"\r")
        return self.check(line, self.wait_prompt(timeout), need)

    def send_image(self, line, data, need):
        """a line whose word asks for an image, INSTALL or u RECEIVE"""
        self.put(line.encode("latin-1") + b"\r")
        if self.wait_for((ASK, b"\n> "), 20) != ASK:
            self.check(line, self.wait_prompt(2), ASK.decode())
        time.sleep(0.05)                # the board's USB bridge loses bytes that go both ways at the same time
        self.read()
        self.put(data)
        return self.check(line, self.wait_prompt(30 + len(data) / 4000), need)

    @staticmethod
    def check(line, answer, need):
        lines = [x for x in answer.split("\n")[:-1] if x.strip()]
        if not lines or not (" " + lines[-1].rstrip()).endswith(" ok") or need and need not in answer:
            raise BoardError("%s: the board answered\n%s" % (line, "\n".join(lines[-4:]) or "(nothing)"))
        return answer

    def first_prompt(self):
        """The prompt after FORTH's banner. An app that the card starts is ended with Esc, and its startup block removed"""
        end, said = time.time() + 120 * self.patience, False
        while True:
            try:
                self.wait_prompt(3 if self.patience == 1 else 120)
                if STARTUP not in self.text:
                    return
            except BoardError:
                pass
            # an app leaves the prompt where its last words ended, not always at the beginning of a line
            if STARTUP in self.text and self.text.endswith(b"> ") and self.listens():
                break
            if time.time() > end:
                raise BoardError("FORTH starts, but there is no prompt. If the card starts an app, press Esc on the board's keyboard, or run this "
                                 "again and hold S2 until the prompt is there")
            if STARTUP in self.text:
                if not said:
                    print("\ncard: the card starts an app: Esc")
                    said = True
                self.port.write(b"\x1b")
                self.port.flush()
        self.line("0 STARTUP")
        print("\ncard: its startup block is removed")

    def listens(self):
        """an empty line gives a prompt at the beginning of a line. An Esc that still waits may swallow the first one"""
        before = self.text
        for _ in range(3):
            time.sleep(1)
            self.read()
            self.put(b"\r")
            try:
                self.wait_prompt(3)
                return True
            except BoardError:
                pass
        self.text = before + self.text
        return False

    def start(self, wait, whats):
        self.port.reset_input_buffer()
        self.text = b""
        self.start_it()
        return self.wait_for(whats, wait)


def fill(b, kernel, items, volume, wait=60, keep=False):
    """All steps on the board b. kernel: an image; items: (name, block, image). A BoardError has .step"""
    step = "the start"
    try:
        if b.start(wait, (ASK, BANNER)) == ASK:
            time.sleep(0.05)
            b.read()
            print("\ncard: the kernel, %d bytes, to the boot loader" % len(kernel))
            b.put(kernel)
            b.wait_for((BANNER,), 30 + len(kernel) / 4000)
            b.first_prompt()
        else:
            print("\ncard: an older kernel has started. It installs the new one, then the computer starts again")
            b.first_prompt()
            step = "INSTALL by the older kernel"
            b.send_image("INSTALL", kernel, "installed from block")
            step = "the second start"
            b.start(wait, (BANNER,))
            b.first_prompt()
        step = "the volume"
        if keep:
            b.line("VOLUME", need="volume")
        else:
            b.line('S" %s" NEW-VOLUME' % volume)
            b.line("VOLUME", need="volume " + volume)
        step = "INSTALL"
        b.send_image("INSTALL", kernel, "installed from block")
        for i, (name, block, data) in enumerate(items):
            step = "%s, block %d" % (name, block)
            b.send_image("%d RECEIVE" % block, data, "received")
            print("\ncard: %s is at block %d (%d of %d)" % (name, block, i + 1, len(items)))
        step = "the last start"
        b.start(wait, (BANNER,))
        b.first_prompt()
        if b"sd card: loading" not in b.text:
            raise BoardError("FORTH did not come from the card")
        if b" ?" in b.text[b.text.index(BANNER):]:
            raise BoardError("FORTH started, but complained")
    except BoardError as e:
        e.step = step
        raise


def make_items(items, build):
    """FILE:BLOCK as (name, block, image); no two at the same place"""
    out, places = [], []
    for item in items:
        path, sep, block = item.rpartition(":")
        if not sep or not block.isdigit() or not path:
            sys.exit("card: %s: an item is FILE:BLOCK" % item)
        block, name = int(block), os.path.basename(path)
        if not os.path.exists(path):
            sys.exit("card: there is no %s" % path)
        if path.endswith((".fb", ".scm")):
            blk = os.path.join(build, name + ".blk")
            if subprocess.run([sys.executable, os.path.join(HERE, "blocks.py"), "--first", str(block), path, "-o", blk], stdout=subprocess.DEVNULL).returncode:
                sys.exit("card: blocks.py does not take %s" % path)
            path = blk
        data = open(path, "rb").read()
        places.append((block, block + (len(data) + 4095) // 4096, name))
        out.append((name, block, image.wrap(data)))
    places.sort()
    for (a, end, one), (b, _, two) in zip(places, places[1:]):
        if b < end:
            sys.exit("card: %s from block %d on reaches to %d, but %s begins at %d" % (one, a, end - 1, two, b))
    if places and places[0][0] < 256:
        sys.exit("card: blocks 0 to 255 are the volume and the kernel, not %s" % places[0][2])
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("items", nargs="*", metavar="FILE:BLOCK")
    ap.add_argument("--port", default="COM4")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--kernel", default="build/forth.img")
    ap.add_argument("--bitstream", default="../computer/build/flo64.fs")
    ap.add_argument("--volume", default="flo64", help="the card's name")
    ap.add_argument("--keep", action="store_true", help="no NEW-VOLUME: an older card gets the new kernel and files, the rest stays")
    ap.add_argument("--burn", action="store_true", help="the bitstream into the flash, too")
    ap.add_argument("--press", action="store_true", help="no bitstream: press S1 when asked")
    ap.add_argument("--yes", action="store_true", help="do not ask before the card is overwritten")
    ap.add_argument("--build", default="build/card")
    ap.add_argument("--loader", default="openFPGALoader")
    ap.add_argument("--cable", default="ft2232")
    a = ap.parse_args()

    if not re.fullmatch(r"[A-Za-z0-9_.-]{1,32}", a.volume):
        sys.exit("card: a volume's name has 1 to 32 letters, digits and _ . -")
    kernel = open(a.kernel, "rb").read()
    if image.problem(kernel):
        sys.exit("card: %s: %s" % (a.kernel, image.problem(kernel)))
    if len(kernel) > BOOT_ROOM:
        sys.exit("card: %s is too long for the range BOOT" % a.kernel)
    if not a.press and not os.path.exists(a.bitstream):
        sys.exit("card: there is no %s. It is not built here: make board in ../computer. Or, if the computer runs already: PRESS=1" % a.bitstream)
    os.makedirs(a.build, exist_ok=True)
    items = make_items(a.items, a.build)
    size = 2 * len(kernel) + sum(len(i[2]) for i in items)
    print("card: the kernel and %d files, %d KB, about %d minutes" % (len(items), size // 1024, size * 10 // a.baud // 60 + 2))
    if not a.yes:
        print("card: " + ("the card gets a new kernel and these files; its other blocks stay" if a.keep else "EVERYTHING on the card in the board's slot is lost") + ". Go on? (y, n) ", end="", flush=True)
        if sys.stdin.readline().strip().lower() not in ("y", "yes"):
            sys.exit("card: nothing was done")
    try:
        import serial
    except ImportError:
        sys.exit("pyserial is missing: python -m pip install pyserial")

    def loader(*more):
        cmd = [a.loader, "-c", a.cable, *more, a.bitstream]
        print("\ncard: " + " ".join(cmd), flush=True)
        if subprocess.run(cmd).returncode:
            raise BoardError("openFPGALoader failed. Is the board there, and no other?")

    def start():
        if a.press:
            print("\ncard: press S1 (within a minute)", flush=True)
        else:
            loader()

    try:
        port = serial.Serial(a.port, a.baud, timeout=0.05)
    except serial.SerialException as e:
        sys.exit("card: %s. Is a terminal still open?" % e)
    try:
        if a.burn and not a.press:
            loader("-f", "--external-flash", "--verify")
        fill(Board(port, start), kernel, items, a.volume, keep=a.keep)
    except BoardError as e:
        print("\ncard: STOPPED at %s: %s" % (getattr(e, "step", "the bitstream"), e))
        return 1
    except KeyboardInterrupt:
        print("\ncard: stopped")
        return 1
    finally:
        port.close()
    print("\ncard: done. FORTH starts from the card, and the apps are on it: 1100 LOAD, 5000 LOAD, 10000 LOAD ..")
    return 0


if __name__ == "__main__":
    sys.exit(main())
