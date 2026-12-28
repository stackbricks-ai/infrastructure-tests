"""summary.py <traffic file> <events file>: failed requests in each part of the move."""
import csv, sys
rows = [(float(r[0]), *r[1:]) for r in csv.reader(open(sys.argv[1]), delimiter="\t", quoting=csv.QUOTE_NONE)]
events = [(float(t), e) for t, e in (l.rstrip("\n").split("\t", 1) for l in open(sys.argv[2])) if e.startswith("part: ")]
print("part\tseconds\trequests\tfailed\tthrough old\tthrough new\tslowest 1 in 100, ms\tslowest, ms\tcustomers with a changed cart")
def line(name, a, b):
    x = [r for r in rows if a <= r[0] < b]
    if not x: return
    s = sorted(float(r[4]) for r in x); print(f"{name}\t{min(b, x[-1][0]) - max(a, x[0][0]):.0f}\t{len(x)}\t{sum(r[3] == '0' for r in x)}\t{sum(r[2] == 'old' for r in x)}\t{sum(r[2] == 'new' for r in x)}\t{s[int(len(s)*.99)]*1000:.0f}\t{s[-1]*1000:.0f}\t{len({r[5].split(' at ')[0] for r in x if 'cart changed' in r[5]})}")
for i, (t, e) in enumerate(events): line(e[6:], t, events[i+1][0] if i + 1 < len(events) else 9e12)
line("all", 0, 9e12)
bad = [r for r in rows if r[3] == "0"]
if bad: print("\nfailed requests"); [print(f"{r[0]:.2f}\t" + "\t".join(r[1:])) for r in bad[:200]]
