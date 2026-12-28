"""ready-check.py <new version> <result file> [folders with the company's own files ...]
Looks for things that would stop or break an upgrade by one version. It only reads and changes nothing.
One line per finding: STOP (correct it first), LOOK (a person has to decide) or ok. Ends with 1 if a line says STOP.
Needs kubectl, docker and Python 3 with PyYAML. OWN names the spaces with the company's own programs, separated by commas."""
import base64, glob, gzip, json, os, re, subprocess, sys
from collections import defaultdict
import yaml
NEW, OUT, FOLDERS = sys.argv[1], sys.argv[2], sys.argv[3:]; HERE = os.path.dirname(os.path.abspath(__file__)); OWN = set(os.environ.get("OWN", "").split(","))
minor = lambda v: tuple(int(x) for x in re.search(r"(\d+)\.(\d+)", v).groups()); N = ".".join(map(str, minor(NEW)))
rows = []
def say(level, group, where, what, do=""): rows.append((level, group, where, what, do))
def run(*a): return subprocess.run(a, capture_output=True, text=True)
def kubectl(*a):
    r = run("kubectl", *a)
    if r.returncode: sys.exit(f"the check could not read the cluster: kubectl {' '.join(a)[:80]}: {r.stderr[:300]}")   # never looks like a clean result
    return r.stdout
def table(name): return [l.rstrip("\n").split("\t") for l in open(f"{HERE}/{name}") if l.strip() and l[0] != "#"]
def name(o): m = o["metadata"]; return f"{o['kind']} {m.get('namespace', '')}{'/' if m.get('namespace') else ''}{m['name']}"
def short(names, n=4): names = sorted(set(names)); return ", ".join(names[:n]) + (f" and {len(names)-n} more" if len(names) > n else "")

# --- read everything once ---
metrics = kubectl("get", "--raw", "/metrics")   # first, because reading the rest counts as use
kinds = [k for k in kubectl("api-resources", "--verbs=list", "-o", "name").split() if k.split(".")[0] not in ("events", "endpoints", "componentstatuses")]
objects = json.loads(kubectl("get", ",".join(kinds), "-A", "-o", "json", "--show-managed-fields"))["items"]
by = defaultdict(list)
for o in objects: by[o["kind"]].append(o)
server = json.loads(kubectl("version", "-o", "json"))["serverVersion"]["gitVersion"]
pods = [p for p in by["Pod"] if p["status"].get("phase") in ("Running", "Pending")]
owner = lambda p: (p["metadata"].get("ownerReferences") or [{}])[0].get("kind")
def space(o): return o["metadata"].get("namespace", "")

# --- 1. interfaces and settings ---
G = "interfaces and settings"
step = minor(NEW)[1] - minor(server)[1]
say("ok" if step == 1 else "STOP", G, "cluster", f"{server} to {NEW} is {step} version{'s' * (step != 1)}", "" if step == 1 else "go one version at a time")
offered = {tuple(l) for l in table(f"target/served-{NEW}-default.txt")}; switched = {tuple(l) for l in table(f"target/served-{NEW}-all.txt")}
crd = {}
for c in by["CustomResourceDefinition"]:
    for v in c["spec"]["versions"]: crd[(f"{c['spec']['group']}/{v['name']}", c["spec"]["names"]["kind"])] = (v["served"], v.get("deprecated", False))
used = defaultdict(set)   # (interface, kind): who
for o in objects:
    for f in o["metadata"].get("managedFields", []): used[(f["apiVersion"], o["kind"])].add(name(o))
for s in by["Secret"]:   # what Helm would compare with at the next update
    if s.get("type") == "helm.sh/release.v1" and s["metadata"]["labels"].get("status") == "deployed":
        rel = json.loads(gzip.decompress(base64.b64decode(base64.b64decode(s["data"]["release"]))))
        for d in yaml.safe_load_all(rel["manifest"]):
            if d: used[(d["apiVersion"], d["kind"])].add(f"Helm release {rel['name']}")
for folder in FOLDERS:
    for f in glob.glob(f"{folder}/*.y*ml"):
        for d in yaml.safe_load_all(open(f)):
            if d: used[(d["apiVersion"], d["kind"])].add(f"file {os.path.basename(f)}")
leaving = {(m["group"] + "/" + m["version"]): (m["resource"], m["removed_release"]) for l in metrics.splitlines() if l.startswith("apiserver_requested_deprecated_apis{") and l.endswith(" 1") for m in [dict(re.findall(r'(\w+)="([^"]*)"', l))] if m["removed_release"]}
clean = 0
for (api, kind), who in sorted(used.items()):
    gone = leaving.get(api, ("", ""))[1]
    if (api, kind) in crd:
        served, old = crd[(api, kind)]
        if not served: say("STOP", G, short(who), f"{kind} in {api} is not offered by the installed add-on")
        elif old: say("LOOK", G, short(who), f"{kind} in {api} is marked as outdated by the add-on", "write it in the newer version")
        else: clean += 1
    elif (api, kind) in offered and not gone: clean += 1
    elif (api, kind) in offered | switched: say("STOP" if gone and minor(gone) <= minor(NEW) else "LOOK", G, short(who), f"{kind} in {api} is a test version{', gone in ' + gone if gone else ''}", "write it in the finished version")
    else: say("STOP", G, short(who), f"{kind} in {api} does not exist in {N}", "write it in the current version")
say("ok", G, "all objects, Helm releases and files", f"{clean} other interfaces in use are offered by {N}")
for api, (res, gone) in leaving.items():
    if not any(a == api for a, _ in used): say("LOOK", G, "a program", f"asked for {res} in {api} since the control plane started; gone in {gone}", "find out who asks")
for o in objects:   # fields that go away
    spec = o.get("spec", {}) if o["kind"] in ("Deployment", "StatefulSet", "DaemonSet", "Job", "CronJob") or (o["kind"] == "Pod" and not owner(o)) else {}
    if o["kind"] == "CronJob": spec = spec["jobTemplate"]["spec"]
    for v in (spec.get("template", {}).get("spec", spec) or {}).get("volumes") or []:
        if "gitRepo" in v and not (o["metadata"].get("ownerReferences")): say("STOP", G, name(o), "uses a gitRepo volume, which 1.36 no longer mounts", "fetch the files with a program that runs before the start")
for o in by["Service"]:
    if o["spec"].get("externalIPs"): say("LOOK", G, name(o), "uses externalIPs, outdated since 1.36", "use a load balancer or a gateway")
for old, new, since, src in table("renamed.tsv"):
    hits = [name(o) for o in by["ConfigMap"] + by["PrometheusRule"] for t in [json.dumps(o.get("data") or o.get("spec") or "")] if old in t and new not in t]
    if hits and minor(since) <= minor(NEW): say("STOP", G, short(hits), f"watches {old}, which is called {new} since {since}, so the alarm would stay silent", "watch both names")
# switches: ask the new version itself whether it accepts them
gates, flags = defaultdict(set), defaultdict(set)
for p in pods:
    c = p["metadata"].get("labels", {}).get("component")
    if space(p) == "kube-system" and c in ("kube-apiserver", "kube-controller-manager", "kube-scheduler"):
        for a in p["spec"]["containers"][0]["command"][1:]:
            f, _, v = a.partition("="); flags[c].add(f)
            if f == "--feature-gates": [gates[g].add(c) for g in v.split(",") if g]
for cm, key, label in (("kubelet-config", "kubelet", "settings for new machines"), ("kube-proxy", "config.conf", "kube-proxy")):
    for o in by["ConfigMap"]:
        if o["metadata"]["name"] == cm and space(o) == "kube-system": [gates[f"{k}={str(v).lower()}"].add(label) for k, v in (yaml.safe_load(o["data"][key]).get("featureGates") or {}).items()]
for n in by["Node"]:
    m = n["metadata"]["name"]; k = json.loads(kubectl("get", "--raw", f"/api/v1/nodes/{m}/proxy/configz"))["kubeletconfig"]
    [gates[f"{g}={str(v).lower()}"].add(f"kubelet on {m}") for g, v in (k.get("featureGates") or {}).items()]
for o in by["ConfigMap"]:   # what the upgrade will write
    if o["metadata"]["name"] == "kubeadm-config":
        for part in ("apiServer", "controllerManager", "scheduler"):
            a = (yaml.safe_load(o["data"]["ClusterConfiguration"]).get(part) or {}).get("extraArgs") or []
            for x in (a if isinstance(a, list) else [{"name": k, "value": v} for k, v in a.items()]):
                if x["name"] == "feature-gates": [gates[g].add(f"kubeadm-config ({part})") for g in x["value"].split(",") if g]
image = lambda c: f"registry.k8s.io/{c}:{NEW}"
for g, where in sorted(gates.items()):
    r = run("docker", "run", "--rm", image("kube-apiserver"), "kube-apiserver", f"--feature-gates={g}"); bad = re.search(r"(unrecognized feature gate|cannot set feature gate)[^\n]*", r.stdout + r.stderr)
    if r.returncode == 125: sys.exit(f"the check could not start the new version: {r.stderr[:300]}")
    say("STOP" if bad else "ok", G, short(where, 12), f"switch {g}" + (f" is refused by {NEW}: {bad.group(0).strip().rstrip(chr(34))}" if bad else f" is accepted by {NEW}"), "remove it; the program would not start" if bad else "")
for c, fs in flags.items():
    r = run("docker", "run", "--rm", image(c), c, "--help"); known = set(re.findall(r"--[a-z0-9-]+", r.stdout + r.stderr))
    if len(known) < 20: sys.exit(f"the check could not read the options of {c} {NEW}: {r.stderr[:300]}")
    for f in sorted(fs - known): say("STOP", G, c, f"option {f} does not exist in {N}", "remove it")
    if fs <= known: say("ok", G, c, f"all {len(fs)} options exist in {N}")

# --- 2. add-ons ---
G = "add-ons"; seen = defaultdict(set)
for p in pods:
    if space(p) not in OWN:
        for c in p["spec"]["containers"]: seen[c["image"]].add(space(p))
for img, where in sorted(seen.items()):
    full = img if "." in img.split("/")[0] else "docker.io/" + img; tag = re.search(r":[^@]*?v?(\d+\.\d+)", full); have = tag.group(1) if tag else "?"; label = full.split("@")[0]
    rules = [r for r in table("addons.tsv") if full.startswith(r[0])]; hit = next((r for r in rules if r[1] in ("*", have)), None)
    if not hit: say("LOOK", G, label, "no rule for this version in addons.tsv", "read its documentation and add a line")
    elif hit[2] == "-": say("ok", G, label, hit[4])
    elif minor(hit[2]) <= minor(NEW) and (hit[3] == "-" or minor(NEW) <= minor(hit[3])): say("ok", G, label, f"lists {hit[2]} to {hit[3] if hit[3] != '-' else 'no last version'} ({hit[4]})")
    else: say("STOP", G, label, f"lists {hit[2]} to {hit[3]}, not {N} ({hit[4]})", "update it first: " + ", ".join(f"{r[1]} lists {r[2]} to {r[3]}" for r in rules if r[3] != "-" and minor(r[2]) <= minor(server) and minor(r[3]) >= minor(NEW)) + " and so fits before and after")
for n in by["Node"]:
    r = n["status"]["nodeInfo"]["containerRuntimeVersion"]; old = r.startswith("containerd://1.")
    say("LOOK" if old else "ok", G, n["metadata"]["name"], r + (", support for 1.x ends with Kubernetes 1.37" if old else ""))

# --- 3. emptying a machine ---
G = "emptying a machine"
def fits(sel, labels): return all(labels.get(k) == v for k, v in (sel.get("matchLabels") or {}).items()) and all((labels.get(e["key"]) in e.get("values", [])) if e["operator"] == "In" else e["operator"] != "Exists" or e["key"] in labels for e in sel.get("matchExpressions") or [])
def cpu(q): q = str(q); return float(q[:-1]) if q.endswith("m") else float(q) * 1000
def mem(q):
    m = re.match(r"([\d.]+)([A-Za-z]*)", str(q)); return float(m[1]) * {"": 1, "k": 1e3, "M": 1e6, "G": 1e9, "Ki": 2**10, "Mi": 2**20, "Gi": 2**30, "m": 1e-3}[m[2]]
def asks(p):
    each = [((c.get("resources") or {}).get("requests") or {}) for c in p["spec"]["containers"] + [i for i in p["spec"].get("initContainers") or [] if i.get("restartPolicy") == "Always"]]
    return sum(cpu(r.get("cpu", 0)) for r in each), sum(mem(r.get("memory", 0)) for r in each)
budgets = by["PodDisruptionBudget"]
for b in budgets:
    s = b["status"]
    if s.get("expectedPods") and not s.get("disruptionsAllowed"): say("STOP", G, name(b), f"allows no copy to stop ({s['currentHealthy']} running, {s['desiredHealthy']} required), so emptying its machine waits forever", "run one more copy, or allow one to stop")
for p in pods:
    if not owner(p): say("STOP", G, name(p) + " on " + p["spec"].get("nodeName", "?"), "was started by hand, so nothing starts it on another machine", "make it a deployment")
for w in by["Deployment"] + by["StatefulSet"]:
    l = w["spec"]["template"]["metadata"].get("labels") or {}; r = w["spec"].get("replicas", 1)
    if r > 1 and not any(space(b) == space(w) and fits(b["spec"].get("selector") or {}, l) for b in budgets): say("STOP", G, name(w), f"has {r} copies, but nothing keeps them from being stopped together", "allow one to stop at a time (PodDisruptionBudget)")
single = [name(w) for w in by["Deployment"] + by["StatefulSet"] if w["spec"].get("replicas", 1) == 1]
if single: say("LOOK", G, short(single, 12), "one copy only, so it is away for a moment while its machine is emptied", "accept it, or run two copies")
slices = defaultdict(int)
for e in by["EndpointSlice"]: slices[(space(e), e["metadata"].get("labels", {}).get("kubernetes.io/service-name"))] += sum(1 for x in e.get("endpoints") or [] if x.get("conditions", {}).get("ready", True))
for h in by["ValidatingWebhookConfiguration"] + by["MutatingWebhookConfiguration"]:
    for x in h.get("webhooks") or []:
        s = x["clientConfig"].get("service")
        if s and x.get("failurePolicy", "Fail") == "Fail" and not slices[(s["namespace"], s["name"])]:
            what = short(sorted({r for rule in x.get("rules") or [] for r in rule["resources"]})); say("STOP", G, name(h), f"asks {s['namespace']}/{s['name']}, which does not run, and refuses {what} without an answer, so they cannot start on another machine", "remove the rule, or bring the program back")
disks = {}
for v in by["PersistentVolume"]:
    t = json.dumps(v["spec"].get("nodeAffinity") or ""); c = v["spec"].get("claimRef")
    if "hostname" in t and c: disks[(c["namespace"], c["name"])] = v
stuck = [p for p in pods if any((space(p), (v.get("persistentVolumeClaim") or {}).get("claimName")) in disks for v in p["spec"].get("volumes") or [])]
for p in stuck: say("LOOK", G, name(p) + " on " + p["spec"]["nodeName"], "keeps its data on the disk of this machine, so it stays away until the machine is back", "plan a break, or move the data to a disk that can move")
free = {}
for n in by["Node"]:
    m = n["metadata"]["name"]; here = [asks(p) for p in pods if p["spec"].get("nodeName") == m]; a = n["status"]["allocatable"]
    if not any(t["effect"] != "PreferNoSchedule" for t in n["spec"].get("taints") or []): free[m] = [cpu(a["cpu"]) - sum(x[0] for x in here), mem(a["memory"]) - sum(x[1] for x in here)]
for m in sorted(free):
    rest = {k: list(v) for k, v in free.items() if k != m}; left = []
    for p in sorted([p for p in pods if p["spec"].get("nodeName") == m and owner(p) not in ("DaemonSet", "Node") and p not in stuck], key=asks, reverse=True):
        c, r = asks(p); to = next((k for k, v in rest.items() if v[0] >= c and v[1] >= r), None)
        if to: rest[to][0] -= c; rest[to][1] -= r
        else: left.append(f"{space(p)}/{p['metadata']['name']} ({c:.0f}m)")
    if left: say("STOP", G, m, f"when it is emptied, the others have no room for {short(left)}", "reserve less, or add a machine for the time of the upgrade")
    else: say("ok", G, m, f"its programs fit on the other machines, by what they reserve")

order = {"STOP": 0, "LOOK": 1, "ok": 2}; rows.sort(key=lambda r: (order[r[0]], ["interfaces and settings", "add-ons", "emptying a machine"].index(r[1])))
with open(OUT, "w") as f: f.writelines("\t".join(str(x).replace("\t", " ") for x in r) + "\n" for r in rows)
for r in rows: print(f"{r[0]:4}  [{r[1]}] {r[2]}: {r[3]}" + (f" -> {r[4]}" if r[4] else ""))
count = {k: sum(r[0] == k for r in rows) for k in order}; print(f"\n{count['STOP']} to correct first, {count['LOOK']} to decide, {count['ok']} in order"); sys.exit(1 if count["STOP"] else 0)
