"""How long do people wait when many ask at the same time?

    python3 crowd.py --base http://127.0.0.1:8000 --model NAME --people 20 --rounds 5

It talks to the model server directly (vLLM or Ollama, both understand /v1/chat/completions) with the same passages as compare.py,
so run compare.py once first, or copy its results/models/passages.json. In each round everyone asks a different question in the same second.
Pass mark: the first words within 5 seconds for 19 of 20.
"""
import argparse, json, pathlib, statistics, threading, time, urllib.request
from score import good

HERE = pathlib.Path(__file__).parent; OUT = HERE / "results" / "models"
p = argparse.ArgumentParser(); p.add_argument("--base", default="http://127.0.0.1:8000"); p.add_argument("--model", required=True); p.add_argument("--people", type=int, default=20)
p.add_argument("--rounds", type=int, default=5); p.add_argument("--name", default="crowd"); a = p.parse_args()
source = (HERE / "compare.py").read_text(); space = {}
exec(source[source.index("SYSTEM = ("):source.index("# What the assistant software")], space)   # the same instructions as in compare.py
Q = json.loads((HERE / "questions.json").read_text()); picked = json.loads((OUT / "passages.json").read_text()); rows = []; lock = threading.Lock()


def ask(q, start, number):
    ctx = "\n".join(f'<document id="{i}">\n{next((HERE / "docs").glob("*/" + n)).read_text().strip()}\n</document>' for i, n in enumerate(picked[q["id"]], 1))
    body = {"model": a.model, "stream": True, "temperature": 0, "max_tokens": 200, "stream_options": {"include_usage": True}, "chat_template_kwargs": {"enable_thinking": False},
            "messages": [{"role": "system", "content": space["SYSTEM"] + "\n\n" + space["STRICT"].format(ctx)}, {"role": "user", "content": q["question"]}]}
    start.wait(); t = time.time(); first = None; text = ""; words = 0; error = None
    try:
        with urllib.request.urlopen(urllib.request.Request(a.base + "/v1/chat/completions", json.dumps(body).encode(), {"Content-Type": "application/json"}), timeout=600) as r:
            for line in r:
                if not line.startswith(b"data: ") or b"[DONE]" in line:
                    continue
                d = json.loads(line[6:]); piece = (d.get("choices") or [{}])[0].get("delta", {}).get("content") or ""
                if piece and first is None:
                    first = time.time() - t
                text += piece; words = (d.get("usage") or {}).get("completion_tokens", words)
    except Exception as e:   # a refused or cut request counts as a failure, it is not hidden
        error = repr(e)[:200]
    with lock:
        rows.append({"round": number, "id": q["id"], "first_word": first, "seconds": time.time() - t, "words": words, "right": good(q, text), "error": error, "answer": text})


for n in range(a.rounds):
    start = threading.Event(); people = [threading.Thread(target=ask, args=(Q[(n * a.people + i) % len(Q)], start, n + 1)) for i in range(a.people)]
    [x.start() for x in people]; time.sleep(1); start.set(); [x.join() for x in people]
    R = [r for r in rows if r["round"] == n + 1]; ok = sum(r["first_word"] is not None and r["first_word"] <= 5 for r in R)
    print(f"round {n + 1}: first words within 5 s for {ok} of {len(R)}, slowest answer {max(r['seconds'] for r in R):.1f} s, failed {sum(bool(r['error']) for r in R)}", flush=True)
(OUT / f"{a.name}.json").write_text(json.dumps(rows, ensure_ascii=False, indent=1))
F = sorted(r["first_word"] for r in rows if r["first_word"] is not None); ok = sum(x <= 5 for x in F)
if F:
    print(f"RESULT {a.model}, {a.people} people, {a.rounds} rounds: {ok} of {len(rows)} within 5 s ({'pass' if ok >= 0.95 * len(rows) else 'fail'}), first words: middle {statistics.median(F):.1f} s, slowest {F[-1]:.1f} s, "
          f"right answers {sum(r['right'] for r in rows)} of {len(rows)}, failed {sum(bool(r['error']) for r in rows)}")
else:
    print("RESULT nobody got an answer:", rows[0]["error"])
