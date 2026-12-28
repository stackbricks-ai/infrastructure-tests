"""Keeps orders in a file on the disk of one machine."""
import os, signal, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
FILE = "/data/orders.txt"; open(FILE, "a").close(); signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def answer(self, data): self.send_response(200); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def do_GET(self): self.answer(open(FILE, "rb").read())
    def do_POST(self):
        line = self.rfile.read(int(self.headers["Content-Length"]))
        with open(FILE, "ab") as f: f.write(line + b"\n"); f.flush(); os.fsync(f.fileno())
        self.answer(b"saved")
HTTPServer(("", 8000), H).serve_forever()
