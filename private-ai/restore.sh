#!/usr/bin/env bash
# Second machine: nothing on it but Docker, this folder, the encrypted backup and its key.
set -uo pipefail
: "${BACKUP_KEY:?Set it to the key that trial.sh used}"
if docker volume inspect private-ai_data >/dev/null 2>&1; then echo "This machine already ran one of the tests. Each script needs its own fresh machine."; exit 1; fi
cd "$(dirname "$0")"; mkdir -p results; exec > >(tee results/restore-log.txt) 2>&1
export PORT=8443 BASE=https://assistant.test:8443   # 443 is taken on the test machine
export MODEL=${MODEL:-qwen3.5:2b}; T0=$(date +%s); el(){ echo "$(( $(date +%s)-T0 )) s: $*"; }
openssl enc -d -aes-256-cbc -pbkdf2 -pass "pass:$BACKUP_KEY" -in backup.enc | tar xz && el "backup opened"
set -a; . ./secret.env; set +a
echo "127.0.0.1 assistant.test" | sudo tee -a /etc/hosts >/dev/null
docker compose pull -q assistant door 2>&1 | tail -2; docker pull -q alpine >/dev/null; docker compose build model 2>&1 | grep -E 'ollama|ERROR|version' | tail -4; el "programs downloaded"
for v in models data door; do docker volume create private-ai_$v >/dev/null; done; docker run -d --name load -v private-ai_models:/root/.ollama private-ai-model >/dev/null; sleep 5
for m in "$MODEL" bge-m3; do docker exec load ollama pull "$m" >/dev/null 2>&1; done; docker stop load >/dev/null; el "models downloaded"
docker run --rm -v private-ai_data:/d -v private-ai_door:/c -v "$PWD/backup":/b:ro alpine sh -c 'tar xzf /b/data.tgz -C /d && tar xzf /b/door.tgz -C /c'
INTERNAL=true docker compose up -d 2>&1 | tail -3
export CA=$PWD/ca.crt; for i in $(seq 1 150); do curl -s --cacert ca.crt -o /dev/null -w '%{http_code}' https://assistant.test:$PORT/health | grep -q 200 && break; sleep 2; done; el "assistant is up"
python3 questions.py restored 0 6; el "first questions answered"
python3 safety.py safety-restored
python3 - <<'P'
import json
from site_client import call, login
S = json.load(open("state.json")); t = login(S["users"]["elena"]["email"], S["users"]["elena"]["password"]); n = 0
for f in S["files"].values():
    s, x = call("GET", f"/api/v1/files/{f}/data/content", t); n += s == 200 and "Ventidemo" in x
print("documents readable after the restore:", n, "of", len(S["files"])); print("manager's old chat:", call("GET", f"/api/v1/chats/{S['elena_chat']}", t)[0])
P
el "all checks done"
