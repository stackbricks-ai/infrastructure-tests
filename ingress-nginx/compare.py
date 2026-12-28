"""compare.py <before> <after> [accepted differences]: prints what changed. Ends with 1 if a difference is not on the accepted list."""
import csv, sys
read = lambda f: {(r[0], r[1]): r[2] for r in csv.reader(open(f), delimiter="\t", quoting=csv.QUOTE_NONE)}
a, b = read(sys.argv[1]), read(sys.argv[2]); ok = read(sys.argv[3]) if len(sys.argv) > 3 else {}
changed = [k for k in a if a[k] != b.get(k)]; new = [k for k in changed if k not in ok]
print(f"{len(a)} questions, {len(a)-len(changed)} same, {len(changed)} different" + (f", {len(changed)-len(new)} of them accepted" if ok else ""))
for k in changed: print(f"\n[{k[0]}] {k[1]}\n  before: {a[k]}\n  after:  {b.get(k)}" + (f"\n  accepted: {ok[k]}" if k in ok else ""))
sys.exit(1 if new else 0)
