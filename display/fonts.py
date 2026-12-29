# fonts.py: the first contents of the font RAM (video.md): font0.hex .. font3.hex, a file for each byte of a word, of fonts.hex.
#   Fonts 0 .. 4 are for cells of 8 x 8. Fonts 8 .. 12 are the same for cells of 8 x 16: every row twice.
#   python fonts.py fonts.hex <folder>
#   python fonts.py fonts.hex <file>.bin     fonts 0 .. 4 for the card's range FONTS: 2 KB each (../forth/forth.md, FONT)
import sys

chars = [bytes.fromhex(l) for l in open(sys.argv[1]) if not l.startswith("//")]
assert len(chars) == 5 * 256
if sys.argv[2].endswith(".bin"):
    open(sys.argv[2], "wb").write(b"".join(chars))
    sys.exit()
ram = bytearray(65536)
for i, rows in enumerate(chars):
    ram[16 * i:16 * i + 8] = rows
    ram[32768 + 16 * i:32768 + 16 * i + 16] = bytes(r for r in rows for _ in (0, 1))
for lane in range(4):
    with open("%s/font%d.hex" % (sys.argv[2], lane), "w", newline="\n") as f:
        f.write("".join("%02x\n" % b for b in ram[lane::4]))
