#!/usr/bin/env python3
"""apptest.py: the apps of source/ on the simulated computer (apps.md, "Testing"); make apps.

  python apptest.py [name ..]      build/app_NAME.txt what FORTH says, build/app_NAME_n.png the pictures
  no name: the games, pwm and scheme (three runs); shows: demo, entris and grenchen; lcars: the GUI; ledit: its editor. So each part takes less than 30 minutes

Each app is loaded from the card and ended with Esc. Then its own steps run without waiting for the pictures, with keys held down, and at
some places a picture is taken. Then it is loaded a second time. In the slideshows and the demo a wait takes no time here. The simulated
card ends at block 2046, so what lies behind it on a real card goes to other blocks here.
"""
import glob, concurrent.futures
import os
import re
import subprocess
import sys

os.chdir(os.path.dirname(os.path.abspath(__file__)))
SIDE = int(os.environ.get("SIDE", 8))              # so many at a time
LIMIT = 1780                                       # seconds for one
FIRST = dict(flo32=1080, demo=1300, invaders=1100, climb=1200, chess=1300, firefly=1400, lander=1500, brickfall=1600, defense=1700,
             swarm=1800, pwm=1900, scheme=1700, file=1024, lcars=1700, ledit=1760, entris=1300, grenchen=1300)

# a game: its vocabulary, a frame's steps, and what is played before each picture: a key to move, a key to fire, so many frames
GAMES = {
    "invaders": ("INVADE", "PLAY-STEP", ["$4F $52 150 T-RUN", "$50 $52 500 T-RUN"]),
    "brickfall": ("FALLING", "STEP MUSIC-STEP DIRTY @ IF DRAW-WELL 0 DIRTY ! THEN",
                  ["0 0 100 T-RUN $50 $2C 60 T-RUN $4F $2C 60 T-RUN 0 $2C 40 T-RUN", "0 0 300 T-RUN 4 $2C 400 T-RUN"]),
    "swarm": ("SWARMING", "SHIP-LOOK SHOTS-LOOK INSECTS-LOOK STEP", ["$4F $2C 300 T-RUN", "$50 $2C 500 T-RUN"]),
    "defense": ("DEFEND", "EX-LOOK BOMBER-LOOK FLASH STEP TUNE-STEP", ["0 0 100 T-RUN", "0 $2C 400 T-RUN"]),
    "lander": ("LUNAR", "SHOW-STAGE BEACONS STEP TUNE-STEP INSTRUMENTS", ["0 0 40 T-RUN", "$52 0 200 T-RUN", "0 0 900 T-RUN"]),
    "climb": ("CLIMBER", "PLAY-STEP", ["0 0 200 T-RUN", "$4F $2C 500 T-RUN"]),
    "firefly": ("FLY", "SHOW-STAGE STEP TUNE-STEP", ["0 0 200 T-RUN", "$50 0 200 T-RUN $52 0 300 T-RUN"]),
    "chess": ("CHESSV", "TICK", ["K-UP CH-KEY 13 CH-KEY K-UP CH-KEY K-UP CH-KEY 13 CH-KEY", "K-DOWN CH-KEY 102 CH-KEY"]),
}
# a show: its vocabulary, what comes before the slides, what behind them, the slides, how many in one run
SHOWS = {
    "demo": ("DEMOS", "0 D-QUIT !", "S-END", "S-TITLE S-PALETTE S-LINES S-CIRCLES S-BOXES S-SPLIT S-SPRITES S-LAYERS S-BLOCKS", 5),
    "entris": ("ENTRISV", "0 E-QUIT ! 0 E-PAUSED ! 0 E-NEXT ! EFONT-LOAD BRAND ON-SCREEN BUILD-TICKER SPRITES-OFF MOUSE-OFF GRAPHIC", "E-END",
               "S-TITLE S-COMP S-FACTS S-ATM S-CUSTODY S-TRADE S-VORSORGE S-NET S-PAY S-PEOPLE S-CONTACT", 6),
    "grenchen": ("GRENCHENV", "0 E-QUIT ! 0 E-PAUSED ! 0 E-NEXT ! GFONT-LOAD PICS-LOAD BRAND ON-SCREEN PICBUF-SIZE ALLOCATE THROW PICBUF ! "
                 "BUILD-TICKER SPRITES-OFF MOUSE-OFF GRAPHIC BLUE GRAD BAR START-TICKER", "E-END",
                 "S-TITLE S-FACTS S-WATCH S-HISTORY S-ECONOMY S-VELO S-AIR S-NATURE S-CULTURE S-STARS S-AWARDS S-CONTACT", 3),
}
WAIT = r": WAIT \( n -- \).*?REPEAT 2DROP ;"
CHANGES = {                                        # what a show's source is changed to for the test
    "demo": [(r": TICK \( n -- \).*?UNTIL DROP ;", ": TICK ( n -- )\n    D-SKIP @ IF DROP EXIT THEN\n    DROP PAUSE D-KEY? IF TRUE D-SKIP ! THEN ;")],
    "entris": [(WAIT, ": WAIT ( n -- )\n    E-NEXT @ IF DROP EXIT THEN\n    DROP PAUSE E-KEY 1 'TICK @ EXECUTE ;"), ("20100 CONSTANT", "1400 CONSTANT"),
               ("61 1 DO", "61 59 DO"), ("61 1 DO", "61 59 DO")],          # figures that count up
    "grenchen": [(WAIT, ": WAIT ( n -- )\n    E-NEXT @ IF DROP EXIT THEN\n    DROP PAUSE E-KEY ;"), ("21100 CONSTANT", "1400 CONSTANT"),
                 ("21200 CONSTANT", "1500 CONSTANT"), ("61 1 DO", "61 59 DO"), ("61 1 DO", "61 59 DO"),
                 ("0  240 0 DO", "0  5 0 DO"), ("0 SLIDE !  FRAMES", "1 SLIDE !  FRAMES")]        # the riders; Esc need not wait for the title,
}
DATA = {"entris": [("build/entris.fnt", 1400)], "grenchen": [("build/grenchen.fnt", 1400), ("build/grenchen.pic", 1500)]}
# the bench's prompt while a picture is taken; two lines end it. It is in the picture's top rows
SYNC = ''': T-SYNC CR ." > " BEGIN KEY 13 = UNTIL BEGIN KEY 13 = UNTIL ;
|
'''
RUN = '''VARIABLE T-MS  : T-RUN ( move fire n -- ) MILLIS @ T-MS ! DUP >R 0 DO OVER KEYS-HELD 2 + C! I 7 AND IF 0 ELSE DUP THEN KEYS-HELD 3 + C! \
%s LOOP 2DROP KEYS-HELD 8 ERASE MILLIS @ T-MS @ - R> SWAP . ." ms " . ." steps" ;
|
'''
ESC = "+{kb}<f3><+Esc><f%d><-Esc>\n"                 # held for so many pictures: Firefly takes a while to start
HOLD = {"firefly": 20}
SAME = ".S ORDER\n| [0] search: FORTH COMPUTER (ROOT)\n| definitions: FORTH  ok\n"


def card(run, items):
    """The simulated card from block 1024 on: source files and others, each at its block"""
    img = bytearray(4096 * 1022)
    for name, at in items:
        if name.endswith((".fb", ".scm")):
            out = "build/app_%s_%d.blk" % (run, at)
            subprocess.run([sys.executable, "blocks.py", "--first", str(at), name, "-o", out], check=True, stdout=subprocess.DEVNULL)
            name = out
        data, at = open(name, "rb").read(), (at - 1024) * 4096
        assert at + len(data) <= len(img), name + " does not fit on the simulated card"
        img[at:at + len(data)] = data
    open("build/app_%s.blk" % run, "wb").write(img)


def typed(voc, begin, places, end):
    """The word T-ALL with a picture after each place"""
    s = "DECIMAL ALSO FLO32 ALSO SYSTEM ALSO %s\n|  ok\n" % voc + SYNC.replace("|\n", "|  ok\n")
    s += begin[0] + ": T-ALL %s %s %s ;\n|  ok\nT-ALL\n| *\n" % (begin[1], " ".join(p + " T-SYNC" for p in places), end)
    for i in range(len(places)):
        s += "y\n+{pic%d}\n+{kb}<f2>\n+x\n" % (i + 1)
    return s


def prepare(app):
    """[(the run's name, what is typed)], with its card written"""
    lib, load = ("source/flo32.fb", FIRST["flo32"]), "%d LOAD\n" % FIRST[app]
    esc = ESC % HOLD.get(app, 3)
    start = "1080 LOAD\n|  ok\n" + load + "+{pic255}\n" + esc + "| * ok\n"
    if app in GAMES:
        voc, step, places = GAMES[app]
        card(app, [lib, ("source/%s.fb" % app, FIRST[app])])
        first, last = "SCREEN32 SETUP " + ("" if app == "chess" else "NEW-GAME"), ("CH-END" if app == "chess" else "END-GAME") + " SCREEN-BACK"
        return [(app, start + typed(voc, ((RUN % step).replace("|\n", "|  ok\n"), first), places, last)
                 + "ONLY FORTH DEFINITIONS\n| * ok\n" + load + esc + "| * ok\n" + SAME)]
    if app in SHOWS:
        voc, first, last, slides, side = SHOWS[app]
        s = open("source/%s.fb" % app, encoding="utf8").read()
        for a, b in CHANGES[app]:
            m = re.search(a, s, re.S)
            s = s[:m.start()] + b + s[m.end():]
        open("build/app_%s.fb" % app, "w", encoding="utf8", newline="\n").write(s)
        slides, runs = slides.split(), []
        for k in range(0, len(slides), side):
            run = "%s%d" % (app, k // side + 1)
            card(run, [lib, ("build/app_%s.fb" % app, FIRST[app])] + DATA.get(app, []))
            each = [("%d SLIDE ! " % i if app != "demo" else "0 D-SKIP ! ") + slides[i] for i in range(k, min(k + side, len(slides)))]
            before = ": T-OPEN SCREEN32 %s ;\n|  ok\n" % first
            runs.append((run, start + typed(voc, (before, "T-OPEN"), each, last + " SCREEN-BACK") + "ONLY FORTH DEFINITIONS\n| * ok\n" + SAME))
        return runs
    if app in ("lcars", "ledit"):
        s = open("source/ledit.fb", encoding="utf8").read()
        assert "10000 LOAD  //" in s
        open("build/app_ledit.fb", "w", encoding="utf8", newline="\n").write(s.replace("10000 LOAD  //", "%d LOAD  //" % FIRST["lcars"]))
        begin, *parts = re.split(r"(?m)^= (\S+)\n", open("app_lcars.txt", encoding="utf8").read())
        runs = list(zip(parts[::2], parts[1::2]))
        for run, _ in runs:
            card(run, [("source/file.fb", FIRST["file"]), ("source/flo32.fb", FIRST["flo32"]), ("source/invaders.fb", 1200), ("source/lcars.fb", FIRST["lcars"]), ("build/app_ledit.fb", FIRST["ledit"]), ("source/pwm.fb", FIRST["pwm"])])
        return [(run, begin + text) for run, text in runs if run.rstrip("0123456789") == app]
    if app == "scheme":
        begin, *parts = re.split(r"(?m)^= (\S+)\n", open("app_scheme.txt", encoding="utf8").read())
        for run in parts[::2]:
            card(run, [("source/scheme.fb", FIRST[app]), ("apptest.scm", 1900)])
        return [(run, begin + text) for run, text in zip(parts[::2], parts[1::2])]
    card(app, [("source/%s.fb" % app, FIRST[app])])
    return [(app, open("app_%s.txt" % app, encoding="utf8").read())]


def script(run, text):
    """[(what is typed, the pattern of the answer)], and the bytes for the bench go into build/app_RUN.bin (test.py)"""
    open("build/app_%s.txt.in" % run, "w", encoding="utf8", newline="\n").write(text)
    subprocess.run([sys.executable, "test.py", "typed", "build/app_%s.txt.in" % run, "build/app_%s.bin" % run], check=True)
    out = []
    for s in text.splitlines():
        if s.startswith("| ") or s == "|":
            out[-1][1] += s[2:] + "\n"
        elif not s.startswith(("+", "#")):
            out.append([s, ""])
    return out


def like(pattern, text):
    return re.fullmatch("".join({"*": ".*", "?": "."}.get(c) or re.escape(c) for c in pattern), text, re.S) is not None


def simulate(run):
    of = "../forth/build/app_%s" % run
    with open("build/app_%s.txt" % run, "wb") as f:
        subprocess.run(["wsl", "--", "timeout", str(LIMIT), "build/%s/run" % os.environ.get("BENCH", "vl_forth"), "+long=3500", "+picture=%s.hex" % of, "+card=../forth/build/%s.img"
                        % os.environ.get("IMG", "forth"), "+blocks=%s.blk" % of, "+type=%s.bin" % of], cwd="../computer", stdout=f, stderr=subprocess.STDOUT)
    return run


def png(name):
    try:
        from PIL import Image
    except ImportError:
        return
    dots = open(name + ".hex" if os.path.exists(name + ".hex") else name).read().split()
    if len(dots) == 640 * 480:
        im = Image.frombytes("RGB", (640, 480), bytes.fromhex("".join(dots)))
        im.save(name.replace(".hex.", "_") + ".png")


def judge(run, lines):
    """how many answers are wrong"""
    text, wrong = open("build/app_%s.txt" % run, encoding="latin1").read().replace("\r", ""), 0
    answers = re.split(r"(?:^|(?<=\n))(?:scheme)?> ", text)[1:]
    for i, (what, want) in enumerate(lines):
        got = answers[i].partition("\n")[2] if i < len(answers) else "(nothing)"
        if what not in ("y",) and not like(want, got):
            wrong += 1
            print("WRONG: %s: %s\n  expected %r\n  got      %r" % (run, what, want, got[:600]))
    if "<end;" not in text:
        wrong += 1
        print("WRONG: %s did not come to its end" % run)
    ticks = re.search(r"<end; *(\d+)", text)
    print("%s: %d answers, %d wrong%s" % (run, len(lines), wrong, ", %d million ticks" % (int(ticks[1]) // 1000000) if ticks else ""))
    for t in re.findall(r"\d+ ms \d+ steps", text):
        print("   " + t)
    return wrong


def main():
    names = sys.argv[1:] or list(GAMES) + ["pwm", "scheme"]
    if names == ["shows"]:
        names = list(SHOWS)
    runs = {}
    for name in names:                             # an app, or one run of a show: entris2
        for run, text in prepare(name.rstrip("0123456789")):
            if name in (run, run.rstrip("0123456789")):
                runs[run] = script(run, text)
    wrong = 0
    with concurrent.futures.ThreadPoolExecutor(SIDE) as pool:
        for job in concurrent.futures.as_completed([pool.submit(simulate, run) for run in runs]):
            run = job.result()
            wrong += judge(run, runs[run])
            for f in glob.glob("build/app_%s.hex.*" % run):
                png(f)
            sys.stdout.flush()
    print("the apps: %d wrong" % wrong)
    sys.exit(wrong > 0)


if __name__ == "__main__":
    main()
