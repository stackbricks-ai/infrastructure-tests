"""traffic.py <domain> <old address> <file> <stop file>: visitors and customers of the shop, until the stop file exists.
Ten new visitors a second, each on a new connection and with a mix of pages. Thirty customers keep one connection and one cart, and come back every three seconds.
One line per request: time, kind, old or new gateway, 1 if the answer was right, seconds, detail."""
import base64, json, os, random, select, sys, threading, time
import web
D, OLD, OUT, STOP = sys.argv[1:5]; RATE = float(os.environ.get("RATE", "10")); CUSTOMERS = int(os.environ.get("CUSTOMERS", "30"))
out, lock = open(OUT, "w", buffering=1), threading.Lock(); S = {"shop.test": "shop", "shop-copy.test": "shop-copy"}[D]
def note(t, kind, ip, ok, detail=""):
    with lock: out.write(f"{t:.2f}\t{kind}\t{'old' if ip == OLD else 'new' if ip else '-'}\t{int(ok)}\t{time.time()-t:.3f}\t{detail}\n")
login = {"Authorization": "Basic " + base64.b64encode(b"owner:demo-owner").decode()}
def body(d): return json.loads(d)
KINDS = [  # kind, scheme, method, path, body, headers, is the answer right?
 ("home", "https", "GET", "/", None, {}, lambda r, d: r.status == 200 and body(d)["shop"] == S),
 ("catalog", "https", "GET", "/catalog?page=3", None, {}, lambda r, d: r.status == 200 and body(d)["path"] == "/catalog?page=3"),
 ("rewrite", "https", "GET", "/api/v1/orders/7", None, {}, lambda r, d: r.status == 200 and body(d)["path"] == "/orders/7"),
 ("upload", "https", "POST", "/upload", b"x" * 100_000, {}, lambda r, d: r.status == 200 and body(d)["bytes"] == 100_000),
 ("signed in", "https", "GET", "/admin", None, login, lambda r, d: r.status == 200),
 ("not signed in", "https", "GET", "/admin", None, {}, lambda r, d: r.status == 401),
 ("old link", "https", "GET", "/old-catalog", None, {}, lambda r, d: r.status == 301 and r.getheader("Location") == f"https://{D}/catalog"),
 ("plain address", "http", "GET", "/", None, {}, lambda r, d: r.status == 308 and r.getheader("Location").rstrip("/") == f"https://{D}")]
browsers = [web.Browser() for _ in range(30)]
def visit(t, n):
    kind, scheme, method, path, data, headers, right = KINDS[n % len(KINDS)]; ip = None
    try:
        ip = random.choice(browsers).address(D); c = web.connect(D, ip, scheme, 10); c.request(method, path, data, headers); r = c.getresponse(); d = r.read(); c.close()
        ok = right(r, d); note(t, kind, ip, ok, "" if ok else f"status {r.status}")
    except Exception as e: note(t, kind, ip, False, f"{type(e).__name__} {e}")
def customer(n):
    b, c, ip, jar, want = web.Browser(), None, None, {}, 1; time.sleep(n * 3 / CUSTOMERS)
    while not os.path.exists(STOP):
        t = time.time()
        try:
            if c and select.select([c.sock], [], [], 0)[0]: c.close(); c = None   # closed by the gateway while idle, as a browser would notice
            if not c: ip = b.address(D); c = web.connect(D, ip, "https", 10)
            sock = c.sock; c.request("GET", f"/cart?customer={n}", headers={"Cookie": "; ".join(f"{k}={v}" for k, v in jar.items())} if jar else {}); r = c.getresponse(); d = r.read()
            for h in r.headers.get_all("Set-Cookie") or []: k, _, v = h.split(";")[0].partition("="); jar[k] = v
            got = body(d)["cart"] if r.status == 200 else None
            note(t, "cart", ip, r.status == 200, f"status {r.status}" if got is None else f"customer {n} at {body(d)['pod'][-5:]}" + ("" if got == want else f", cart changed from {want-1} to {got}"))
            if got: want = got + 1
            if r.getheader("Connection", "").lower() == "close" or c.sock is None: c.close(); c = None
        except Exception as e: note(t, "cart", ip, False, f"{type(e).__name__} {e}"); c = None
        time.sleep(max(0, t + 3 - time.time()))
for i in range(CUSTOMERS): threading.Thread(target=customer, args=(i,), daemon=True).start()
start, n = time.time(), 0
while not os.path.exists(STOP):
    threading.Thread(target=visit, args=(time.time(), n), daemon=True).start(); n += 1
    time.sleep(max(0, start + n / RATE - time.time()))
time.sleep(12)
