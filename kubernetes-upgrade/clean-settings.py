"""clean-settings.py <key>: reads one of the cluster's stored settings and prints it without old switches and test versions of interfaces."""
import json, sys, yaml
o, key = json.load(sys.stdin), sys.argv[1]; c = yaml.safe_load(o["data"][key]); c.pop("featureGates", None)
for part in ("apiServer", "controllerManager", "scheduler"):
    a = (c.get(part) or {}).get("extraArgs")
    if isinstance(a, list): c[part]["extraArgs"] = [x if x["name"] != "runtime-config" else {**x, "value": ""} for x in a if x["name"] != "feature-gates"]
o["data"][key] = yaml.safe_dump(c); o["metadata"] = {k: o["metadata"][k] for k in ("name", "namespace", "labels") if k in o["metadata"]}; print(json.dumps(o))
