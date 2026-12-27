"""Demonstration order service. Version v3 is broken on purpose: its health check fails."""
import json, os, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
VERSION = os.environ["VERSION"]
if len(sys.argv) > 1 and sys.argv[1] == "receiver":
    class R(BaseHTTPRequestHandler):
        def log_message(self, *a): pass
        def do_POST(self):
            d = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            for a in d["alerts"]: print(f"{time.time():.1f} {a['status']} {a['labels']['alertname']}", flush=True)
            self.send_response(200); self.end_headers()
    ThreadingHTTPServer(("", 8000), R).serve_forever()
import psycopg
DSN = os.environ["DATABASE_URL"]
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def out(self, code, body, ctype="application/json"):
        b = body.encode(); self.send_response(code); self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        try:
            if self.path == "/metrics": return self.out(200, f'shop_info{{version="{VERSION}"}} 1\n', "text/plain")
            with psycopg.connect(DSN, connect_timeout=2) as c:
                if self.path == "/health":
                    c.execute("select 1"); return self.out(500 if VERSION == "v3" else 200, VERSION)
                if self.path == "/summary":
                    n, t = c.execute("select count(*), sum(total) from orders").fetchone(); return self.out(200, json.dumps({"version": VERSION, "orders": n, "total": str(t)}))
                r = c.execute("select id, total from orders where id=%s", (int(self.path.rsplit("/", 1)[1]),)).fetchone()
            self.out(200 if r else 404, json.dumps({"version": VERSION, "order": r and r[0], "total": str(r and r[1])}))
        except Exception as e: self.out(503, type(e).__name__)
ThreadingHTTPServer(("", 8000), H).serve_forever()
