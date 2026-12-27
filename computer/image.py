# image.py: a program as an image that the boot loader (boot.s, boot.md) takes: a header of 8 cells, then the program.
#   python image.py [-o out.img] [--load addr] [--entry addr] program.bin
#   python image.py --info file.img                 checks it as the loader does, and shows its header
# asm.py --image uses it too.
import argparse, struct, sys

MAGIC = b"flo64img"
PRIME, M = 0x9E3779B97F4A7C15, (1 << 64) - 1
LOW, HIGH = 0x0001_0000, 0x3BFF_0000        # an image lies between them (boot.s: LOW, STACKS)


def cells(data):
    return struct.unpack("<%dQ" % (len(data) // 8), data)


def total(data):
    s = 0
    for c in cells(data):
        s = (s ^ c) * PRIME & M
    return s


def problem(img):
    """what the loader would say; None: it is good"""
    if img[:8] != MAGIC:
        return "no image"
    if len(img) < 64:
        return "it is cut off"
    _, load, size, entry, s, _, _, _ = head = cells(img[:64])
    if sum(head) & M:
        return "bad header: its cells do not add up to 0"
    if load & 0x7FF or not LOW <= load < HIGH:
        return "bad header: load %X is no multiple of 2 KB from %X to %X" % (load, LOW, HIGH - 1)
    if not size or size & 7 or size > HIGH - load:
        return "bad header: size %X" % size
    if not load <= entry < load + size:
        return "bad header: entry %X is not in the program" % entry
    if len(img) < 64 + size:
        return "it is cut off"
    return None if total(img[64:64 + size]) == s else "bad sum"


def wrap(data):
    """anything as an image for FORTH's RECEIVE: load = 0, so nobody starts it"""
    data = bytes(data) + bytes(-len(data) % 8)
    head = [cells(MAGIC)[0], 0, len(data), 0, total(data), 0, 0]
    return struct.pack("<8Q", *head, -sum(head) & M) + data


def make(data, load=LOW, entry=None):
    data = bytes(data) + bytes(-len(data) % 8)
    head = [cells(MAGIC)[0], load, len(data), load if entry is None else entry, total(data), 0, 0]
    img = struct.pack("<8Q", *head, -sum(head) & M) + data
    if problem(img):
        raise ValueError(problem(img))
    return img


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    number = lambda t: int(t.replace("$", "0x"), 0)
    ap.add_argument("file")
    ap.add_argument("-o", default="")
    ap.add_argument("--load", type=number, default=LOW)
    ap.add_argument("--entry", type=number)
    ap.add_argument("--info", action="store_true")
    a = ap.parse_args()
    data = open(a.file, "rb").read()
    if a.info:
        if problem(data):
            sys.exit("%s: %s" % (a.file, problem(data)))
        print("%s: load %08X, %d bytes, entry %08X, sum %016X" % ((a.file,) + cells(data[8:40])[0:1] + cells(data[16:24])
                                                                  + cells(data[24:32]) + cells(data[32:40])))
    else:
        try:
            img = make(data, a.load, a.entry)
        except ValueError as e:
            sys.exit("%s: %s" % (a.file, e))
        open(a.o or a.file.rsplit(".", 1)[0] + ".img", "wb").write(img)
