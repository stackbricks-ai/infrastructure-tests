"""away.py <file of watch.py> <events file>: for each part, how many requests failed and how long each break lasted (first failure to next answer)."""
import csv, sys
rows = [(float(r[0]), r[1] == "1") for r in csv.reader(open(sys.argv[1]), delimiter="\t")]
events = [(float(t), e[6:]) for t, e in (l.rstrip("\n").split("\t", 1) for l in open(sys.argv[2])) if e.startswith("part: ")]
print("part\trequests\tnot answered\tbreaks, seconds each")
for i, (a, name) in enumerate(events):
    b = events[i + 1][0] if i + 1 < len(events) else 9e12; x = [r for r in rows if a <= r[0] < b]; breaks, start = [], None
    for t, ok in x:
        if not ok and start is None: start = t
        if ok and start is not None: breaks.append(f"{t - start:.1f}"); start = None
    if start is not None: breaks.append(f"{x[-1][0] - start:.1f} and still away at the end of this part")
    if x: print(f"{name}\t{len(x)}\t{sum(not ok for _, ok in x)}\t{', '.join(breaks) or '-'}")
