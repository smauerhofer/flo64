"""grenchen_pics.py: the photos of the Grenchen slideshow (source/grenchen.fb).

Fetches the photos from the web site of the city of Grenchen (grenchen.ch, its
pictures are on pcdn1.i-web.ch) and of the Jura-Sternwarte (jurasternwarte.ch), cuts each to the size its slide shows it at,
reduces it to 96 colours of its own (dithered) and writes them all into one
file in the slideshow's format (see the block "Grenchen: pictures" in
grenchen.fb):

    python tools/grenchen_pics.py build/grenchen.pic

Then onto the card at block 21200 (make slides does all this but the sending):

    make file FILE=build/grenchen.pic PORT=COM4
    (on the board)  21200 RECEIVE

The photos are kept in build/grenchen/ (fetched once); a preview of each
picture as the board will show it is written there too (*-flo64.png). To use
another photo, put a file of the same name (title.jpg, ...) into
build/grenchen/ and run it again: a file that is there is not fetched.

Needs Pillow: python -m pip install pillow
"""
import argparse
import os
import struct
import sys
import urllib.request

from PIL import Image

CDN = "https://pcdn1.i-web.ch/"
JSW = "https://www.jurasternwarte.ch/wp-content/uploads/"
# name, the photo on grenchen.ch, width, height (the order: the slideshow's
# picture numbers 0 .. 7, the constants P-TITLE .. P-STARS in grenchen.fb;
# a path is on pcdn1.i-web.ch, a full URL elsewhere)
PICTURES = [
    ("title", "enuqQVDRnJ8-uVa94d0qEUUF4_w=/0x0/smart/filters:strip_exif()"
              "/g215/0/0/591dad5272a52", 640, 360),     # Blick auf Grenchen
    ("tech", "Y6-yJfrdgL7xTsOD-D80SU9RchU=/0x0/smart/filters:strip_exif()"
             "/g215/0/0/46481e328fdbb", 384, 288),      # Technologie 1
    ("velodrome", "13eEfFUKYAFzcE3J5Zo_v4JoW58=/0x0/smart/filters:strip_exif()"
                  "/g215/0/0/563b297dbf8f3", 384, 288),  # Velodrome Suisse
    ("airport", "bV8mxRF1ctg_WjZ8FPR5o5CLpV8=/0x0/smart/filters:strip_exif()"
                "/g215/0/0/45d5d4a64f999", 384, 288),   # Flughafen
    ("witi", "CYEtCw_YXv8hQOCSwayKSmuTfzw=/0x0/smart/filters:strip_exif()"
             "/g215/0/0/ffcc57e5fdbad", 384, 288),      # Witilandschaft
    ("market", "Oqqt0MQ9002iF8o64RrxzwYzLkM=/0x0/smart/filters:strip_exif()"
               "/g215/0/0/45d5d4dd12915", 384, 288),    # Marktplatz
    ("alps", "JnrLlLinO3GyxkbGaoeDnV-AKEI=/0x0/smart/filters:strip_exif()"
             "/g215/0/0/591dadff53bef", 384, 288),      # Alpensicht
    ("stars", JSW + "2024/03/M-42-scaled.jpg", 384, 288),  # jurasternwarte.ch: M42
]

MAGIC = b"GP01"
FIRST, COLOURS = 160, 96         # the palette's entries 160 .. 255
BLOCK = 4096
MAX_BLOCKS = 300                 # #PIC-MAX in grenchen.fb


def fetch(name, path, cache):
    """The photo name from the cache, else from grenchen.ch's server."""
    for ext in (".jpg", ".jpeg", ".png", ".webp"):
        f = os.path.join(cache, name + ext)
        if os.path.exists(f):
            return f
    f = os.path.join(cache, name + ".jpg")
    print(f"fetching {name} ...")
    url = path if path.startswith("http") else CDN + path
    req = urllib.request.Request(url, headers={"User-Agent": "slideshow"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r, open(f, "wb") as out:
            out.write(r.read())
    except OSError as e:
        sys.exit(f"grenchen_pics: {name}: {e}\n  put the photo as {f} and run it again")
    return f


def cover(img, w, h):
    """img scaled to cover w x h, its middle cut out."""
    img = img.convert("RGB")
    s = max(w / img.width, h / img.height)
    img = img.resize((max(w, round(img.width * s)), max(h, round(img.height * s))),
                     Image.LANCZOS)
    x, y = (img.width - w) // 2, (img.height - h) // 2
    return img.crop((x, y, x + w, y + h))


def reduce(img):
    """(palette of COLOURS (r, g, b), the pixels as palette numbers FIRST ..)."""
    q = img.quantize(colors=COLOURS, method=Image.Quantize.MEDIANCUT,
                     dither=Image.Dither.FLOYDSTEINBERG)
    pal = q.getpalette()[:3 * COLOURS]
    pal += [0] * (3 * COLOURS - len(pal))
    colours = [tuple(pal[3 * i:3 * i + 3]) for i in range(COLOURS)]
    pixels = bytes(FIRST + p for p in q.tobytes())
    return colours, pixels, q


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("out", help="the file of the pictures to write")
    ap.add_argument("--cache", help="where the photos are kept (default: build/grenchen)")
    a = ap.parse_args()
    cache = a.cache or os.path.join(os.path.dirname(a.out) or ".", "grenchen")
    os.makedirs(cache, exist_ok=True)

    n = len(PICTURES)
    data = bytearray(16 + 16 * n)
    for i, (name, path, w, h) in enumerate(PICTURES):
        img = cover(Image.open(fetch(name, path, cache)), w, h)
        colours, pixels, q = reduce(img)
        q.convert("RGB").save(os.path.join(cache, name + "-flo64.png"))
        while len(data) % 16:
            data.append(0)
        off = len(data)
        for r, g, b in colours:                     # a cell each: $00BBGGRR
            data += struct.pack("<I", r | g << 8 | b << 16)
        data += pixels
        struct.pack_into("<IHHHH4x", data, 16 + 16 * i, off, w, h, COLOURS, FIRST)
        print(f"  {i} {name}: {w} x {h}")
    while len(data) % 4:
        data.append(0)
    struct.pack_into("<4sHHI4x", data, 0, MAGIC, n, 0, len(data))

    blocks = (len(data) + BLOCK - 1) // BLOCK
    if blocks > MAX_BLOCKS:
        sys.exit(f"grenchen_pics: {blocks} blocks: more than {MAX_BLOCKS}")
    with open(a.out, "wb") as f:
        f.write(data)
    print(f"{a.out}: {n} pictures, {len(data)} bytes, {blocks} blocks")
    print("        on the board: 21200 RECEIVE")


if __name__ == "__main__":
    main()
