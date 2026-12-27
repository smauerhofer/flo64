# picture.py: a frame written by frame_tb.v (a line "rrggbb" for each pixel) as a PNG file.
#   python picture.py frame.hex picture.png mode
import struct
import sys
import zlib

W, H = [(640, 480), (800, 600), (1024, 768), (1280, 720), (1920, 1080)][int(sys.argv[3])]
data = bytes.fromhex(open(sys.argv[1]).read().replace("\n", ""))
assert len(data) == 3 * W * H, "%d pixels, not %d x %d" % (len(data) // 3, W, H)
rows = b"".join(b"\0" + data[3 * W * y:3 * W * (y + 1)] for y in range(H))


def chunk(name, body):
    return struct.pack(">I", len(body)) + name + body + struct.pack(">I", zlib.crc32(name + body))


with open(sys.argv[2], "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
