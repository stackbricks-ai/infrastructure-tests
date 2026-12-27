"""Peak and requested processor and memory per application, from the samples in top.txt."""
import collections, json, subprocess, sys, math
def cpu(x): return float(x[:-1]) if x.endswith("m") else float(x) * 1000
def mem(x):
    for u, f in (("Gi", 1024), ("Mi", 1), ("Ki", 1 / 1024)):
        if x.endswith(u): return float(x[:-2]) * f
pods = json.load(open(sys.argv[1]))["items"]; app = {}; req = collections.OrderedDict(); n = collections.Counter()
for p in pods:
    a = p["metadata"].get("labels", {}).get("app")
    if not a: continue
    app[p["metadata"]["name"]] = a; r = p["spec"]["containers"][0]["resources"]["requests"]; req[a] = (cpu(r["cpu"]), mem(r["memory"])); n[a] += 1
peak = collections.defaultdict(lambda: [0, 0])
for l in open(sys.argv[2]):
    f = l.split()
    if f and f[0] in app: a = peak[app[f[0]]]; a[0] = max(a[0], cpu(f[1])); a[1] = max(a[1], mem(f[2]))
tot = [0, 0]
print("app\tcopies\tcpu_requested_m\tcpu_peak_m\tmem_requested_Mi\tmem_peak_Mi")
for a, (c, m) in req.items():
    print(a, n[a], int(c), int(peak[a][0]), int(m), int(peak[a][1]), sep="\t"); tot[0] += c * n[a]; tot[1] += peak[a][0] * n[a]
print(f"total\t{sum(n.values())}\t{int(tot[0])}\t{int(tot[1])}")
