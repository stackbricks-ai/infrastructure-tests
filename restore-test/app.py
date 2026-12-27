"""Demonstration order system: sign in, open an order, open its delivery note."""
import hashlib, hmac, json, os, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import psycopg

DSN = os.environ["DATABASE_URL"]
UPLOADS = os.environ["UPLOADS_DIR"]
SECRET = os.environ.get("SESSION_SECRET")
if not SECRET:
    sys.exit("start refused: SESSION_SECRET is not set")
with psycopg.connect(DSN, connect_timeout=5) as c:
    c.execute("select 1 from users limit 1")

def sign(email):
    return hmac.new(SECRET.encode(), email.encode(), "sha256").hexdigest()

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def out(self, code, body, ctype="application/json", headers=()):
        data = body if isinstance(body, bytes) else json.dumps(body, default=str).encode()
        self.send_response(code); self.send_header("Content-Type", ctype)
        for k, v in headers: self.send_header(k, v)
        self.end_headers(); self.wfile.write(data)
    def user(self):
        email, _, mac = (self.headers.get("Cookie", "").removeprefix("s=")).partition("|")
        return email if mac and hmac.compare_digest(mac, sign(email)) else None
    def do_POST(self):
        if self.path != "/login": return self.out(404, {"error": "not found"})
        d = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        with psycopg.connect(DSN) as c:
            r = c.execute("select salt, hash from users where email=%s", (d["email"],)).fetchone()
        ok = r and hmac.compare_digest(hashlib.pbkdf2_hmac("sha256", d["password"].encode(), bytes.fromhex(r[0]), 200000).hex(), r[1])
        if not ok: return self.out(401, {"error": "wrong email or password"})
        self.out(200, {"ok": True}, headers=[("Set-Cookie", f"s={d['email']}|{sign(d['email'])}")])
    def do_GET(self):
        if not self.user(): return self.out(401, {"error": "sign in first"})
        p = self.path.strip("/").split("/")
        with psycopg.connect(DSN) as c:
            o = c.execute("select id, customer_id, created_at, status, total from orders where id=%s", (int(p[1]),)).fetchone()
            if not o: return self.out(404, {"error": "no such order"})
            if len(p) == 3:
                d = c.execute("select file_name from documents where order_id=%s", (o[0],)).fetchone()
                f = d and os.path.join(UPLOADS, d[0])
                if not f or not os.path.exists(f): return self.out(404, {"error": "document missing"})
                return self.out(200, open(f, "rb").read(), "application/octet-stream")
            l = c.execute("select count(*), sum(quantity*unit_price) from order_lines where order_id=%s", (o[0],)).fetchone()
        self.out(200, {"id": o[0], "customer": o[1], "created": o[2], "status": o[3], "total": o[4], "lines": l[0], "lines_total": l[1]})

ThreadingHTTPServer(("127.0.0.1", int(os.environ["PORT"])), H).serve_forever()
