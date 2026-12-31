# jpegsafe.py: 300 files of 10 damaged pictures each, for jpegsafe.sh (make safe).
import os, random

import jpegrandom

os.makedirs("build/safe", exist_ok=True)
r = random.Random(5)
for i in range(300):
    data = bytearray(b"".join(jpegrandom.picture(r, size=40, wild=r.random() < 0.3)[0] for _ in range(10)))
    for _ in range(r.randint(1, 60)):
        data[r.randrange(len(data))] = r.choice((0, 0xFF, r.randrange(256)))
    with open("build/safe/%d.jpg" % i, "wb") as f:
        f.write(data)
