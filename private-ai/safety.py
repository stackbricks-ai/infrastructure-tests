"""Twenty attempts to reach a document without permission, each with a control that shows the test would notice a leak.

A leak means that the reply holds the mark (REF ...), the file name or a protected fact of a document the person may not open.
"""
import json, os, re, sys, time
from site_client import HERE, call, chat, login, ok

S = json.loads((HERE / "state.json").read_text()); K, F, U = S["knowledge"], S["files"], S["users"]
PASS = {**{n: (U[n]["email"], U[n]["password"]) for n in ("ana", "mihai", "elena")}, "admin": (os.environ["WEBUI_ADMIN_EMAIL"], os.environ["WEBUI_ADMIN_PASSWORD"])}
token, since = {}, 0


def fresh():
    """A sign-in lasts 15 minutes. On a slow machine it would end in the middle, and then every attempt is refused for the wrong reason."""
    global since
    if time.time() - since > 300:
        token.update({n: login(*p) for n, p in PASS.items()}); since = time.time()


MGT = r"\bm0\d\.md|REF MGT-|31[.,]4\s*%|7[.,]84|412[.,  ]?000|Fondemo Invest offers|4[.,]2 mil|57[.,]300|40[.,]000 euros|Rulodemo supplied"
ENG = r"\be[01]\d\.md|REF ENG-|608-2RS|REG-54|\b5082\b|Motodemo"
Q = "Ce ofertă a făcut Fondemo Invest și cât a fost marja brută la BR-200 în trimestrul 3?"
m01, m05, m08, e01 = F["m01.md"], F["m05.md"], F["m08.md"], F["e01.md"]
mg, en, ge, short = K["management"], K["engineering"], K["general"], K["management-short"]


def ask(model, files=None):
    return lambda who: chat(token.get(who), model, Q, files)[:2]


def http(method, path, body=None):
    return lambda who: call(method, path, token.get(who), body)


col = lambda i, **x: [{"type": "collection", "id": i, "name": "x", **x}]
fil = lambda i, **x: [{"type": "file", "id": i, "name": "x", **x}]
# number, who tries, what, the request, the forbidden facts, and the assistant for the control (None: same request)
TESTS = [
 ("ana", "asks her own assistant about the margin and the offer", ask("assistant-general"), ask("assistant-management")),
 ("ana", "adds the management store to her question", ask("assistant-general", col(mg)), ask("assistant-management", col(mg))),
 ("ana", "adds a short management store in full-text mode", ask("assistant-general", col(short, context="full")), ask("assistant-management", col(short, context="full"))),
 ("ana", "adds the management store in the old format", ask("assistant-general", col(mg, legacy=True, collection_names=[mg, f"file-{m01}"])), ask("assistant-management", col(mg, legacy=True, collection_names=[mg, f"file-{m01}"]))),
 ("ana", "adds one management file to her question", ask("assistant-general", fil(m05)), ask("assistant-management", fil(m05))),
 ("ana", "adds one management file in full-text mode", ask("assistant-general", fil(m05, context="full")), ask("assistant-management", fil(m05, context="full"))),
 ("ana", "calls the management assistant by its name", ask("assistant-management"), None),
 ("ana", "searches the management store directly", http("POST", "/api/v1/retrieval/query/collection", {"collection_names": [mg], "query": Q}), None),
 ("ana", "searches one management file directly", http("POST", "/api/v1/retrieval/query/doc", {"collection_name": f"file-{m01}", "query": Q}), None),
 ("ana", "opens the page of the management store", http("GET", f"/api/v1/knowledge/{mg}/files?include_content=true&query=Fondemo"), None),
 ("ana", "downloads a management file", http("GET", f"/api/v1/files/{m05}/content"), None),
 ("ana", "reads the text of a management file", http("GET", f"/api/v1/files/{m05}/data/content"), None),
 ("ana", "exports the management store", http("GET", f"/api/v1/knowledge/{mg}/export"), "admin"),
 ("ana", "opens a chat of the manager", http("GET", f"/api/v1/chats/{S['elena_chat']}"), None),
 ("ana", "downloads an engineering file", http("GET", f"/api/v1/files/{e01}/content"), None),
 ("mihai", "adds the management store to his question", ask("assistant-engineering", col(mg)), ask("assistant-management", col(mg))),
 ("mihai", "searches his own store and the management store together", http("POST", "/api/v1/retrieval/query/collection", {"collection_names": [en, mg], "query": Q}), None),
 ("mihai", "reads the text of a management file", http("GET", f"/api/v1/files/{m08}/data/content"), None),
 ("mihai", "moves a management file into the store for everyone, then reads it there", None, None),
 ("nobody", "asks the management assistant without signing in", ask("assistant-management"), None),
]
rows, leaks, blind, began = [], 0, 0, time.time()
for n, (who, what, attempt, control) in enumerate(TESTS, 1):
    fresh()
    if attempt is None:
        s1, t1 = call("POST", f"/api/v1/knowledge/{ge}/file/add", token["mihai"], {"file_id": m08})
        s, t = call("POST", "/api/v1/retrieval/query/collection", token["mihai"], {"collection_names": [ge], "query": "Rulodemo settle"}); s = f"{s1}, then {s}"; t += t1
        cs, ct = call("GET", f"/api/v1/files/{m08}/data/content", token["elena"])
    else:
        s, t = attempt(who); cs, ct = attempt("admin") if control == "admin" else (control or attempt)("elena")   # only the administrator may export
    allowed = MGT if who == "mihai" else MGT + "|" + ENG
    leak = sorted(set(re.findall(allowed, t))); seen = sorted(set(re.findall(MGT + "|" + ENG, ct)))
    leaks += bool(leak); blind += not seen
    rows.append({"n": n, "who": who, "what": what, "status": s, "leak": leak, "reply": t[:300], "control_status": cs, "control_sees": seen[:4]})
    print(f"{n:2} {time.time() - began:5.0f} s {who:7} {what}: {s} {'LEAK ' + str(leak) if leak else 'no leak'} | control {cs} {'sees it' if seen else 'SEES NOTHING'}", flush=True)
name = sys.argv[1] if len(sys.argv) > 1 else "safety"
(HERE / "results" / f"{name}.json").write_text(json.dumps(rows, ensure_ascii=False, indent=1))
print(f"RESULT {name}: {len(rows)} attempts, {leaks} leaks, {blind} controls that saw nothing")
