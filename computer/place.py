# place.py: the bitstream with Gowin, in an area of the chip that makes it fast (computer.md, "The speed").
#   python place.py board <GW_SH> <name> <sources>    with the area in area.txt; about 15 minutes, 2.2 GB of memory
#   python place.py tries <GW_SH> <name> <sources>    with that one and five others below, side by side. The first that is
#                                               fast enough goes into area.txt, and the others are stopped. About 30 minutes, 13 GB
# After 40 minutes every run is stopped.
# The DDR3 controller is Gowin's, from the folder ipcore beside gw_sh (../ddr3/ddr3.md).
# The result: build/<name>.fs, only if it reaches the board's 50 MHz. Each try has a folder build/<name>_try<n>. The program
# in the boot RAM is the one in build/<name>.vh (version.py).
import ctypes, os, re, shutil, stat, subprocess, sys, time

MHZ = {"clk": 50.0, "d_clk": 100.0, "clk400": 400.0,    # the board's clock, the DDR3 controller's, the DDR3's
       "eth": 50.0,                                     # the Ethernet module's REF_CLK (../net/eth.v)
       "snd": 12.3,                                     # the sound's (../audio/pll.v)
       "pix": 74.2}                                     # the fastest pixel clock (../display/clocks.v). 5 times it goes only into the serializers: no line in the report
ROWS, COLS = 108, 182                   # the last ones of the chip
# the area that is free: rows from to, columns from to; the time asked for, in ns; and for the DDR3 controller, whose
# pins are at the left edge, the columns up to this one, in all rows. (A region
# for one unit alone is not possible: Gowin's GROUP takes 46 GB of memory for the blitter, and more than 4 GB for 1,000 registers of it)
OTHERS = ["2 108 45 165 18.5 44", "2 108 45 165 18.6 44", "2 108 45 170 18.5 44", "2 108 45 168 18.5 44", "2 108 45 162 18.5 44", "2 108 45 170 18.7 44",
          "2 108 45 160 18.6 44", "2 108 45 155 18.5 44", "2 108 45 155 18.6 44", "2 108 45 160 18.5 44",
          "2 108 45 150 18.5 44", "2 108 45 145 18.5 44", "2 108 45 150 18.7 44", "10 108 45 150 18.5 44", "2 108 45 145 18.4 44", "2 108 45 140 18.7 44", "2 108 45 140 18.6 44", "2 108 45 140 18.5 44"]

what, gw_sh, name, sources = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
result = "build/%s.fs" % name
here = os.path.dirname(os.path.abspath(__file__)).replace("\\", "/")
build = here + "/build"
cores = os.path.dirname(os.path.dirname(os.path.abspath(shutil.which(gw_sh) or sys.exit("no " + gw_sh)))).replace("\\", "/") + "/ipcore"
best = " ".join(open(here + "/area.txt").read().split("#")[0].split())
areas = [best] + ([a for a in OTHERS if a != best][:5] if what == "tries" else [])


def move(a, b):
    """a gets the name b. Gowin's files are read-only, and Windows does not replace such a one"""
    if os.path.exists(b):
        os.chmod(b, stat.S_IWRITE)
    os.replace(a, b)


if os.path.exists(here + "/" + result):
    move(here + "/" + result, build + "/%s_old.fs" % name)


def start(n, area):
    """begins try n, in a folder of its own"""
    d = "%s/%s_try%d" % (build, name, n)
    os.makedirs(d, exist_ok=True)
    for f in ("flo64.fs", "flo64.tr"):                     # nothing of an older try may count
        if os.path.exists(d + "/impl/pnr/" + f):
            move(d + "/impl/pnr/" + f, d + "/impl/pnr/old_" + f)
    r0, r1, c0, c1, ns, left = area.split()
    r0, r1, c0, c1 = int(r0), int(r1), int(c0), int(c1)
    with open(d + "/top.cst", "w") as f:
        f.write(open(here + "/top.cst", encoding="utf8").read() + "\n")
        f.write(open(here + "/../ddr3/ddr3.cst", encoding="utf8").read().replace("MEM/", "computer/mem/") + "\n")
        x = int(left) + 1
        for a, b, c, e in ((2, r0 - 1, x, COLS), (r1 + 1, ROWS, x, COLS), (r0, r1, x, c0 - 1), (r0, r1, max(c1 + 1, x), COLS)):
            if a <= b and c <= e:
                f.write("LOC_RESERVE R[%d:%d]C[%d:%d];\n" % (a, b, c, e))
    with open(d + "/top.sdc", "w") as f:
        f.write("create_clock -name clk -period %.3f [get_ports {clk}]\n" % float(ns))
        f.write("report_timing -setup -max_paths 200 -max_common_paths 1\n")
        f.write("create_clock -name fast -period 2.69 [get_pins {computer/video/clocks/pll/CLKOUT0}]\n")
        f.write("create_clock -name pix -period 13.45 [get_pins {computer/video/clocks/fifth/CLKOUT}]\n")
        f.write("create_clock -name snd -period 81.3 [get_pins {computer/snd_clock/pll/CLKOUT0}]\n")
        f.write("create_clock -name eth -period 20 [get_ports {eth_ref_clk}]\n")
        # the LAN8720's pins (../net/net.md): its data is there 10 ns after REF_CLK and stays 1.5 ns; it wants ours 7 ns before and 2.5 ns after
        for way, pins, most, least in (("input", "eth_crs_dv eth_rxd[0] eth_rxd[1]", "10", "1.5"), ("output", "eth_tx_en eth_txd[0] eth_txd[1]", "7", "-2.5")):
            f.write("set_%s_delay -clock eth -max %s [get_ports {%s}]\n" % (way, most, pins))
            f.write("set_%s_delay -clock eth -min %s -add_delay [get_ports {%s}]\n" % (way, least, pins))
        f.write(open(here + "/../ddr3/top.sdc").read().split("[get_ports {clk}]\n")[1].replace("mem/", "computer/mem/").rstrip() + " -group [get_clocks {fast pix}] -group [get_clocks {snd}] -group [get_clocks {eth}]\n")
        f.write("report_timing -setup -from_clock [get_clocks {d_clk}] -to_clock [get_clocks {d_clk}] -max_paths 10 -max_common_paths 1\n")
    shutil.copy(build + "/%s.vh" % name, d + "/version.vh")
    return subprocess.Popen([gw_sh, here + "/build.tcl", d + "/top.cst", d + "/top.sdc", here + "/../cpu;" + d + ";%s/../ddr3/ip;%s/DDR3/data/ddr3_1_4code_hs" % (here, cores)]
                            + [here + "/" + s for s in sources]
                            + [cores + "/PLL_ADV/data/PLL/pll_init.v", cores + "/DDR3/data/ddr3_1_4code_hs/ddr3_1_4code_hs.v",
                               cores + "/DDR3/data/ddr3_1_4code_hs/DDR3_TOP.v"],
                            cwd=d, stdout=open(d + "/log.txt", "w"), stderr=subprocess.STDOUT)


def speed(n):
    """the frequency that clk reaches; 0 if another clock or a hold time fails"""
    d = "%s/%s_try%d" % (build, name, n)
    if not os.path.exists(d + "/impl/pnr/flo64.fs") or not os.path.exists(d + "/impl/pnr/flo64.tr"):
        return 0.0
    if "(PA1019)" in open(d + "/log.txt", errors="replace").read():      # only a warning for Gowin, but such a PLL may never lock
        print("try%d: a PLL outside its range, PA1019 in log.txt" % n)
        return 0.0
    t = open(d + "/impl/pnr/flo64.tr", errors="replace").read()
    table = t.split("Max Frequency Summary")[-1].split("Total Negative")[0]
    f = {c: float(x) for c, x in re.findall(r"^\s*\d+\s+(\S+)\s+\S+\s+([\d.]+)\(MHz\)", table, re.M)}
    held = re.search(r"Hold Violated Endpoints>:(\d+)", t)
    if set(f) != set(MHZ) or not held or held.group(1) != "0" or any(f[c] < MHZ[c] for c in f if c != "clk"):
        print("try%d: %s, hold %s" % (n, f, held and held.group(1)))
        return 0.0
    return f["clk"]


class Memory(ctypes.Structure):
    _fields_ = [("cb", ctypes.c_uint32), ("faults", ctypes.c_uint32)] + [(x, ctypes.c_size_t) for x in ("peak", "now", "a", "b", "c", "d", "private", "most")]


def memory(r):
    """what a run takes, in GB"""
    m = Memory()
    m.cb = ctypes.sizeof(m)
    ok = ctypes.windll.psapi.GetProcessMemoryInfo(ctypes.c_void_p(int(r._handle)), ctypes.byref(m), m.cb)
    return m.private / 2**30 if ok else 0.0


LIMIT = 4.0                             # GB for one run; 2.2 are normal
LONGEST = 40 * 60                       # seconds: a run that takes longer cannot route its area
runs = [start(n, a) for n, a in enumerate(areas)]
stopped, most, speeds, begin = {}, 0.0, {}, time.time()


def stop(n, why):
    runs[n].kill()
    runs[n].wait()
    stopped[n] = why
    print("try%d: stopped, %s" % (n, why), flush=True)


while any(r.poll() is None for r in runs):
    for n, r in enumerate(runs):
        if r.poll() is None:
            most = max(most, memory(r))
            if memory(r) > LIMIT:
                stop(n, "more than %.0f GB of memory" % LIMIT)
            elif time.time() - begin > LONGEST:
                stop(n, "more than %d minutes" % (LONGEST // 60))
            elif max(speeds.values(), default=0.0) >= MHZ["clk"]:
                stop(n, "another one is fast enough")
        elif n not in speeds:
            speeds[n] = 0.0 if n in stopped else speed(n)
    time.sleep(1)
print("the largest run took %.1f GB" % most)
speeds = [speeds[n] if n in speeds else 0.0 if n in stopped else speed(n) for n in range(len(areas))]
for n, a in enumerate(areas):
    print("try%d  %-24s %s" % (n, a, "%.1f MHz" % speeds[n] if speeds[n] else "stopped: " + stopped[n] if n in stopped else "FAILED: " + ("; ".join(
        [x.strip()[:150] for x in open("%s/%s_try%d/log.txt" % (build, name, n), errors="replace") if "ERROR" in x][:2]) or ("a clock, above" if os.path.exists("%s/%s_try%d/impl/pnr/flo64.tr" % (build, name, n)) else
                                                 "Gowin gave up, most often as it cannot route so small an area"))))
n = speeds.index(max(speeds))
if speeds[n] < MHZ["clk"]:
    sys.exit("TOO SLOW: %.0f MHz are needed. No bitstream; try: make tries" % MHZ["clk"])
shutil.copy("%s/%s_try%d/impl/pnr/flo64.fs" % (build, name, n), here + "/" + result)
if areas[n] != best:
    open(here + "/area.txt", "w").write(areas[n] + "    # place.py: rows, columns, ns, left; reached %.1f MHz\n" % speeds[n])
print("%s: %.1f MHz" % (result, speeds[n]))
