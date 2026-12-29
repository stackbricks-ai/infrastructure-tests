"""A small client for the assistant, with the standard library only."""
import json, os, pathlib, ssl, time, urllib.error, urllib.parse, urllib.request, uuid

HERE = pathlib.Path(__file__).parent
BASE = os.environ.get("BASE", "https://assistant.test")
CTX = ssl.create_default_context(cafile=os.environ["CA"]) if os.environ.get("CA") else None


def call(method, path, token=None, body=None, raw=None, ctype="application/json", timeout=600):
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    req = urllib.request.Request(BASE + path, data=data, method=method)
    if data is not None:
        req.add_header("Content-Type", ctype)
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(req, timeout=timeout, context=CTX) as r:
            return r.status, r.read().decode(errors="replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(errors="replace")


def ok(method, path, token=None, body=None, **k):
    status, text = call(method, path, token, body, **k)
    if status != 200:
        raise SystemExit(f"{method} {path} -> {status} {text[:400]}")
    return json.loads(text)


def login(email, password):
    return ok("POST", "/api/v1/auths/signin", body={"email": email, "password": password})["token"]


def upload(token, path):
    b = uuid.uuid4().hex
    raw = (f'--{b}\r\nContent-Disposition: form-data; name="file"; filename="{path.name}"\r\nContent-Type: text/markdown\r\n\r\n').encode() + path.read_bytes() + f"\r\n--{b}--\r\n".encode()
    return ok("POST", "/api/v1/files/?process=true&process_in_background=false", token, raw=raw, ctype=f"multipart/form-data; boundary={b}")["id"]


def chat(token, model, question, files=None):
    """Returns status, the whole reply as text, the answer, the source file names and the seconds it took."""
    t = time.time()
    body = {"model": model, "stream": False, "messages": [{"role": "user", "content": question}]}
    if files:
        body["files"] = files
    status, text = call("POST", "/api/chat/completions", token, body)
    answer, names = "", []
    try:
        d = json.loads(text)
        answer = d["choices"][0]["message"]["content"]
        names = sorted({m.get("name", "") for s in d.get("sources", []) for m in s.get("metadata", [])})
    except (KeyError, ValueError, IndexError, TypeError):
        pass
    return status, text, answer, names, round(time.time() - t, 1)
