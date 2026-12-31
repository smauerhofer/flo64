#!/usr/bin/env python3
"""mp3random.py: a random MP3 stream that uses everything the format has, for the simulation (mp3.md).

  python mp3random.py seed frames out.mp3

The frames are built properly; what stands in them is random: rate, stereo, block types, tables, scale factors, the reservoir. The Huffman trees
have no holes, so any bits are values. Some streams are also damaged, or have other bytes between the frames.
"""
import random
import sys

import mp3tables as tables


def stream(rnd, frames):
    out, v1, sr, free = bytearray(), rnd.random() < 0.6, rnd.randrange(3), rnd.random() < 0.15
    crc, mode, kbits = rnd.random() < 0.2, rnd.randrange(4), tables.KBIT1 if v1 else tables.KBIT2
    hz = ((22050, 24000, 16000), (44100, 48000, 32000))[v1][sr]
    joint = rnd.random() < 0.6                                      # mostly: this is where the work is
    fixed = rnd.randrange(100, 1530)
    rare = rnd.choice((0, 0, 0.1))                                  # how often a frame says something impossible
    kept = 0                                                        # what the reservoir has
    for _ in range(frames):
        m = 1 if joint else mode
        nch, pad = 1 if m == 3 else 2, rnd.randrange(2)
        have = 4 + 2 * crc + ((17, 32) if v1 else (9, 17))[nch - 1]
        i = 0 if free else rnd.randrange(1, 15)
        size = (fixed if free else (144000 if v1 else 72000) * kbits[i] // hz) + pad
        if size < have:
            continue
        bits = []

        def put(value, n):
            bits.extend(value >> (n - 1 - b) & 1 for b in range(n))
        begin = rnd.randrange(min(kept, 511 if v1 else 255) + 1) if rnd.random() > rare else rnd.randrange(256)
        room = 8 * (size - have + begin)
        put(begin, 9 if v1 else 8)
        put(rnd.randrange(2), (5 if nch == 1 else 3) if v1 else nch)
        if v1:
            for _ in range(nch):
                put(rnd.randrange(16), 4)
        same = rnd.random() < 0.7                                   # both channels with the same kind of block
        for gr in range(1 + v1):
            block = None
            for c in range(nch):
                length = min(4095, rnd.choice((0, rnd.randrange(room + 1), room // 2, room // 4, min(room, rnd.randrange(300)))))
                room -= length
                put(length if rnd.random() > rare else rnd.randrange(4096), 12)
                put(rnd.choice((0, rnd.randrange(289), rnd.randrange(60), 288)) if rnd.random() > rare / 4 else rnd.randrange(512), 9)
                put(rnd.choice((210, rnd.randrange(120, 230), rnd.randrange(256))), 8)
                put(rnd.randrange(16) if v1 else rnd.choice((rnd.randrange(512), rnd.randrange(512), rnd.choice((399, 400, 499, 500, 511)))), 4 if v1 else 9)
                if not (same and block):
                    block = (rnd.randrange(2), rnd.choice((1, 2, 2, 3)) if rnd.random() > rare / 4 else 0, rnd.randrange(2))
                put(block[0], 1)
                if block[0]:
                    put(block[1], 2)
                    put(block[2], 1)
                    for _ in range(2):
                        put(rnd.randrange(32), 5)
                    for _ in range(3):
                        put(rnd.choice((0, rnd.randrange(8))), 3)
                else:
                    for _ in range(3):
                        put(rnd.randrange(32), 5)
                    put(rnd.randrange(16), 4)
                    put(rnd.randrange(8), 3)
                put(rnd.randrange(8 if v1 else 4), 3 if v1 else 2)  # preflag, scale, table of the quads
        side = bytes(int("".join(map(str, bits[b:b + 8])), 2) for b in range(0, len(bits), 8))
        head = bytes((0xFF, 0xF2 | v1 << 3 | (not crc), i << 4 | sr << 2 | pad << 1, m << 6 | (rnd.randrange(4) if m == 1 else 0) << 4 | rnd.randrange(16)))
        dense = rnd.random() < 0.8                                  # else mostly zeros
        main = bytes(rnd.randrange(256) & (255 if dense else rnd.randrange(256) & rnd.randrange(256)) for _ in range(size - have))
        frame = head + bytes(2 * crc) + side + main
        assert len(frame) == size
        out += frame
        kept = min(511, begin + size - have)
        if rnd.random() < rare:
            out += bytes(rnd.choice((255, rnd.randrange(256))) for _ in range(rnd.randrange(1, 40)))
    if rnd.random() < 0.3:                                          # damaged
        for _ in range(rnd.randrange(1, 6)):
            at = rnd.randrange(len(out))
            if rnd.random() < 0.5:
                out[at] ^= 1 << rnd.randrange(8)
            else:
                del out[at:at + rnd.randrange(1, 50)]
    return bytes(out)


if __name__ == "__main__":
    seed, n, name = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
    data = b""
    for part in range(n // 4 or 1):                                 # a new kind of stream every four frames
        data += stream(random.Random(seed * 1000 + part), 4)
    open(name, "wb").write(data)
