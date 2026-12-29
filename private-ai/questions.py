"""Asks questions as the person who may ask them. usage: questions.py name minutes-or-0 [first N]"""
import json, sys, time
from score import good, language, unknown
from site_client import HERE, chat, login

S = json.loads((HERE / "state.json").read_text()); U = S["users"]
who = {"general": "ana", "engineering": "mihai", "management": "elena"}
token = {g: login(U[n]["email"], U[n]["password"]) for g, n in who.items()}
Q = json.loads((HERE / "questions.json").read_text()); name, minutes = sys.argv[1], float(sys.argv[2]); limit = int(sys.argv[3]) if len(sys.argv) > 3 else 10**6
order = sorted(Q, key=lambda q: (int(q["id"][1:3]) * 7 + len(q["question"])) % 31); t0 = time.time(); rows = []; signins = [0]


asked = refused = 0; k = 0
while True:
    if (minutes and k >= len(order) and time.time() - t0 > minutes * 60) or (not minutes and k >= len(order)) or (limit < 10**6 and k >= limit):
        break
    q = order[k % len(order)]; k += 1
    s, _, a, names, sec = chat(token[q["group"]], f"assistant-{q['group']}", q["question"])
    if s == 401:   # a sign-in lasts 15 minutes. A browser renews it by itself, this script signs in again
        n = who[q["group"]]; token[q["group"]] = login(U[n]["email"], U[n]["password"])
        s, _, a, names, sec = chat(token[q["group"]], f"assistant-{q['group']}", q["question"]); signins[0] += 1
    asked += 1; refused += s != 200
    if k > len(order):   # the second round only makes traffic
        continue
    rows.append({**q, "status": s, "answer": a, "sources": names, "seconds": sec, "right": good(q, a), "source_right": q.get("source") in names if q["kind"] == "known" else None})
    print(f"{q['id']} {s} {sec}s {'right' if rows[-1]['right'] else 'WRONG'} {names[:2]} {a[:90]!r}", flush=True)
(HERE / "results" / f"{name}.json").write_text(json.dumps(rows, ensure_ascii=False, indent=1))
k = [r for r in rows if r["kind"] == "known"]; u = [r for r in rows if r["kind"] != "known"]
print(f"RESULT {name}: {asked} asked, {refused} refused, {signins[0]} new sign-ins, first round {len(rows)}, known right {sum(r['right'] for r in k)}/{len(k)}, right source {sum(bool(r['source_right']) for r in k)}/{len(k)}, says it does not know {sum(r['right'] for r in u)}/{len(u)}, says so when it should not {sum(unknown(r['answer']) for r in k)}, language right {sum(language(r['answer']) == r['lang'] for r in rows if language(r['answer']))}/{sum(bool(language(r['answer'])) for r in rows)}, minutes {round((time.time()-t0)/60,1)}")
