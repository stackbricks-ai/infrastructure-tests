"""Lists the source files and headers that went into a kernel build, from the .cmd files of the build."""
import pathlib, re, sys
root = pathlib.Path(sys.argv[1]).resolve(); found = set()
for cmd in root.rglob(".*.o.cmd"):
    text = cmd.read_text(errors="replace")
    if "/scripts/" in str(cmd) or "/tools/" in str(cmd):
        continue  # programs for the build computer
    for word in re.findall(r"^source_\S+ := (\S+)$", text, re.M) + re.findall(r"^  (\S+\.[chS]) ?\\?$", text, re.M):
        p = pathlib.Path(word); p = p if p.is_absolute() else root / p
        try:
            found.add(str(p.resolve().relative_to(root)))
        except ValueError:
            pass  # a header of the compiler
print("\n".join(sorted(found)))
