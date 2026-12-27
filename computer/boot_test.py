# boot_test.py: the boot loader in simulation, all runs side by side (make test-boot). Each has a card, a flash and what comes over
# the serial port, and must say exactly what is written here. The expected text and the images are made here, too.
import os, re, struct, subprocess, sys, time

import image

here = os.path.dirname(os.path.abspath(__file__))
os.chdir(here)
B = "build/boot_"
good = open("build/hello.img", "rb").read()             # 2.5 KB, 5 blocks


def variant(name, *changes):
    """hello.s, changed, as an image"""
    text = open("hello.s", encoding="utf8").read()
    for a, b in changes:
        if not re.search(a, text, re.S):
            sys.exit("boot_test.py: hello.s has no " + a)
        text = re.sub(a, lambda m: b, text, flags=re.S)
    open(B + name + ".s", "w").write(text)
    if subprocess.call([sys.executable, "asm.py", B + name + ".s", B + name, "--image"], stdout=subprocess.DEVNULL):
        sys.exit("asm.py failed")
    return open(B + name + ".img", "rb").read()


# without the vector table but for entries 0 and 3: 1 or 2 blocks, for the serial port, which is slow
small = variant("small", (r" *[.]rept.*?[.]endr", ""), (r"BASE [+] [$]800", "BASE + 32"))
# more than the D-cache holds
big = image.make(good[64:] + bytes((i * 167 + (i >> 8) * 13 + 5) & 255 for i in range(33000)))
# for another address; a dot comes at each multiple of 64 KB
HERE = 0x3F800
far = variant("far", (r"BASE    = [$]0001_0000", "BASE    = $%X" % HERE))


def changed(img, at, by=1):
    return img[:at] + bytes([img[at] ^ by]) + img[at + 1:]


def header(load=image.LOW, size=len(small) - 64, entry=image.LOW):
    """a header that adds up, whatever it says"""
    h = [image.cells(image.MAGIC)[0], load, size, entry, image.total(small[64:]), 0, 0]
    return struct.pack("<8Q", *h, -sum(h) & image.M) + small[64:]


HELLO = "\nflo64 boot, hardware 20261224\n"
CARD, FLASH, AGAIN, PORT = "sd card: ", "flash: ", "serial port: send the image\n", "serial port: "
ASK = FLASH + "no image\n" + AGAIN        # after the card comes the flash; it is empty but in the runs fl_..


def loading(img, dots=0):
    load, size = image.cells(img[8:24])
    return "loading %08X bytes to %08X " % (size, load) + "." * dots


def runs(img, place):
    size, entry = image.cells(img[16:32])
    return " ok, start at %08X\n\nhello from the DDR3. From place %08X, bytes %08X, stacks 3BFF7FF8 3BFFFFF8\n" \
        "the boot RAM is read-only ok\ntype: x" % (entry, place, size)


def end(blocks, why="end"):
    return "\n<%s; %d blocks read, 0 written>\n" % (why, blocks)


def booted(img, more=0):
    """from the card"""
    return loading(img) + runs(img, 2) + end(-(-len(img) // 512) + more)


SER1 = loading(small) + runs(small, 3)
SER = ASK + SER1
WAIT = ASK + end(1, "it waits")
NONE = HELLO + CARD + "no card\n"
STOPS = PORT + "it stopped coming\n"
RUNS = {        # name: the card's image, what comes over the serial port, other plusargs, what it must say
    "card":     (good, [], "", HELLO + CARD + booted(good)),
    "sdsc":     (good, [], "+sdsc", HELLO + CARD + booted(good)),
    "big":      (big, [], "", HELLO + CARD + booted(big)),
    "far":      (far, [], "", HELLO + CARD + loading(far, 1) + runs(far, 2) + end(5)),
    "retry":    (good, [], "+bad=10 +times=2", HELLO + CARD + booted(good, 2)),
    "readerr":  (good, [small], "+bad=10 +times=3", HELLO + CARD + loading(good) + " read error\n" + SER + end(5)),
    "silent":   (good, [], "+bad=8 +times=9 +mute", HELLO + CARD + " read error\n" + ASK + end(3, "it waits")),
    "reset":    (good, [], "+reset=3", HELLO + CARD + loading(good) + "\n<S1>\n" + HELLO + CARD + booted(good, 3)),
    "nocard":   (None, [small], "+nocard", NONE + SER + end(0)),
    "empty":    (None, [small], "", HELLO + CARD + "no image\n" + SER + end(1)),
    "badhead":  (changed(small, 17), [], "", HELLO + CARD + "bad header\n" + WAIT),
    "badsum":   (changed(good, 64 + 1500, 128), [], "", HELLO + CARD + loading(good) + " bad sum\n" + ASK + end(5, "it waits")),
    "s2":       (good, [small], "+s2", HELLO + "S2: the serial port only\n" + AGAIN + SER1 + end(0)),
    # over the serial port: rubbish first; a wrong byte; it stops in the middle; it stops in the header
    "rubbish":  (None, [b"\r\nATZ flo64im\0flo64" + small], "+nocard", NONE + SER + end(0)),
    "wrong":    (None, [changed(small, 200), small], "+nocard", NONE + ASK + loading(small) + PORT + " bad sum\n" + AGAIN + SER1 + end(0)),
    # a bad header, and its program still comes: only when it is quiet may the loader ask again
    "drain":    (None, [changed(small, 17), small], "+nocard", NONE + ASK + PORT + "bad header\n" + AGAIN + SER1 + end(0)),
    "stops":    (None, [small[:300], small[:50], small], "+nocard", NONE + ASK + STOPS + AGAIN + STOPS + AGAIN + SER1 + end(0)),
    "noddr":    (good, [], "+noddr", HELLO + "the DDR3 is not ready. Stopped\n" + end(0)),
    "ddrerr":   (good, [], "+ddrerr", HELLO + CARD + loading(good) + " the DDR3 gave no answer\n" + ASK + end(5, "it waits")),
}
# the flash: also asleep, busy, stuck, not there, S1 in the middle of a block, with an image after a bad one on the card
FL = NONE + FLASH
for name, img, args, text in (
        ("boot", good, "+nocard +sleeps", FL + loading(good) + runs(good, 1) + end(0)),
        ("busy", small, "+nocard +busy=5", FL + loading(small) + runs(small, 1) + end(0)),
        ("stuck", small, "+nocard +busy=999999", FL + "it stays busy\n" + AGAIN + end(0, "it waits")),
        ("none", small, "+nocard +noflash", FL + "no answer\n" + AGAIN + end(0, "it waits")),
        ("badsum", changed(good, 64 + 1500), "+nocard", FL + loading(good) + " bad sum\n" + AGAIN + end(0, "it waits")),
        ("most", header(size=0xA0_0000 - 64), "+nocard", FL + "loading 009FFFC0 bytes to 00010000 \n<READS ON AND ON; 0 blocks read, 0 written>\n"),
        ("more", header(size=0xA0_0000 - 56), "+nocard", FL + "bad header\n" + AGAIN + end(0, "it waits")),
        ("reset", good, "+nocard +flreset=1300", FL + loading(good) + "\n<S1>\n" + FL + loading(good) + runs(good, 1) + end(0))):
    RUNS["fl_" + name] = (None, [], args, text, img)
RUNS["fl_second"] = (changed(good, 64 + 1500), [], "", HELLO + CARD + loading(good) + " bad sum\n" + FLASH + loading(small) + runs(small, 1) + end(5), small)
RUNS["fl_first"] = (good, [], "", HELLO + CARD + booted(good), small)
# headers that add up but ask for nonsense
for name, h in dict(low=header(load=0xF800, entry=0xF800), odd=header(load=0x10400, entry=0x10400), high=header(load=image.HIGH, entry=image.HIGH),
                    zero=header(size=0), size7=header(size=len(small) - 65), huge=header(size=image.HIGH - image.LOW + 8), wrap=header(size=-8 & image.M),
                    before=header(entry=image.LOW - 8), behind=header(entry=image.LOW + len(small) - 64)).items():
    RUNS["h_" + name] = (h, [], "", HELLO + CARD + "bad header\n" + WAIT)

if __name__ == "__main__":
    names = sys.argv[1:] or sorted(RUNS, key=lambda n: n != "big")      # the longest one first
    waiting, going, wrong = list(names), {}, 0
    while waiting or going:
        while waiting and len(going) < max(1, (os.cpu_count() or 4) // 2):
            name = waiting.pop(0)
            card, serial, args = RUNS[name][:3]
            args = args.split()
            if RUNS[name][4:]:
                open(B + name + "_flash.bin", "wb").write(RUNS[name][4])
                args.append("+flash=%s%s_flash.bin" % (B, name))
            for i, data in enumerate(([card] if card else []) + serial):
                k = i if card is None else i - 1
                file = "%s%s_%s.bin" % (B, name, "card" if k < 0 else k)
                open(file, "wb").write(data)
                args.append("+card=" + file if k < 0 else "+ser%d=%s" % (k, file))
            going[name] = subprocess.Popen(["wsl", "--", "timeout", "300", "build/vl_boot/run"] + args, stdout=open(B + name + ".txt", "w"))
        time.sleep(0.2)
        for name in [n for n in going if going[n].poll() is not None]:
            del going[name]
            text = "".join(l for l in open(B + name + ".txt", errors="replace") if "$finish" not in l and "VCD" not in l and not l.startswith("- "))
            if text == RUNS[name][3]:
                print("%-10s ok" % name, flush=True)
            else:
                wrong += 1
                print("%-10s WRONG. It said:\n%s\n---- and not:\n%s\n----" % (name, text, RUNS[name][3]), flush=True)
    print("boot loader: %d runs, %d wrong" % (len(names), wrong))
    sys.exit(wrong != 0)
