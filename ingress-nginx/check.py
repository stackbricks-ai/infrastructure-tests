"""Asks every route the same questions and writes down what it does.
check.py <domain> <address or "dns"> <result file>
The domain is written as {shop}, so the shop and its test copy can be compared too."""
import base64, json, os, socket, ssl, sys, time, warnings
from concurrent.futures import ThreadPoolExecutor
import web
warnings.simplefilter('ignore')
D, WHERE, OUT = sys.argv[1:4]
ADDRESS = None if WHERE == "dns" else WHERE
OWNER, HELPER = "owner:demo-owner", "helper:demo-helper"
NAME, FILE = D.removesuffix(".test"), web.CA.replace("ca.crt", D + ".crt")   # the shop and the certificate that belong to this domain

def ask(url, method="GET", body=None, headers=None, timeout=240, password=None, chunked=False):
    scheme, rest = url.split("://"); host, _, path = rest.partition("/"); h = dict(headers or {})
    if password: h["Authorization"] = "Basic " + base64.b64encode(password.encode()).decode()
    c = web.connect(host, ADDRESS or web.lookup(host)[0], scheme, timeout)
    try:
        try: c.request(method, "/" + path, iter([body[i:i+65536] for i in range(0, len(body), 65536)]) if chunked else body, h, encode_chunked=chunked)
        except (BrokenPipeError, ConnectionResetError): pass   # the gateway answered before the whole file was sent
        r = c.getresponse(); data = r.read(); return r, data
    finally: c.close()

def tidy(text): return str(text).replace(D, "{shop}")
def seen(url, **k):
    """Status, new address if any, and the path that reached the shop."""
    try: r, data = ask(url, **k)
    except Exception as e: return f"no answer ({type(e).__name__})"
    out = [str(r.status)]
    if r.getheader("Location"): out.append("to " + r.getheader("Location"))
    if r.getheader("WWW-Authenticate"): out.append(r.getheader("WWW-Authenticate"))
    if r.status == 200:
        try: j = json.loads(data); out.append(f"{'shop' if j['shop'] == NAME else 'THE WRONG SHOP'} got {j['method']} {j['path']}" + (f" with {j['bytes']} bytes" if j["bytes"] else ""))
        except ValueError: out.append(f"{len(data)} bytes")
    return tidy(" ".join(out))
def timed(url):
    a = time.time(); s = seen(url); return f"{s.split(' ')[0]} after about {round(time.time()-a)} s"
def headers(url, **k): return json.loads(ask(url, **k)[1])["headers"]

def certificate(host):
    c = web.connect(host, ADDRESS or web.lookup(host)[0]); s = c.sock.getpeercert(); same = c.sock.getpeercert(True) == ssl.PEM_cert_to_DER_cert(open(FILE).read()); c.close()
    return tidy(f"{'ours' if same else 'ANOTHER ONE'}, for {', '.join(n for _, n in s['subjectAltName'])}")
def protocol(low, high, alpn=None, host=None):
    x = ssl.create_default_context(cafile=web.CA); x.check_hostname = False; x.verify_mode = ssl.CERT_NONE
    x.minimum_version, x.maximum_version = low, high; x.set_ciphers("DEFAULT:@SECLEVEL=0")
    if alpn: x.set_alpn_protocols(alpn)
    host = host or D
    try:
        with x.wrap_socket(socket.create_connection((ADDRESS or web.lookup(D)[0], 443), 10), server_hostname=host) as s: return s.selected_alpn_protocol() if alpn else s.version()
    except OSError as e: return "refused"
def cookie_text():
    r, _ = ask(f"https://{D}/cart"); c = r.getheader("Set-Cookie") or "none"; name, _, rest = c.partition("="); parts = [p.strip() for p in rest.split(";")[1:]]
    return " ".join([name] + sorted((p for p in parts if not p.lower().startswith("expires")), key=str.lower))
def sticky(send, path="/cart"):
    r, d = ask(f"https://{D}/cart"); jar = (r.getheader("Set-Cookie") or "").split(";")[0]; pods = {json.loads(d)["pod"]} if send else set()
    for _ in range(20): pods.add(json.loads(ask(f"https://{D}{path}", headers={"Cookie": jar} if send and jar else {})[1])["pod"])
    return "always the same copy" if len(pods) == 1 else "different copies"
def websocket():
    r, _ = ask_ws(); return r
def ask_ws():
    c = web.connect(D, ADDRESS or web.lookup(D)[0]); s = c.sock
    s.sendall(f"GET /live HTTP/1.1\r\nHost: {D}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: ZGVtby1vbmx5LWtleS0xMg==\r\nSec-WebSocket-Version: 13\r\n\r\n".encode()); s.settimeout(10); got = b""
    try:
        while b"hello" not in got and (b := s.recv(4096)): got += b
    except OSError: pass
    c.close(); return got.split(b"\r\n")[0].decode().split(" ")[1] + (" and a message" if b"hello" in got else " no message"), None
def real_address():
    c = web.connect(D, ADDRESS or web.lookup(D)[0]); mine = c.sock.getsockname()[0]; c.close(); h = headers(f"https://{D}/")
    return f"x-real-ip {'right' if h.get('x-real-ip') == mine else h.get('x-real-ip', 'missing')}, x-forwarded-for {'right' if h.get('x-forwarded-for') == mine else h.get('x-forwarded-for', 'missing')}"
def false_address():
    h = headers(f"https://{D}/", headers={"X-Forwarded-For": "203.0.113.9", "X-Real-IP": "203.0.113.9"})
    return "visitor's own claim " + ("reaches the shop" if any("203.0.113.9" in h.get(k, "") for k in ("x-forwarded-for", "x-real-ip")) else "is removed")

S, T = f"https://{D}", ssl.TLSVersion; MB = 1024 * 1024
checks = [
 ("redirects", "plain address goes to the secure one", lambda: seen(f"http://{D}/")),
 ("redirects", "the page and its question are kept", lambda: seen(f"http://{D}/catalog?page=2")),
 ("redirects", "www, plain", lambda: seen(f"http://www.{D}/catalog")),
 ("redirects", "www, secure", lambda: seen(f"https://www.{D}/catalog?page=2")),
 ("redirects", "old catalog", lambda: seen(f"{S}/old-catalog")),
 ("redirects", "page below the old catalog", lambda: seen(f"{S}/old-catalog/shoes")),
 ("redirects", "address without the last slash", lambda: seen(f"https://help.{D}/guide")),
 ("redirects", "address with the last slash", lambda: seen(f"https://help.{D}/guide/")),
 ("redirects", "page below it", lambda: seen(f"https://help.{D}/guide/returns")),
 ("redirects", "page that the help address does not have", lambda: seen(f"https://help.{D}/other")),
 ("redirects", "two slashes", lambda: seen(f"{S}//catalog")),
 ("path rewrites", "an order", lambda: seen(f"{S}/api/v1/orders/7")),
 ("path rewrites", "nothing after the prefix", lambda: seen(f"{S}/api/v1")),
 ("path rewrites", "a slash after the prefix", lambda: seen(f"{S}/api/v1/")),
 ("path rewrites", "the question is kept", lambda: seen(f"{S}/api/v1/orders?status=open&page=2")),
 ("path rewrites", "capital letters", lambda: seen(f"{S}/API/V1/orders/7")),
 ("path rewrites", "a similar prefix is left alone", lambda: seen(f"{S}/api/v1beta/orders")),
 ("path rewrites", "spaces and accents", lambda: seen(f"{S}/api/v1/caf%C3%A9/a%20b")),
 ("size limit", "2,000,000 bytes where 2 MB is allowed", lambda: seen(f"{S}/upload", method="POST", body=b"x" * 2_000_000)),
 ("size limit", "exactly 2 MB", lambda: seen(f"{S}/upload", method="POST", body=b"x" * (2 * MB))),
 ("size limit", "2 MB and one byte", lambda: seen(f"{S}/upload", method="POST", body=b"x" * (2 * MB + 1))),
 ("size limit", "3 MB sent in pieces of unknown length", lambda: seen(f"{S}/upload", method="POST", body=b"x" * (3 * MB), chunked=True)),
 ("size limit", "900,000 bytes on a page without a setting", lambda: seen(f"{S}/contact", method="POST", body=b"x" * 900_000)),
 ("size limit", "1.5 MB on a page without a setting", lambda: seen(f"{S}/contact", method="POST", body=b"x" * (3 * MB // 2))),
 ("size limit", "1.5 MB to the order system", lambda: seen(f"{S}/api/v1/orders", method="POST", body=b"x" * (3 * MB // 2))),
 ("timeouts", "2 s where 4 s are allowed", lambda: timed(f"{S}/quick?wait=2")),
 ("timeouts", "9 s where 4 s are allowed", lambda: timed(f"{S}/quick?wait=9")),
 ("timeouts", "a line every second for 8 s where 4 s are allowed", lambda: seen(f"{S}/quick?stream=8")),
 ("timeouts", "70 s where 90 s are allowed", lambda: timed(f"{S}/reports?wait=70")),
 ("timeouts", "20 s on a page without a setting", lambda: timed(f"{S}/catalog?wait=20")),
 ("timeouts", "70 s on a page without a setting", lambda: timed(f"{S}/catalog?wait=70")),
 ("certificate", "main address", lambda: certificate(D)),
 ("certificate", "www", lambda: certificate("www." + D)),
 ("certificate", "help", lambda: certificate("help." + D)),
 ("certificate", "TLS 1.1", lambda: protocol(T.TLSv1_1, T.TLSv1_1)),
 ("certificate", "TLS 1.2", lambda: protocol(T.TLSv1_2, T.TLSv1_2)),
 ("certificate", "TLS 1.3", lambda: protocol(T.TLSv1_3, T.TLSv1_3)),
 ("certificate", "HTTP/2 offered", lambda: protocol(T.TLSv1_2, T.TLSv1_3, ["h2", "http/1.1"])),
 ("certificate", "browser told to stay on the secure address", lambda: str(ask(f"{S}/")[0].getheader("Strict-Transport-Security"))),
 ("sign-in", "no password", lambda: seen(f"{S}/admin")),
 ("sign-in", "wrong password", lambda: seen(f"{S}/admin", password="owner:wrong")),
 ("sign-in", "the owner's password", lambda: seen(f"{S}/admin", password=OWNER)),
 ("sign-in", "the helper's password", lambda: seen(f"{S}/admin", password=HELPER)),
 ("sign-in", "page below, no password", lambda: seen(f"{S}/admin/orders")),
 ("sign-in", "capital letter, no password", lambda: seen(f"{S}/Admin")),
 ("sign-in", "longer word, no password", lambda: seen(f"{S}/administrator")),
 ("sign-in", "two slashes, no password", lambda: seen(f"{S}//admin")),
 ("sign-in", "through another page, no password", lambda: seen(f"{S}/catalog/../admin")),
 ("sign-in", "coded letter, no password", lambda: seen(f"{S}/%61dmin")),
 ("sign-in", "coded slash, no password", lambda: seen(f"{S}/admin%2Forders")),
 ("sign-in", "the shop sees who signed in", lambda: "yes" if "authorization" in headers(f"{S}/admin", password=OWNER) else "no"),
 ("sticky sessions", "cookie", cookie_text),
 ("sticky sessions", "20 requests with the cookie", lambda: sticky(True)),
 ("sticky sessions", "20 requests with the cookie on a page below", lambda: sticky(True, "/cart/pay")),
 ("sticky sessions", "20 requests without the cookie", lambda: sticky(False)),
 ("other", "live connection (WebSocket)", websocket),
 ("other", "visitor's address", real_address),
 ("other", "false visitor address", false_address),
 ("other", "headers added for the shop", lambda: ", ".join(sorted(set(headers(f"{S}/")) - {"host", "accept-encoding"}))),
 ("other", "scheme and host told to the shop", lambda: (lambda h: tidy(f"{h.get('x-forwarded-proto')} {h.get('host')}"))(headers(f"{S}/"))),
 ("other", "headers in the answer", lambda: ", ".join(sorted({k.lower() for k in ask(f"{S}/")[0].headers} - {"date", "content-length", "content-type"}))),
 ("other", "unknown address, plain", lambda: (lambda c: (c.request("GET", "/", headers={"Host": "unknown.example"}), str(c.getresponse().status))[1])(web.connect(D, ADDRESS or web.lookup(D)[0], "http"))),
 ("other", "unknown address, secure", lambda: protocol(T.TLSv1_2, T.TLSv1_3, host="unknown.example")),
]
if os.environ.get("FAST"): checks = [c for c in checks if not c[1].startswith("70 s")]   # these take one to four minutes
def run(c):
    for _ in range(2):   # a network hiccup must not look like a changed route
        try: return c[0], c[1], str(c[2]())
        except Exception as e: err = f"failed: {type(e).__name__} {e}"; time.sleep(1)
    return c[0], c[1], tidy(err)
with ThreadPoolExecutor(12) as pool: rows = list(pool.map(run, checks))
with open(OUT, "w") as f: f.writelines("\t".join(r) + "\n" for r in rows)
print(f"{len(rows)} questions about {D} through {WHERE}: {OUT}")
