# jpegtest.py: the model (jpegmodel.c) against libjpeg, as Pillow has it (make test, jpeg.md).
#   python jpegtest.py [first] [last]     seeds, the last one not included
import io, os, random, re, subprocess, sys

from PIL import Image, ImageChops, ImageFilter

import jpegrandom

MODEL = os.path.abspath("build/jpegmodel")
wrong = 0
tag = sys.argv[1] if len(sys.argv) > 1 else "0"


def model(data, *args):
    """[(text, w, h, pixels)]"""
    a, b = "build/t%s.jpg" % tag, "build/t%s.raw" % tag
    open(a, "wb").write(data)
    p = subprocess.run([MODEL, a, b, *args], capture_output=True, text=True, timeout=20)
    if p.returncode:
        return [("the model has ended with %d" % p.returncode, 0, 0, b"")]
    raw, at, out = open(b, "rb").read(), 0, []
    n = 2 if "fmt=1" in args else 4
    s = max([int(x[7:]) for x in args if x.startswith("shrink=")] + [0])
    for line in p.stdout.splitlines():
        m = re.search(r"(\d+) x (\d+)", line)
        w, h = ((int(x) + (1 << s) - 1) >> s for x in m.groups()) if m else (0, 0)
        out.append((line, w, h, raw[at:at + w * h * n]))
        at += w * h * n
    return out


def check(ok, what):
    global wrong
    if not ok:
        wrong += 1
        if wrong < 20:
            print("WRONG:", what)


def image(w, h, pixels):
    return Image.frombytes("RGB", (w, h), pixels, "raw", "BGRX")


def differs(a, b):
    return max(h.getextrema()[1] for h in ImageChops.difference(a, b).split())


def photo(r, w, h, soft):
    """something with edges, areas and noise"""
    im = Image.effect_noise((w, h), r.uniform(5, 60) if not soft else 5).convert("RGB")
    im = ImageChops.multiply(im, Image.radial_gradient("L").resize((w, h)).convert("RGB")) if r.random() < 0.5 else im
    im = Image.blend(im, Image.new("RGB", (w, h), tuple(r.randrange(256) for _ in range(3))), r.random())
    for _ in range(0 if soft else r.randint(0, 4)):
        x, y = r.randrange(w), r.randrange(h)
        im.paste(tuple(r.randrange(256) for _ in range(3)), (x, y, x + r.randint(1, w), y + r.randint(1, h)))
    return im.filter(ImageFilter.GaussianBlur(4)) if soft else im


def encode(im, **how):
    f = io.BytesIO()
    im.save(f, "JPEG", **how)
    return f.getvalue()


def main(first, last):
    most = 0
    for seed in range(first, last):
        r = random.Random(seed)
        w, h = r.randint(1, 90), r.randint(1, 90)
        grey = r.random() < 0.2
        im = photo(r, w, h, False)
        how = dict(quality=r.choice((5, 30, 75, 90, 100)), optimize=r.random() < 0.5)
        if not grey:
            how["subsampling"] = r.randint(0, 2)
            if r.random() < 0.1:
                how = dict(quality=how["quality"], keep_rgb=True)
        if r.random() < 0.5:
            how["restart_marker_blocks"] = r.randint(1, 9)
        data = encode(im.convert("L") if grey else im, **how)
        want = Image.open(io.BytesIO(data)).convert("RGB")
        (text, W, H, got), = model(data, "fancy")
        check(text.startswith("ok") and (W, H) == (w, h), "%d: %s" % (seed, text))
        if (W, H) == (w, h):
            d = differs(image(w, h, got), want)
            most = max(most, d)
            check(d <= 4, "%d: %d away from libjpeg, %s, %s" % (seed, d, text, how))
        # RGB565 is ARGB8888 without the lower bits
        full, short = model(data)[0][3], model(data, "fmt=1")[0][3]
        check(short == b"".join((full[i + 2] >> 3 << 11 | full[i + 1] >> 2 << 5 | full[i] >> 3).to_bytes(2, "little") for i in range(0, len(full), 4)), "%d: RGB565" % seed)
        check(full[3::4] == b"\xff" * (w * h), "%d: alpha" % seed)
        # smaller: grey ones exactly, the others nearly: a smooth picture, its pixels averaged here
        soft = photo(r, w, h, True)
        data = encode(soft.convert("L") if grey else soft, quality=95, **({} if grey else dict(subsampling=r.randint(0, 2))))
        full = model(data)[0][3]
        for s in (1, 2, 3):
            text, W, H, got = model(data, "shrink=%d" % s)[0]
            check((W, H) == ((w + (1 << s) - 1) >> s, (h + (1 << s) - 1) >> s), "%d: the size of the smaller one" % seed)
            for y in range(h >> s):
                for x in range(w >> s):
                    for c in range(3):
                        a = sum(full[4 * (((y << s) + j) * w + (x << s) + i) + c] for j in range(1 << s) for i in range(1 << s))
                        mean = (a + (1 << 2 * s >> 1)) >> 2 * s
                        check(abs(got[4 * (y * W + x) + c] - mean) <= (0 if grey else 3), "%d: %d times smaller at %d %d" % (seed, 1 << s, x, y))
        # random values and tables
        data, facts = jpegrandom.picture(r)
        (text, W, H, got), = model(data, "fancy")
        want = Image.open(io.BytesIO(data)).convert("RGB")
        check(text.startswith("ok"), "%d: random: %s" % (seed, text))
        if W:
            d = differs(image(W, H, got), want)
            most = max(most, d)
            check(d <= 4, "%d: random: %d away, %s" % (seed, d, text))
        # several, one after the other, the later ones with the first one's tables; then each alone by the model with all tables from before
        many = jpegrandom.stream(r, 4, wild=True)
        check([t[0][:2] for t in model(many)] == ["ok"] * 4, "%d: four in a row" % seed)
        # damage: an interval changed, or a marker lost
        while True:
            data, facts = jpegrandom.picture(r, size=100)
            if facts["restart"] and facts["intervals"] > 4:
                break
        good = model(data)[0]
        marks = [m.start() for m in re.finditer(rb"\xff[\xd0-\xd7]", data) if m.start() > data.rindex(b"\xff\xda")]
        i = r.randrange(1, min(len(marks) - 1, 7))
        a, b = marks[i - 1] + 2, marks[i]
        if r.random() < 0.5:                                        # the bytes between two markers
            hurt = data[:a] + bytes(r.choice((0, 0x55, 0xAA, r.randrange(255))) for _ in range(r.randrange(b - a + 8))) + data[b:]
            lost = {i}
        else:                                                       # a marker: its interval's end and the one behind it
            hurt = data[:b] + b"\x12\x34" + data[b + 2:]
            lost = {i, i + 1}
        text, W, H, got = model(hurt)[0]
        check(len(lost) == 1 or text.startswith("data"), "%d: damage not seen: %s" % (seed, text))
        mw, mh = 8 << facts["hs"], 8 << facts["vs"]
        for y in range(H):
            for x in range(W):
                m = (y // mh * facts["across"] + x // mw) // facts["restart"]
                if m not in lost and got[4 * (y * W + x):][:4] != good[3][4 * (y * W + x):][:4]:
                    check(False, "%d: interval %d is damaged, not %s" % (seed, m, lost))
                    break
        # anything at all must come to an end
        hurt = bytearray(data)
        for _ in range(r.randint(1, 10)):
            hurt[r.randrange(2, len(hurt))] = r.randrange(256)
        model(bytes(hurt[:r.choice((len(hurt), r.randrange(len(hurt))))]))
    r = random.Random(first)
    im = photo(r, 50, 40, False)
    check(model(encode(im, progressive=True))[0][0] == "kind", "a progressive one")
    check(model(encode(im.convert("CMYK")))[0][0] == "kind", "four colours")
    check(model(encode(im, progressive=True) + encode(im))[-1][0].startswith("ok"), "a good one behind a progressive one")
    print("jpegtest: seeds %d to %d, at most %d of 255 away from libjpeg; %d wrong" % (first, last - 1, most, wrong))
    return wrong != 0


if __name__ == "__main__":
    sys.exit(main(*[int(x) for x in sys.argv[1:]] or (1, 21)))
