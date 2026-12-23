# report.py: the size and the speed of one timing build, from Gowin's reports.
#   python timing/report.py build/timing_<part>
import re
import sys

d = sys.argv[1]
t = open(d + "/log.txt", errors="replace").read()
if "ERROR" in t:
    print("\n".join(x for x in t.splitlines() if "ERROR" in x))
    sys.exit(1)
rpt = open(d + "/impl/pnr/part.rpt.txt", errors="replace").read()
tr = open(d + "/impl/pnr/part.tr", errors="replace").read()


def field(name):
    m = re.search(r"^\s*(?:--)?%s\s*\|\s*([^|]+?)\s*\|" % re.escape(name), rpt, re.M)
    return m.group(1) if m else "0"


print("%-22s %s, DSP %s" % (d.split("/")[-1], field("LUT,ALU,ROM16"), field("DSP")))
m = re.search(r"Max Frequency Summary\s*\n[^\n]*\n[^\n]*\n\s*1\s+\S+\s+(\S+)\s+(\S+)\s+(\d+)", tr)
print("%-22s asked %s, reached %s, %s levels of logic" % (("",) + m.groups()))
