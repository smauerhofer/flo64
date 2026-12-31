#!/usr/bin/env python3
"""mp3tables.py: the tables of the MP3 decoder (mp3.md), and what is made of them for the model and the hardware.

  python mp3tables.py            writes build/mp3tab.h for mp3model.c and build/mp3_*.hex for the Verilog

HUFF, QUADS, WINDOW, LONG, SHORT and PARTS are the numbers of the MP3 standard (ISO 11172-3, 13818-3), taken over from the tables of minimp3
(https://github.com/lieff/minimp3, CC0: in the public domain) into the forms below. The others are worked out.
"""
import math
import os

# The Huffman trees, node by node: a dot is a fork, first what comes behind a 0, then behind a 1. A leaf is x and y in hex.
# Tables 0, 4, 14 have no code; 16 to 23 share 16's tree, 24 to 31 the one of 24: they differ in LINBITS
HUFF = {
    1: (
        "...11011000"),
    2: (
        "......220212.212011.011000"),
    3: (
        "......220212.21201011.0100"),
    5: (
        "........33233231..1303.3022..1221.022011.011000"),
    6: (
        ".......330323.3230.1331..220212..212001.11.1000"),
    7: (
        "..........5545.5453.3544..255215..51.0534.50.4333...244214.4140....0423.3203.1331..302212..21.022011.011000"),
    8: (
        "...........55544553..354425..520515..51.3443..503324...421441..0440.2332....1331.033022.0220.122111..011000"),
    9: (
        ".........554535.53.5405..4425.5215..5134.43.5004...2442.3340.1441...233213.31.0330...220212.2120..1101.1000"),
    10: (
        "...........7767.7657..756647..7456.6537...7346..555463.2772....640770.62.4535..06.534417...71.3626...255215.51.3443..1661.60.0550."
        "....2442.3304.1441..4023.3203..1331.3022...1221.022011.011000"),
    11: (
        "..........7767.7675..6647.74.5755...566537.7346....4554.355327.72.6407..71.1770..3663.60.4425.....52051562..260616..61.5134..50.43"
        "33.2442.....1441.0440.2332.1331...03302221..12.022011..011000"),
    12: (
        "..........776776.5775..6647.7465..5637..735527...7246.6417..71.0770.3663....4554.44.0605.2662..61.1660..3553.2552....1551.3443...5"
        "00424.4214..3341.2332.....40033013.3122.1221....02200011.0110"),
    13: (
        "...................fefcfdedff.efdf..eecf.debf...fbce.dc.afe9.ecdd....facdbe.eb9f..f9ea.bddb....8ff8.cc.ae9e..8e.7f7ef7..da.adbc..c"
        "bf66f....e85f.9dd9..f5e7.acbb...4ff4..cae6f3.3f.8dd8....2ff2..6e9c0f...c95eab..7dd74e....c8d63e.b9.9baa.1ff1....f0.bae5..e48c.6de3"
        "..e2.2e0e.1ee1....e05d.d57c..c74d.8bb8...d49a.a96c.c63d......d37b2d.d21d..b7.5cc5..997ac3....a7974bd1..0dd0.8aa8....4cc4.6bb6.3c2c"
        "..c25b..b5891c.....c1.980c.c0.b46a...a6793b.b3.885a...2b.a569.a4.7887..94.7776b2...1bb1..0bb0.964a...3aa3.5995.2aa2.....1aa1..0a68"
        "a0...864993..3958.8567...2992..577538..83.6647..7456.6573...1991..0990.4884...72.466428.8218......372717.71.5507...7036.6345..5426"
        ".6235..81.0880..1661.0660.....534425.5205.1551...3443.5024..423314....41.0440..233213..3103.3022..1221.0220..11011000"),
    15: (
        ".............ffef.fedf.ee.fdcf...fcde.edbf.fb.ceec...ddaf.fabe..ebcd.dc9f....f9ea.bddb..8ff8.cc9e...e97f.f7ad..dabc.6f.ae0f....cbf"
        "6..8ee8.5f9d..f57e.e7ac...cabb..d98d4f..f43f.f3d8.....e62f.f2.6ef0..1ff1.9cc9...5eab.bae5..7dd7.4ee4....8cc8.3e6d..d6e3.9bb9...2ea"
        "a.e21e..e1.0ee0.5dd5......7cc7.4d8b.d4.b89a...a96c.c63d.d3d2....2d0d1d.7bb7..d1.5cd0.c58a....a84c.c46b..b6.990c.3cc3...7aa7.a6.c00"
        "b.c2.2c5b......b51c.8998..c14b.b46a...3b79b3..9788.2b5a...b2.a51b.b1.b069...964a.a478..873aa3....5995.2aa2..1aa1..0aa068...8649.94"
        "39..93.7709.5885......2967.7692.91.1990...4884.5775..3883.6647...2882.1881...7408.8056..6537.7346....2772.6417..5571..077036...634"
        "5.5426..6216..066035.....61.5344.2552..1551..055034...4324.4233.41.1404...2332..400313..313022....1221.022011..011000"),
    16: (
        "...........effe.dffd..cffc.bffb..af.fa9f..f9f88f...7ff7.6ff6ff....5ff54f.f4f3..f0.3f......ce.ecddde.e9.ead9.ee.edeb..becd..dcdbae."
        "..cc.adda..7eacca...c97d5ebdf2....2f0f1f.f1.....9e.bccb..8ee8.9de7...bb8d.d86e.e69c....abba.e5d7.4e.e48c..c83e.6d.d69b.....b9aae1."
        "d4.b8a9..7b.b7d0e3...0ee0.5dd5..7cc7.4d8b.......9a6c.c63d..5cc50d...8aa8.994c..b67a3c....5b891c.c0.9879.e2.2e1e....d32d.d2d1..3b.9"
        "7881d...c46b.c3a7.2c.c2b5.....c10c.4bb4..6aa6b3...5aa52b.b21b...b1.0bb0..6996.4aa4...7887a3..3a592a........9568a1..867794...495767"
        "a2..1a.0aa0..3993.5885...2992..760919..91.9048..8475.3883.....662882..477418..8180..085637...73.6546.2772...64550717....71.7036..6"
        "345.5426..6216.61.0660...53.3544.2552.51.1505......3443.5024..423314..41.0440.2332..1331..033022..1221.0220..11011000"),
    24: (
        "........effe.dffd..cffc.bffb..fa.af9f.f9f8....8f7ff7.6ff6..5ff5.4ff4....3ff3.2ff2..f1.1ff0...0f..eede.edce...ecdd.beeb..cddc.aeea."
        "...bddb.cc9e..e9ad.dabc...cb8e.e89d..d97e.e7acff.........cabb.8dd8...0ee00de6...6e9cc9.5eba...e5.ab7d.d7e4..8cc8..4e2e3e....6dd6.e"
        "39b..b9aa.e21e...e15d.d57c..c74d.8bb8.....d49a.a96c..c63d.d32d...d21d.7bb7..d15c.c58a....a899.4cc4..6bb6..d00c3c...c37a.a72c..c25b"
        ".b51c......8998.c14b...c00b3b..b00a1a..b4.6aa6..7997..a00990...b388..2b5ab2...a51b.b169.96a4.....4a7887.3aa3..5995.2aa2...a168.867"
        "7..4994.3993......5885.2967..7692.1991...4884.5775..3883.6628....8218.4774..81.0880.5665...17.077073..372772....4664.5571..3663.45"
        "54...2662.1661...066035.5344.......2552.15.0550.51.3443..2442.3314...41.0440.2332.1331....03302212.21.0220..1101.1000"),
}
# The two trees for four values of 0 or 1: v w x y, v the highest bit
QUADS = ("......bf.de..759..63.ac..21.480", "....fe.dc..ba.98...76.54..32.10")
LINBITS = [0] * 16 + [1, 2, 3, 4, 6, 8, 10, 13, 4, 5, 6, 7, 8, 9, 11, 13]

# The window of the filter bank, its first half and the middle, times 65,536: WINDOW[512 - i] = WINDOW[i]. The standard's D[i] is negative
# for i with bit 6 set
WINDOW = [
    0, -1, -1, -1, -1, -1, -1, -2, -2, -2, -2, -3, -3, -4, -4, -5, -5, -6, -7, -7, -8, -9, -10, -11, -13, -14, -16, -17, -19, -21, -24, -26,
    -29, -31, -35, -38, -41, -45, -49, -53, -58, -63, -68, -73, -79, -85, -91, -97, -104, -111, -117, -125, -132, -139, -147, -154, -161,
    -169, -176, -183, -190, -196, -202, -208, -213, -218, -222, -225, -227, -228, -228, -227, -224, -221, -215, -208, -200, -189, -177,
    -163, -146, -127, -106, -83, -57, -29, 2, 36, 72, 111, 153, 197, 244, 294, 347, 401, 459, 519, 581, 645, 711, 779, 848, 919, 991, 1064,
    1137, 1210, 1283, 1356, 1428, 1498, 1567, 1634, 1698, 1759, 1817, 1870, 1919, 1962, 2001, 2032, 2057, 2075, 2085, 2087, 2080, 2063,
    2037, 2000, 1952, 1893, 1822, 1739, 1644, 1535, 1414, 1280, 1131, 970, 794, 605, 402, 185, -45, -288, -545, -814, -1095, -1388, -1692,
    -2006, -2330, -2663, -3004, -3351, -3705, -4063, -4425, -4788, -5153, -5517, -5879, -6237, -6589, -6935, -7271, -7597, -7910, -8209,
    -8491, -8755, -8998, -9219, -9416, -9585, -9727, -9838, -9916, -9959, -9966, -9935, -9863, -9750, -9592, -9389, -9139, -8840, -8492,
    -8092, -7640, -7134, -6574, -5959, -5288, -4561, -3776, -2935, -2037, -1082, -70, 998, 2122, 3300, 4533, 5818, 7154, 8540, 9975, 11455,
    12980, 14548, 16155, 17799, 19478, 21189, 22929, 24694, 26482, 28289, 30112, 31947, 33791, 35640, 37489, 39336, 41176, 43006, 44821,
    46617, 48390, 50137, 51853, 53534, 55178, 56778, 58333, 59838, 61289, 62684, 64019, 65290, 66494, 67629, 68692, 69679, 70590, 71420,
    72169, 72835, 73415, 73908, 74313, 74630, 74856, 74992, 75038]

# The widths of the scale factor bands, long and short, for 22,050 24,000 16,000 and 44,100 48,000 32,000. Mixed blocks: the first 36 values in
# long bands, then the short ones from the fourth on
LONG = [
    [6, 6, 6, 6, 6, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32, 38, 46, 52, 60, 68, 58, 54],
    [6, 6, 6, 6, 6, 6, 8, 10, 12, 14, 16, 18, 22, 26, 32, 38, 46, 54, 62, 70, 76, 36],
    [6, 6, 6, 6, 6, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32, 38, 46, 52, 60, 68, 58, 54],
    [4, 4, 4, 4, 4, 4, 6, 6, 8, 8, 10, 12, 16, 20, 24, 28, 34, 42, 50, 54, 76, 158],
    [4, 4, 4, 4, 4, 4, 6, 6, 6, 8, 10, 12, 16, 18, 22, 28, 34, 40, 46, 54, 54, 192],
    [4, 4, 4, 4, 4, 4, 6, 6, 8, 10, 12, 16, 20, 24, 30, 38, 46, 56, 68, 84, 102, 26],
]
SHORT = [
    [4, 4, 4, 6, 6, 8, 10, 14, 18, 26, 32, 42, 18],
    [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 32, 44, 12],
    [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 30, 40, 18],
    [4, 4, 4, 4, 6, 8, 10, 12, 14, 18, 22, 30, 56],
    [4, 4, 4, 4, 6, 6, 10, 12, 14, 16, 20, 26, 66],
    [4, 4, 4, 4, 6, 8, 12, 16, 20, 26, 34, 42, 12],
]
# How many scale factors have the same number of bits: for long, mixed and short blocks. [0..3] MPEG-1, then the six cases of MPEG-2, 4 each
PARTS = [
    [6, 5, 5, 5, 6, 5, 5, 5, 6, 5, 7, 3, 11, 10, 0, 0, 7, 7, 7, 0, 6, 6, 6, 3, 8, 8, 5, 0],
    [8, 9, 6, 12, 6, 9, 9, 9, 6, 9, 12, 6, 15, 18, 0, 0, 6, 15, 12, 0, 6, 12, 9, 6, 6, 18, 9, 0],
    [9, 9, 6, 12, 9, 9, 9, 9, 9, 9, 12, 6, 18, 18, 0, 0, 12, 12, 12, 0, 12, 9, 9, 6, 15, 12, 9, 0],
]


def tree(text, base=0):
    """[(what comes behind a 0, behind a 1)]: a leaf 0x8000 + its value, else the node's number"""
    nodes, at = [], 0
    width = 1 if text in QUADS else 2

    def one():
        nonlocal at
        if text[at] != ".":
            at += width
            return 0x8000 + int(text[at - width:at], 16)
        at += 1
        me = len(nodes)
        nodes.append(None)
        zero = one()
        nodes[me] = (zero, one())
        return base + me
    one()
    assert at == len(text)
    return nodes


def trees():
    """All trees one behind the other, and where each table's begins (tables 32 and 33: the QUADS); 0xFFF: the table has none"""
    all_, start, seen = [], [], {}
    for t in range(34):
        k = 24 if 24 <= t < 32 else 16 if 16 <= t < 24 else t
        text = QUADS[t - 32] if t >= 32 else HUFF.get(k)
        if text and k not in seen:
            seen[k] = len(all_)
            all_ += tree(text, len(all_))
        start.append(seen.get(k, 0xFFF))
    return all_, start


def bands(kind, rate):
    """The widths of the bands as the values come: kind 0 long, 1 mixed, 2 short (each window for itself)"""
    short = [w for w in SHORT[rate] for _ in range(3)]
    return LONG[rate] if kind == 0 else short if kind == 2 else LONG[rate][:8 if rate >= 3 else 6] + short[9:]


COS = [round(math.cos(j * math.pi / 72) * 2 ** 24) for j in range(37)]              # the IMDCT and its windows: a quarter of the circle
COS64 = [round(math.cos(j * math.pi / 64) * 2 ** 24) for j in range(33)]            # the filter bank
POWER = [round((256 + m) ** (4 / 3) * 2 ** 14) for m in range(257)]                 # m^(4/3), 256 .. 512
ROOT = [round(2 ** (k / 12) * 2 ** 24) for k in range(12)]
CI = [-0.6, -0.535, -0.33, -0.185, -0.095, -0.041, -0.0142, -0.0037]
CS = [round(1 / math.sqrt(1 + c * c) * 2 ** 24) for c in CI]                        # alias reduction
CA = [round(-c / math.sqrt(1 + c * c) * 2 ** 24) for c in CI]
PAN = [round(math.tan(p * math.pi / 12) / (1 + math.tan(p * math.pi / 12)) * 2 ** 24) if p < 6 else 2 ** 24 for p in range(7)]
PAN2 = [round(math.tan(p * math.pi / 12) / (1 + math.tan(p * math.pi / 12)) * math.sqrt(2) * 2 ** 24) if p < 6 else round(math.sqrt(2) * 2 ** 24) for p in range(7)]

KBIT1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
KBIT2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]


def main():
    os.makedirs("build", exist_ok=True)
    nodes, start = trees()
    with open("build/mp3tab.h", "w", newline="\n") as f:
        def put(kind, name, rows):
            flat = rows if not isinstance(rows[0], (list, tuple)) else ["{" + ",".join(map(str, r)) + "}" for r in rows]
            dim = "[]" if flat is rows else "[][%d]" % max(len(r) for r in rows)
            f.write("static const %s %s%s = {%s};\n" % (kind, name, dim, ",".join(map(str, flat))))
        put("unsigned short", "NODES", nodes)
        put("unsigned short", "START", start)
        put("unsigned char", "LINBITS", LINBITS)
        put("int", "WINDOW", WINDOW)
        put("unsigned char", "BANDS", [bands(k, r) + [0] for k in range(3) for r in range(6)])
        put("unsigned char", "PARTS", PARTS)
        for name in ("COS", "COS64", "POWER", "ROOT", "CS", "CA", "PAN", "PAN2"):
            put("int", name, globals()[name])
    def hexfile(name, words, digits):
        with open("build/mp3_%s.hex" % name, "w", newline="\n") as f:
            f.writelines("%0*x\n" % (digits, w & (1 << 4 * digits) - 1) for w in words)
    hexfile("cos", (COS + [0] * 64)[:64] + (COS64 + [0] * 64)[:64], 7)      # 0: the circle in 144 parts, 64: in 128
    hexfile("alias", CS + CA, 7)
    hexfile("window", WINDOW + [0] * 255, 5)
    # what comes behind a node's 0 and its 1: 0x100 + a leaf's value, or how many nodes further
    hexfile("tree", ([0x100 | c & 0xFF if c & 0x8000 else c - i for i, n in enumerate(nodes) for c in n] + [0] * 4096)[:4096], 3)
    hexfile("start", [(s == 0xFFF) << 15 | (LINBITS + [0, 0])[t] << 11 | s & 0x7FF for t, s in enumerate(start)] + [0] * 30, 4)
    hexfile("num", (POWER + ROOT + PAN + PAN2 + [0] * 512)[:512], 7)         # from 0, 257, 269, 276
    band = [0] * 1024                                                       # (6 * kind + rate) * 40 + the band
    for k in range(3):
        for r in range(6):
            for i, w in enumerate(bands(k, r)):
                band[(6 * k + r) * 40 + i] = w
    hexfile("band", band, 2)
    hexfile("part", [p for r in PARTS for p in r + [0] * 4] + [0] * 32, 2)
    size = [0] * 128                                                        # a frame's bytes: 64 for MPEG-1, 16 * rate, kbit/s
    for v1, hz, rates in ((0, (22050, 24000, 16000), KBIT2), (1, (44100, 48000, 32000), KBIT1)):
        for r in range(3):
            for i, kb in enumerate(rates):
                size[64 * v1 + 16 * r + i] = 72000 * (1 + v1) * kb // hz[r]
    hexfile("size", size, 3)


if __name__ == "__main__":
    main()
