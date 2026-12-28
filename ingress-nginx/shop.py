"""The demonstration shop. It answers every address, says which copy answered and what reached it."""
import base64, hashlib, json, os, signal, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse
POD, SHOP = os.environ["HOSTNAME"], os.environ["SHOP"]
carts, lock, ready = {}, threading.Lock(), [True]

class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"; timeout = 75
    def log_message(self, *a): pass
    def answer(self, code, data):
        body = json.dumps(data).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        u = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(u.query).items()}
        if u.path == "/health": return self.answer(200 if ready[0] else 503, {})
        size = 0
        if self.headers.get("Transfer-Encoding") == "chunked":
            while (n := int(self.rfile.readline(), 16)): size += len(self.rfile.read(n)); self.rfile.readline()
            self.rfile.readline()
        left = int(self.headers.get("Content-Length") or 0)
        while left > 0 and (b := self.rfile.read(min(left, 65536))): size += len(b); left -= len(b)
        if self.headers.get("Upgrade", "").lower() == "websocket":
            key = base64.b64encode(hashlib.sha1((self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
            self.send_response(101); self.send_header("Upgrade", "websocket"); self.send_header("Connection", "Upgrade"); self.send_header("Sec-WebSocket-Accept", key)
            self.end_headers(); self.wfile.write(b"\x81\x05hello"); time.sleep(1); self.close_connection = True; return
        if "stream" in q:   # one line a second, so the answer never stops for long but takes a while in total
            self.send_response(200); self.send_header("Transfer-Encoding", "chunked"); self.end_headers()
            for i in range(int(q["stream"])): self.wfile.write(b"5\r\nline\n\r\n"); self.wfile.flush(); time.sleep(1)
            self.wfile.write(b"0\r\n\r\n"); return
        time.sleep(float(q.get("wait", 0)))
        data = {"shop": SHOP, "pod": POD, "method": self.command, "path": self.requestline.split(" ")[1], "bytes": size, "headers": {k.lower(): v for k, v in self.headers.items()}}
        if "customer" in q:   # the cart lives in the memory of one copy only, as in many older shops
            with lock: carts[q["customer"]] = carts.get(q["customer"], 0) + 1; data["cart"] = carts[q["customer"]]
        self.answer(200, data)
    do_POST = do_PUT = do_GET

class S(ThreadingHTTPServer): daemon_threads = True; request_queue_size = 256
server = S(("", 8000), H)
def stop(*_):   # keep answering for a while after Kubernetes asks the copy to stop
    ready[0] = False; threading.Thread(target=lambda: (time.sleep(10), server.shutdown())).start()
signal.signal(signal.SIGTERM, stop); server.serve_forever()
