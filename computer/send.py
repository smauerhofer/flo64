# send.py: an image to the boot loader, or to FORTH's INSTALL and RECEIVE, over the serial port, then a terminal (boot.md). Needs pyserial.
# A file that is no image gets a header with load = 0: RECEIVE takes it, the loader and INSTALL refuse it.
#   python send.py --port COM4 build/hello.img            waits until the loader asks: load the bitstream, or press S1
#   python send.py --port COM4 build/hello.img --now      sends at once: the loader has asked already
#   python send.py --port COM4                            only the terminal
# Ctrl-] ends it. In mintty without winpty there are no single keys: a line is sent when Enter is pressed.
import argparse, os, sys, threading, time

import image

ASK = b"send the image"


def show(data):
    sys.stdout.write(data.decode("latin-1").replace("\r\n", "\n").replace("\r", ""))
    sys.stdout.flush()


def keys():
    """what is typed, piece by piece"""
    if os.name == "nt" and sys.stdin.isatty():
        import msvcrt
        while (c := msvcrt.getwch()) != "\x1d":
            if c in "\x00\xe0":
                msvcrt.getwch()                     # an arrow and such: not sent
            else:
                yield c
    else:
        for line in sys.stdin:
            yield line.rstrip("\r\n") + "\r"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("image", nargs="?")
    ap.add_argument("--port", default="COM4")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--now", action="store_true")
    a = ap.parse_args()
    data = open(a.image, "rb").read() if a.image else b""
    if a.image and data[:8] != image.MAGIC:
        data = image.wrap(data)
    elif a.image and image.problem(data):
        sys.exit("%s: %s" % (a.image, image.problem(data)))
    try:
        import serial
    except ImportError:
        sys.exit("pyserial is missing: python -m pip install pyserial")
    port = serial.Serial(a.port, a.baud, timeout=0.05)

    def reader():
        """shows what comes. Each time the loader asks, the image goes out; three times at most"""
        seen, sent = b"", 0
        while True:
            if data and sent < 3 and (ASK in seen or a.now and not sent):
                seen, sent = b"", sent + 1
                time.sleep(0.05)
                show(port.read(256))
                print("[send.py: %d bytes, %.0f s]" % (len(data), len(data) * 10 / a.baud), flush=True)
                port.write(data)
                port.flush()
            new = port.read(256)
            show(new)
            seen = (seen + new)[-64:]

    threading.Thread(target=reader, daemon=True).start()
    try:
        for text in keys():
            port.write(text.encode("latin-1", "replace"))
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
