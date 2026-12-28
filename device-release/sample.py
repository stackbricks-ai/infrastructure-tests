"""Prints a random sample of kernel labels with the files from the kernel team's record, for a check by hand.

usage: sample.py findings.tsv kernel-files.txt vulns-folder
"""
import csv, json, pathlib, random, sys
random.seed(28)
rows = [r for r in csv.reader(open(sys.argv[1]), delimiter="\t") if r[0] == "linux"]
compiled = set(pathlib.Path(sys.argv[2]).read_text().split())
vulns = {p.stem: p for p in pathlib.Path(sys.argv[3]).glob("cve/published/*/CVE-*.json")}
for label, n in (("not compiled", 20), ("open", 10), ("open, no file named", 5)):
    for _, cve, severity, _ in random.sample([r for r in rows if r[3] == label], n):
        cna = json.load(open(vulns[cve]))["containers"]["cna"] if cve in vulns else {}
        files = sorted({f for a in cna.get("affected", []) for f in a.get("programFiles", [])})
        print(f"{label}\t{cve}\t{severity}\t{cna.get('title','no record')[:90]}\tfiles: {', '.join(files[:4])}\tin this kernel: {', '.join(f for f in files if f in compiled)[:120] or 'none'}")
