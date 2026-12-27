"""Writes the corrected manifest: requests from the measured peak, two copies of the front page, health checks, spread and disruption budgets."""
import math, sys, yaml
peak = {l.split("\t")[0]: l.split("\t") for l in open(sys.argv[1]).read().splitlines()[1:-1]}
docs = [d for d in yaml.safe_load_all(open("before.yaml")) if d and d["metadata"]["name"] not in ("old-shop", "old-uploads", "old-db-copy", "old-job")]
pin = {"nginx:latest": "nginx:1.29-alpine", "redis:latest": "redis:8-alpine"}
for d in docs:
    if d["kind"] not in ("Deployment", "StatefulSet"): continue
    n = d["metadata"]["name"]; t = d["spec"]["template"]["spec"]; c = t["containers"][0]
    cpu = max(50, math.ceil(float(peak[n][3]) * 2 / 50) * 50); mem = max(64, math.ceil(float(peak[n][5]) * 2 / 64) * 64)
    c["resources"] = {"requests": {"cpu": f"{cpu}m", "memory": f"{mem}Mi"}, "limits": {"memory": f"{mem*2}Mi"}}
    c["image"] = pin.get(c["image"], c["image"])
    if n in ("web", "api"):
        port = c["ports"][0]["containerPort"]
        c["readinessProbe"] = {"httpGet": {"path": "/health", "port": port}, "periodSeconds": 2, "failureThreshold": 1}
        c["lifecycle"] = {"preStop": {"exec": {"command": ["sleep", "8"]}}}
        t["topologySpreadConstraints"] = [{"maxSkew": 1, "topologyKey": "kubernetes.io/hostname", "whenUnsatisfiable": "ScheduleAnyway", "labelSelector": {"matchLabels": {"app": n}}}]
        t["tolerations"] = [{"key": f"node.kubernetes.io/{k}", "operator": "Exists", "effect": "NoExecute", "tolerationSeconds": 20} for k in ("not-ready", "unreachable")]
        docs.append({"apiVersion": "policy/v1", "kind": "PodDisruptionBudget", "metadata": {"name": n}, "spec": {"minAvailable": 1, "selector": {"matchLabels": {"app": n}}}})
    if n == "web": d["spec"]["replicas"] = 2
yaml.safe_dump_all(docs, open("after.yaml", "w"), sort_keys=False)
