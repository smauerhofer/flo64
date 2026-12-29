# netsendcheck.py: netsend.py against a stand-in for the board, over this computer's own network (make netcheck): datagrams lost, twice, too late, refused
import socket, struct, threading
import netsend


def board(data, lose=0, twice=False, refuse=None, silent=False, late=False):
    """does as TF-IMAGE in inet.fs; loses every lose-th datagram, both ways"""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", 0))
    s.settimeout(0.1)
    got, n, who, done, count = b"", 0, None, False, [0]

    def out(b):
        count[0] += 1
        if not lose or count[0] % lose:
            for _ in range(2 if twice else 1):
                s.sendto(b, who)

    def work():
        nonlocal got, n, who, done
        quiet = 0
        while quiet < (8 if done else 60):
            try:
                b, w = s.recvfrom(600)
            except socket.timeout:
                quiet += 1
                continue
            except ConnectionError:
                continue
            quiet = 0
            count[0] += 1
            if silent or lose and count[0] % lose == 0:
                continue
            kind, k = struct.unpack(">HH", b[:4])
            if kind == 2 and n == 0:
                who = w
            elif kind == 3 and w == who and k == (n + 1) & 0xFFFF:
                got += b[4:]
                n += 1
                done = len(b) < 516
                if done and refuse:
                    s.sendto(b"\0\5\0\0" + refuse + b"\0", who)
                    return
            if late and n:
                out(struct.pack(">HH", 4, (n - 1) & 0xFFFF))
            out(struct.pack(">HH", 4, n & 0xFFFF))
    t = threading.Thread(target=work, daemon=True)
    t.start()
    says = netsend.send("127.0.0.1", "x.blk", data, port=s.getsockname()[1], wait=0.05, tries=5 if silent else 20)
    if not silent:
        t.join()
    return says, got


wrong = 0
bytes_ = lambda n: bytes(i * 7 + (i >> 8) & 255 for i in range(n))
for what, n, k, want in (("1000 bytes", 1000, {}, None), ("1024 bytes: an empty piece at the end", 1024, {}, None), ("lost datagrams", 30000, {"lose": 4}, None), ("each twice", 20000, {"twice": True}, None),
                         ("old confirmations", 20000, {"late": True}, None), ("a bad image", 1000, {"refuse": b"bad image"}, "the board says: bad image"), ("no board", 1000, {"silent": True}, "no answer")):
    says, got = board(bytes_(n), **k)
    ok = says == want and got == bytes_(n) if want is None else (says or "").startswith(want)
    wrong += not ok
    print("%-40s %s%s" % (what, says or "arrived", "" if ok else "   WRONG"))
print("netsendcheck: %d wrong" % wrong)
raise SystemExit(wrong != 0)
