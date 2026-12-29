"""Can the assistant read real office files without the internet? Uploads them, checks the text it took out, then asks about them."""
import json, os, pathlib, sys, time, uuid
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
from score import has
from site_client import HERE, call, chat, login, ok
S = json.loads((HERE / "state.json").read_text()); admin = login(os.environ["WEBUI_ADMIN_EMAIL"], os.environ["WEBUI_ADMIN_PASSWORD"]); K = S["knowledge"]["general"]
W = "application/vnd.openxmlformats-officedocument."
FILES = [("raport-service.docx", W + "wordprocessingml.document", ["21 aprilie 2027", "înlocuit șase filtre", "senzor decalat cu 90 ppm", "motor M-7"]),
         ("lista-preturi.xlsx", W + "spreadsheetml.sheet", ["VF-117", "VM-217", "504", "Motoare"]),
         ("instruire.pptx", W + "presentationml.presentation", ["18 mai 2027", "2.350"]),
         ("manual-ct9.pdf", "application/pdf", ["E47", "9 seconds", "0.6 newton"]),
         ("proces-verbal-scanat.pdf", "application/pdf", ["12.600"]),
         ("contract-vechi.doc", "application/msword", ["45 de zile"])]
ASK = [("Pe ce dată este următoarea vizită de service la clădirea Teiul?", ["21 aprilie"], "raport-service.docx"), ("Ce defect are unitatea U-34 din clădirea Teiul?", ["blocat"], "raport-service.docx"),
       ("Cât costă articolul VM-217?", ["504"], "lista-preturi.xlsx"), ("Cât costă articolul VF-117?", ["91"], "lista-preturi.xlsx"), ("Unde are loc a doua sesiune de instruire din 2027?", ["Brașov"], "instruire.pptx"),
       ("What does error E47 mean on the CT-9 controller?", ["sensor"], "manual-ct9.pdf"), ("For how long do I hold the green button on the CT-9?", ["9"], "manual-ct9.pdf"), ("Cât este garanția de bună execuție din procesul-verbal?", ["12.600"], "proces-verbal-scanat.pdf")]
rows, answers = [], []
for name, mime, facts in FILES:
    b = uuid.uuid4().hex; t = time.time()
    raw = f'--{b}\r\nContent-Disposition: form-data; name="file"; filename="{name}"\r\nContent-Type: {mime}\r\n\r\n'.encode() + (HERE / "company/files" / name).read_bytes() + f"\r\n--{b}--\r\n".encode()
    s, x = call("POST", "/api/v1/files/?process=true&process_in_background=false", admin, raw=raw, ctype=f"multipart/form-data; boundary={b}")
    d = json.loads(x) if x.startswith("{") else {}; text = ""; added = None; f = d.get("id")
    if f:
        _, c = call("GET", f"/api/v1/files/{f}/data/content", admin); text = json.loads(c).get("content") or "" if c.startswith("{") else ""
        added, note = call("POST", f"/api/v1/knowledge/{K}/file/add", admin, {"file_id": f})
    rows.append({"file": name, "upload": s, "status": (d.get("data") or {}).get("status"), "message": str(d.get("error") or d.get("detail") or (d.get("data") or {}).get("error") or "")[:300], "characters": len(text), "facts_found": [x for x in facts if x in text], "facts_missing": [x for x in facts if x not in text],
                 "added_to_store": added, "add_message": note[:200] if f and added != 200 else "", "seconds": round(time.time() - t, 1)})
    print(json.dumps(rows[-1], ensure_ascii=False), flush=True)
U = S["users"]["ana"]; ana = login(U["email"], U["password"])
for q, must, src in ASK:
    s, _, a, names, sec = chat(ana, "assistant-general", q)
    if s == 401:
        ana = login(U["email"], U["password"]); s, _, a, names, sec = chat(ana, "assistant-general", q)
    answers.append({"question": q, "status": s, "answer": a, "right": all(has(m, a) for m in must), "source_right": src in names, "sources": names, "seconds": sec}); print(s, "right" if answers[-1]["right"] else "WRONG", "source" if src in names else "NO SOURCE", f"{sec}s", q[:60], "=>", a[:140].replace("\n", " "), flush=True)
(HERE / "results" / "files.json").write_text(json.dumps({"files": rows, "answers": answers}, ensure_ascii=False, indent=1))
