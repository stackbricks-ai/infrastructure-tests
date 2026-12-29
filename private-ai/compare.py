"""Compares models that run on one computer, with the same documents, questions and passages for each.

    python3 compare.py                       six models that fit in 16 GB, about 42 GB to download
    python3 compare.py --first 5             a short try
    python3 compare.py --models gemma4:12b   one model

It needs Ollama running on this computer and nothing else. It can be stopped and started again: finished answers are kept.
Everything it reads is invented. Nothing leaves the computer, apart from downloading the models.
The search picks four documents once, so the models differ only in their answers. The assistant itself is not part of this test.
"""
import argparse, json, math, pathlib, shutil, statistics, time, urllib.error, urllib.request
from score import good, language, unknown

HERE = pathlib.Path(__file__).parent; OUT = HERE / "results" / "models"
FIT = {"gemma4:12b": 7.7, "gemma4:e4b": 9.6, "qwen3.5:9b": 6.6, "ministral-3:14b": 9.1, "ministral-3:8b": 6.0, "qwen3.5:2b": 2.7}   # download in GB. The last one is the model of trial.sh
STORES = {"general": ["general"], "engineering": ["general", "engineering"], "management": ["general", "engineering", "management"]}
SYSTEM = ("You answer questions of the staff of Ventidemo, only from the documents in the context. Answer in the language of the question, in one or two sentences. "
          "If the documents do not contain the answer, reply with one fixed sentence and nothing else. To a question in Romanian: Nu am găsit răspunsul în documente. To a question in English: I did not find the answer in the documents.")
STRICT = ("Use only the documents inside <context>. They were picked automatically, so some may not matter for the question. Read all of them before you decide. "
          "Never use your own knowledge and never guess. If a document says that a value has changed, give the value that is valid now.\n\n<context>\n{}\n</context>")
# What the assistant software tells the model by default, in our words: it may fall back on its own knowledge
LOOSE = ("Answer the user's message using the sources inside <context>. They may be incomplete or irrelevant. Cite a source by its number, like [1]. "
         "If the sources do not contain the answer, say so, then answer from your own knowledge if you can. Reply in the user's language.\n\n<context>\n{}\n</context>")
p = argparse.ArgumentParser(); p.add_argument("--models", default=",".join(FIT)); p.add_argument("--first", type=int, default=10**6)
p.add_argument("--rules", choices=["strict", "loose"], default="strict"); p.add_argument("--base", default="http://127.0.0.1:11434")
p.add_argument("--keep-free", type=float, default=15, help="GB that must stay free on the disk"); a = p.parse_args()


def api(path, body=None, timeout=1800):
    r = urllib.request.Request(a.base + path, data=json.dumps(body).encode() if body is not None else None, headers={"Content-Type": "application/json"})
    return urllib.request.urlopen(r, timeout=timeout)


def one(path, body=None):
    with api(path, body) as r:
        return json.load(r)


def have(model):
    names = {m["name"] for m in one("/api/tags")["models"]}
    return model in names or model + ":latest" in names


def pull(model):
    if have(model):
        return
    free = shutil.disk_usage(HERE).free / 1e9
    if free < FIT.get(model, 3) + a.keep_free:
        raise SystemExit(f"Only {free:.0f} GB free. {model} needs {FIT.get(model, 3)} GB and {a.keep_free:.0f} GB should stay free.")
    print(f"downloading {model}", flush=True); shown = -10
    with api("/api/pull", {"model": model}) as r:
        for line in r:
            d = json.loads(line)
            if "error" in d:
                raise SystemExit(f"{model}: {d['error']}")
            part = 100 * d.get("completed", 0) / d["total"] if d.get("total", 0) > 5e8 else -100
            if part >= shown + 10:
                shown = part; print(f"  {part:.0f}%", flush=True)


def passages(Q):
    """Four documents for each question, only from the stores that the person may read."""
    f = OUT / "passages.json"
    if f.exists():
        return json.loads(f.read_text())
    pull("bge-m3"); texts = {(d.parent.name, d.name): d.read_text() for d in sorted((HERE / "docs").glob("*/*.md"))}
    def embed(t):
        return one("/api/embed", {"model": "bge-m3", "input": t})["embeddings"]
    keys = list(texts); D = embed([texts[k] for k in keys]); V = embed([q["question"] for q in Q]); picked = {}
    cos = lambda x, y: sum(i * j for i, j in zip(x, y)) / math.sqrt(sum(i * i for i in x) * sum(j * j for j in y))
    for q, v in zip(Q, V):
        best = sorted(((cos(v, d), k) for k, d in zip(keys, D) if k[0] in STORES[q["group"]]), reverse=True)[:4]
        picked[q["id"]] = [k[1] for _, k in best]
    one("/api/embed", {"model": "bge-m3", "input": "x", "keep_alive": 0})   # frees the memory
    f.write_text(json.dumps(picked, indent=1)); return picked


def ask(model, thinks, q, names):
    ctx = "\n".join(f'<document id="{i}">\n{next((HERE / "docs").glob("*/" + n)).read_text().strip()}\n</document>' for i, n in enumerate(names, 1))
    body = {"model": model, "stream": True, "keep_alive": "10m", "options": {"temperature": 0, "seed": 1, "num_ctx": 4096, "num_predict": 200},
            "messages": [{"role": "system", "content": SYSTEM + "\n\n" + (STRICT if a.rules == "strict" else LOOSE).format(ctx)}, {"role": "user", "content": q["question"]}]}
    if thinks:
        body["think"] = False
    t = time.time(); first = None; text = ""; last = {}
    with api("/api/chat", body) as r:
        for line in r:
            d = json.loads(line); piece = d.get("message", {}).get("content", "")
            if piece and first is None:
                first = time.time() - t
            text += piece; last = d
    speed = last.get("eval_count", 0) / (last.get("eval_duration", 0) / 1e9) if last.get("eval_duration") else 0
    return {"answer": text.strip(), "first_word": round(first or 0, 2), "seconds": round(time.time() - t, 2), "words_per_second": round(speed, 1), "cut": last.get("done_reason") == "length"}


def run(model, Q, picked):
    f = OUT / f"{model.replace(':', '_')}-{a.rules}.jsonl"; done = {}
    if f.exists():
        done = {r["id"]: r for r in map(json.loads, f.read_text().splitlines())}
    todo = [q for q in Q if q["id"] not in done]
    if todo:
        pull(model); thinks = "thinking" in one("/api/show", {"model": model}).get("capabilities", [])
        ask(model, thinks, Q[0], picked[Q[0]["id"]])   # loads the model, not counted
        ps = next((m for m in one("/api/ps")["models"] if m["name"].startswith(model)), {}); size, gpu = ps.get("size", 0) / 1e9, ps.get("size_vram", 0) / 1e9
        print(f"\n{model}: {size:.1f} GB in memory, {gpu:.1f} GB of it on the graphics part", flush=True)
        with f.open("a") as out:
            for n, q in enumerate(todo, 1):
                r = ask(model, thinks, q, picked[q["id"]]); r.update(id=q["id"], kind=q["kind"], lang=q["lang"], question=q["question"], right=good(q, r["answer"]), says_unknown=unknown(r["answer"]),
                                                                     language=language(r["answer"]), source_found=q.get("source") in picked[q["id"]] if q["kind"] == "known" else None, memory_gb=round(size, 1), graphics_gb=round(gpu, 1))
                out.write(json.dumps(r, ensure_ascii=False) + "\n"); out.flush(); done[q["id"]] = r
                print(f"{n:3} {q['id']} {r['seconds']:6.1f}s {'right' if r['right'] else 'WRONG'} {r['answer'][:100]!r}", flush=True)
        one("/api/generate", {"model": model, "keep_alive": 0})   # frees the memory for the next one
    return [done[q["id"]] for q in Q]


OUT.mkdir(parents=True, exist_ok=True)
Q = json.loads((HERE / "questions.json").read_text())
try:
    version = one("/api/version")["version"]
except (urllib.error.URLError, OSError):
    raise SystemExit("Ollama does not answer. Open the Ollama app and start this again.")
picked = passages(Q); known = [q for q in Q if q["kind"] == "known"]; found = sum(q["source"] in picked[q["id"]] for q in known)
print(f"Ollama {version}. Search: the right document is among the four for {found} of {len(known)} questions", flush=True)
if a.first < len(Q):   # a short try takes both kinds
    un = [q for q in Q if q["kind"] != "known"]; Q = known[::12][:a.first - a.first // 3] + un[::7][:a.first // 3]
lines = [f"Rules: {a.rules}. Ollama {version}. Pass marks: 54 of 60 known answers right, 18 of 20 times \"not found\".", "",
         "| Model | Known answers right | Said \"not found\" when it should | Said it when it should not | Right language | First word, middle value | Slowest answer | Words a second | Memory | Pass |", "|---|---|---|---|---|---|---|---|---|---|"]
for model in a.models.split(","):
    run(model, Q, picked)
rows = []
for f in OUT.glob(f"*-{a.rules}.jsonl"):   # every model tested so far, also from earlier starts
    R = [json.loads(x) for x in f.read_text().splitlines()]; K = [r for r in R if r["kind"] == "known"]; U = [r for r in R if r["kind"] != "known"]; L = [r for r in R if r["language"]]
    if not K or not U:
        continue
    k, u = sum(r["right"] for r in K), sum(r["right"] for r in U); full = len(K) == 60 and len(U) == 20
    rows.append((k / len(K) + u / len(U), f"| {f.name.rsplit('-', 1)[0].replace('_', ':')} | {k} of {len(K)} | {u} of {len(U)} | {sum(r['says_unknown'] for r in K)} | {sum(r['language'] == r['lang'] for r in L)} of {len(L)} | {statistics.median(r['first_word'] for r in R):.1f} s | {max(r['seconds'] for r in R):.1f} s | "
                 f"{statistics.median(r['words_per_second'] for r in R):.0f} | {R[0]['memory_gb']} GB | {('yes' if k >= 54 and u >= 18 else 'no') if full else 'not finished'} |"))
lines += [x for _, x in sorted(rows, reverse=True)]
(OUT / f"table-{a.rules}.md").write_text("\n".join(lines) + "\n"); print("\n" + "\n".join(lines))
print("\nRead the answers by hand before choosing: results/models/*.jsonl")
