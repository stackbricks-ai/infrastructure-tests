"""watch.py orders|control-plane <address> <file> <stop file>: asks twice a second (the control plane four times) until the stop file exists.
One line per request: time, 1 if it was answered, seconds, detail. For orders, the end compares what was confirmed with what is on the disk."""
import http.client, os, ssl, sys, time
WHAT, ADDRESS, OUT, STOP = sys.argv[1:5]; PAUSE = 0.5 if WHAT == "orders" else 0.25; confirmed = []
def ask(method, path, body=None, timeout=2):
    if WHAT == "orders": c = http.client.HTTPConnection(ADDRESS, 80, timeout=timeout)
    else: c = http.client.HTTPSConnection(ADDRESS, timeout=timeout, context=ssl._create_unverified_context())   # only asks whether it is there
    try: c.request(method, path, body); r = c.getresponse(); d = r.read(); return r.status, d
    finally: c.close()
with open(OUT, "w", buffering=1) as out:
    n = 0
    while not os.path.exists(STOP):
        t = time.time(); n += 1
        try:
            s, _ = ask("POST", "/", str(n).encode()) if WHAT == "orders" else ask("GET", "/readyz"); ok = s == 200; d = f"status {s}"
            if ok and WHAT == "orders": confirmed.append(n)
        except Exception as e: ok, d = False, type(e).__name__
        out.write(f"{t:.2f}\t{int(ok)}\t{time.time()-t:.3f}\t{d}\n"); time.sleep(max(0, t + PAUSE - time.time()))
if WHAT == "orders":
    kept = [int(x) for x in ask("GET", "/", timeout=20)[1].split()]; print(f"orders confirmed\t{len(confirmed)}\norders confirmed but not on the disk\t{len(set(confirmed) - set(kept))}\norders on the disk twice\t{len(kept) - len(set(kept))}")
