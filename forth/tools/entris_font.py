"""entris_font.py: the smooth font of the Entris slideshow (source/entris.fb)
and of the Grenchen slideshow (source/grenchen.fb, --block 21100).

Renders an outline font (Segoe UI; bold for the big sizes) with 16 levels of
coverage a pixel, in one size for each scale the slides use, and writes it in
the slideshow's format (see the block "Entris: the font" in entris.fb):

    python tools/entris_font.py source/entris.fb build/entris.fnt

The characters: printable ASCII and every other character of the strings
(S" ..." and ." ...") in the .fb file (Latin-1). Then an image of it for
RECEIVE and onto the card at block 20100 (make slides does all this but the sending):

    make file FILE=build/entris.fnt PORT=COM4
    (on the board)  20100 RECEIVE

Needs Pillow: python -m pip install pillow
"""
import argparse
import os
import re
import struct
import sys

from PIL import Image, ImageDraw, ImageFont

# scale of the slides : em in pixels : r(egular) or b(old)
SIZES = "1:13:r,2:21:b,3:31:b,5:50:b,6:60:b"

REGULAR = ["C:/Windows/Fonts/segoeui.ttf", "C:/Windows/Fonts/arial.ttf",
           "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"]
BOLD = ["C:/Windows/Fonts/segoeuib.ttf", "C:/Windows/Fonts/arialbd.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"]

FIRST, COUNT = 32, 224          # the characters 32 .. 255
MAGIC = b"EF01"
BLOCK = 4096
MAX_BLOCKS = 64                 # #EFONT-MAX in entris.fb


def first_there(paths, given):
    if given:
        return given
    for p in paths:
        if os.path.exists(p):
            return p
    sys.exit("entris_font: no font found; give --regular / --bold")


def characters(fb):
    text = open(fb, encoding="utf-8").read()
    chars = {chr(c) for c in range(32, 127)}
    for m in re.finditer(r'(?:S|\.)" ([^"]*)"', text):
        chars |= set(m.group(1))
    bad = sorted(c for c in chars if ord(c) > 255)
    if bad:
        sys.exit(f"entris_font: not Latin-1: {''.join(bad)!r}")
    return chars


def render(font, ch):
    """(advance, x, y, w, h, pixels): x y the bitmap's top left from the pen
    at the baseline; the pixels 4 bits each, 2 a byte, the left one high."""
    em = font.size
    side = em * 4
    img = Image.new("L", (side, side), 0)
    ox, oy = em, em * 3                  # the pen at the baseline
    ImageDraw.Draw(img).text((ox, oy), ch, font=font, fill=255, anchor="ls")
    adv = round(font.getlength(ch))
    box = img.getbbox()
    if not box:
        return adv, 0, 0, 0, 0, b""
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    px = img.crop(box).tobytes()
    out = bytearray()
    for y in range(h):
        row = [(px[y * w + x] * 15 + 127) // 255 for x in range(w)]
        if len(row) % 2:
            row.append(0)
        out += bytes((row[i] << 4) | row[i + 1] for i in range(0, len(row), 2))
    return adv, x0 - ox, y0 - oy, w, h, bytes(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("fb", help="the slideshow's source (its strings' characters)")
    ap.add_argument("out", help="the font file to write")
    ap.add_argument("--sizes", default=SIZES, help=f"scale:em:r|b,... ({SIZES})")
    ap.add_argument("--regular", help="the regular font (.ttf)")
    ap.add_argument("--bold", help="the bold font (.ttf)")
    ap.add_argument("--block", type=int, default=20100,
                    help="the block the board RECEIVEs it at (default 20100)")
    a = ap.parse_args()

    regular = first_there(REGULAR, a.regular)
    bold = first_there(BOLD, a.bold)
    chars = characters(a.fb)
    sizes = []
    for spec in a.sizes.split(","):
        scale, em, kind = spec.split(":")
        sizes.append((int(scale), int(em), bold if kind == "b" else regular))

    head = 14 + 16 * len(sizes)
    tables = []                          # per size: (record, entries, pixels)
    for scale, em, path in sizes:
        font = ImageFont.truetype(path, em)
        cap = -render(font, "H")[2]      # the capitals' height above the baseline
        line = sum(font.getmetrics())
        glyphs = []
        space = round(font.getlength(" "))
        for c in range(FIRST, FIRST + COUNT):
            ch = chr(c)
            glyphs.append(render(font, ch) if ch in chars else (space, 0, 0, 0, 0, b""))
        tables.append((scale, em, cap, line, glyphs))

    # lay it out: header, records, the tables, then the pixels
    data = bytearray(head)
    offsets = []
    for _ in tables:
        offsets.append(len(data))
        data += bytes(16 * COUNT)
    for t, (scale, em, cap, line, glyphs) in zip(offsets, tables):
        for i, (adv, x, y, w, h, px) in enumerate(glyphs):
            struct.pack_into("<HhhHHHI", data, t + 16 * i, adv, x, y, w, h, 0, len(data))
            data += px
    while len(data) % 4:
        data.append(0)
    struct.pack_into("<4sHHHI", data, 0, MAGIC, len(sizes), FIRST, COUNT, len(data))
    for i, (t, (scale, em, cap, line, _)) in enumerate(zip(offsets, tables)):
        struct.pack_into("<HHHHI4x", data, 14 + 16 * i, scale, em, cap, line, t)

    blocks = (len(data) + BLOCK - 1) // BLOCK
    if blocks > MAX_BLOCKS:
        sys.exit(f"entris_font: {len(data)} bytes, {blocks} blocks: more than {MAX_BLOCKS}")
    os.makedirs(os.path.dirname(a.out) or ".", exist_ok=True)
    with open(a.out, "wb") as f:
        f.write(data)
    print(f"{a.out}: {len(chars)} characters, {len(sizes)} sizes "
          f"({os.path.basename(regular)}, {os.path.basename(bold)}), "
          f"{len(data)} bytes, {blocks} blocks")
    print(f"        on the board: {a.block} RECEIVE")


if __name__ == "__main__":
    main()
