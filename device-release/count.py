"""Sorts the findings of a Grype scan of a Buildroot device image.

usage: count.py list.json scan.json kernel-files.txt vulns-folder findings.tsv

Every finding gets one label:
  build tool      the component is used to build the image and is not on the device
  patched         Buildroot's own notes say that it is resolved or does not apply ("in triage" does not count)
  not compiled    a kernel weakness in source files that this kernel does not contain
  open            everything else, so a person has to look at it
"""
import collections, json, pathlib, sys

sbom, scan = (json.load(open(p)) for p in sys.argv[1:3])
compiled = set(pathlib.Path(sys.argv[3]).read_text().split())
vulns = {p.stem: p for p in pathlib.Path(sys.argv[4]).glob("cve/published/*/CVE-*.json")}

parts = sbom.get("components", [])
on_device = {c["name"] for c in parts if not c["bom-ref"].startswith("host-")}
name = {c["bom-ref"]: c["name"] for c in parts}
notes = {(name.get(a["ref"], a["ref"]), v["id"]): v["analysis"]["state"]
         for v in sbom.get("vulnerabilities", []) for a in v.get("affects", [])}


def files(cve):
    """Source files that the kernel team names for this weakness, or None if it has no record."""
    if cve not in vulns:
        return None
    cna = json.load(open(vulns[cve]))["containers"]["cna"]
    return {f for a in cna.get("affected", []) for f in a.get("programFiles", [])} or None


rows = {}
for m in scan["matches"]:
    part, v = m["artifact"]["name"], m["vulnerability"]
    label = "open"
    if part not in on_device:
        label = "build tool"
    elif notes.get((part, v["id"]), "").startswith(("resolved", "not_affected", "false_positive")):
        label = "patched"
    elif part == "linux":
        f = files(v["id"])
        if f is not None and not f & compiled:
            label = "not compiled"
        elif f is None:
            label = "open, no file named"
    rows[(part, v["id"])] = (v["severity"], label)

with open(sys.argv[5], "w") as out:
    for (part, cve), (severity, label) in sorted(rows.items()):
        out.write(f"{part}\t{cve}\t{severity}\t{label}\n")

high = lambda s: s in ("High", "Critical")
kernel = {k: r for k, r in rows.items() if k[0] == "linux"}
apps = {k: r for k, r in rows.items() if k[0] in on_device and k[0] != "linux"}
print(json.dumps({
    "components_on_device": len(on_device), "build_tools_in_list": len({c["name"] for c in parts} - on_device),
    "findings": len(rows), "findings_in_build_tools": sum(r[1] == "build tool" for r in rows.values()),
    "apps": len(apps), "apps_patched": sum(r[1] == "patched" for r in apps.values()),
    "apps_open": sum(r[1] == "open" for r in apps.values()),
    "apps_open_high": sorted(f"{a} {b} {r[0]}" for (a, b), r in apps.items() if r[1] == "open" and high(r[0])),
    "kernel": len(kernel), "kernel_labels": dict(collections.Counter(r[1] for r in kernel.values())),
    "kernel_open_high": sum(r[1].startswith("open") and high(r[0]) for r in kernel.values()),
    "kernel_source_files_compiled": len(compiled),
    "per_component": dict(collections.Counter(a for a, _ in rows).most_common()),
}, indent=1))
