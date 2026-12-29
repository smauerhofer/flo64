#!/usr/bin/env python3
"""netsend.py: a file to the board over the network, as ../computer/send.py does it over the serial port (net.md). TFTP, RFC 1350.

  python netsend.py 192.168.1.50 build/forth.img        on the board:  NET-INSTALL
  python netsend.py 192.168.1.50 build/demo.blk         on the board:  1024 NET-RECEIVE

The board must wait already: it shows its address. A file that is no image gets a header with load = 0.
"""
import argparse
import os
import socket
import struct
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "computer"))
import image                            # noqa: E402

PORT = 69


def asks(name):
    return b"\0\2" + name.encode("ascii", "replace") + b"\0octet\0"


def pieces(data):
    """the datagrams with the data; the last one is shorter than 512 bytes, maybe empty"""
    return [struct.pack(">HH", 3, (i // 512 + 1) & 0xFFFF) + data[i:i + 512] for i in range(0, len(data) + 1, 512)]


def send(board, name, data, port=PORT, wait=0.5, tries=20, show=lambda done, all: None):
    """None, or what went wrong"""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(wait)
    everything = [asks(name)] + pieces(data)
    try:
        for n, out in enumerate(everything):
            for _ in range(tries):
                s.sendto(out, (board, port))
                try:
                    while True:                     # an older confirmation is not a reason to send again
                        b, who = s.recvfrom(600)
                        if who[0] != board or len(b) < 4:
                            continue
                        kind, k = struct.unpack(">HH", b[:4])
                        if kind == 5:
                            return "the board says: " + b[4:].split(b"\0")[0].decode("latin-1")
                        if kind == 4 and k == n & 0xFFFF:
                            break
                    break
                except socket.timeout:
                    pass
                except ConnectionError:             # Windows: nobody listens there
                    pass
            else:
                return "no answer. Does the board wait (NET-RECEIVE, NET-INSTALL)? Is this its address?"
            show(n, len(everything) - 1)
        return None
    finally:
        s.close()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("board", help="its address, or its name")
    ap.add_argument("file")
    a = ap.parse_args()
    data = open(a.file, "rb").read()
    if data[:8] != image.MAGIC:
        data = image.wrap(data)
    elif image.problem(data):
        sys.exit("%s: %s" % (a.file, image.problem(data)))
    try:
        board = socket.gethostbyname(a.board)
    except OSError:
        sys.exit("netsend: there is no %s" % a.board)
    wrong = send(board, os.path.basename(a.file), data, show=lambda n, all: n % 64 and n != all or print("\r%d of %d KB" % (min(n * 512, len(data)) // 1024, len(data) // 1024), end="", flush=True))
    print()
    if wrong:
        sys.exit("netsend: " + wrong)
    print("netsend: %s has arrived; the board writes it onto the card" % a.file)


if __name__ == "__main__":
    main()
