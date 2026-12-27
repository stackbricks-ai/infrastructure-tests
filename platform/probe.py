"""Sends 10 requests a second and writes one line each: time, 1 if it worked, seconds."""
import sys, threading, time, urllib.request
url, out, secs = sys.argv[1], open(sys.argv[2], "w", buffering=1), float(sys.argv[3])
lock = threading.Lock()
def one(t):
    a = time.time(); ok = 0
    try: ok = int(urllib.request.urlopen(url, timeout=2).status == 200)
    except Exception: pass
    with lock: out.write(f"{t:.1f}\t{ok}\t{time.time()-a:.3f}\n")
start = time.time(); n = 0
while time.time() - start < secs:
    threading.Thread(target=one, args=(time.time(),), daemon=True).start(); n += 1
    time.sleep(max(0, start + n * 0.1 - time.time()))
time.sleep(3)
