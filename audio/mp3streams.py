#!/usr/bin/env python3
"""mp3streams.py: mp3model.c against the test streams of minimp3 (mp3.md): make streams.

A sample may be off by 1 of 65,536 steps: the results were worked out with floating point and rounded. Ours may have more samples at the end:
those results leave out the last frame. The files "nonstandard" are damaged or have tags; here only that the decoder gets through them.
"""
import array
import concurrent.futures
import glob
import os
import subprocess
import sys


def one(name):
    out = "build/stream_%s.pcm" % os.path.basename(name)[:-4]
    said = subprocess.run([os.path.abspath("build/mp3model"), name, out], capture_output=True, text=True, timeout=60)
    if said.returncode:
        return name, "ended with %d" % said.returncode, True
    if "nonstandard" in name:
        return name, said.stdout.strip(), False
    got, want = array.array("h", open(out, "rb").read()), array.array("h", open(name[:-4] + ".pcm", "rb").read())
    worst = max((abs(a - b) for a, b in zip(got, want)), default=99)
    return name, "%s; %d samples, off by %d at most" % (said.stdout.strip(), len(want), worst), worst > 1 or not len(want) <= len(got) <= len(want) + 2304


names = sorted(glob.glob(sys.argv[1] + "/*.bit"))
if not names:
    sys.exit("no test streams in " + sys.argv[1])
wrong = 0
with concurrent.futures.ThreadPoolExecutor(6) as pool:
    for name, text, bad in pool.map(one, names):
        wrong += bad
        print("%s%s: %s" % ("WRONG: " if bad else "", os.path.basename(name), text))
print("mp3streams: %d streams, %d wrong" % (len(names), wrong))
sys.exit(wrong > 0)
