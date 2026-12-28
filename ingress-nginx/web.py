"""A small web client that asks our own name server, keeps the answer for as long as it is told, and checks our certificate."""
import http.client, os, random, socket, ssl, struct, time
DNS = (os.environ.get("DNS_IP", "127.0.0.1"), int(os.environ.get("DNS_PORT", "53"))); CA = os.environ.get("CA", "/tmp/demo/ca.crt")

def lookup(name):
    """Returns the address and the number of seconds it may be remembered."""
    q = struct.pack(">HHHHHH", random.getrandbits(16), 0x100, 1, 0, 0, 0) + b"".join(bytes([len(p)]) + p.encode() for p in name.split(".")) + b"\0\0\1\0\1"
    for _ in range(3):
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.settimeout(1)
            try: s.sendto(q, DNS); a = s.recv(512)
            except OSError: continue
        if a[:2] == q[:2] and struct.unpack(">H", a[6:8])[0]:
            i = len(q)   # the name comes first, written out or as a two-byte pointer
            while a[i] and a[i] < 192: i += a[i] + 1
            r = a[i + (2 if a[i] else 1):]; return socket.inet_ntoa(r[10:14]), struct.unpack(">I", r[4:8])[0]
    raise OSError(f"no address for {name}")

class Browser:
    """Remembers addresses like a real client does."""
    def __init__(self): self.known = {}
    def address(self, host):
        ip, until = self.known.get(host, (None, 0))
        if time.time() >= until: ip, ttl = lookup(host); self.known[host] = (ip, time.time() + ttl)
        return ip

context = None
def connect(host, ip, scheme="https", timeout=10):
    global context
    if scheme == "http": c = http.client.HTTPConnection(host, timeout=timeout); c.sock = socket.create_connection((ip, 80), timeout); return c
    context = context or ssl.create_default_context(cafile=CA)
    c = http.client.HTTPSConnection(host, timeout=timeout); c.sock = context.wrap_socket(socket.create_connection((ip, 443), timeout), server_hostname=host); return c
