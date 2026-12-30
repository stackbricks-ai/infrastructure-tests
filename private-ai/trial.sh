#!/usr/bin/env bash
# First machine: default settings, then our settings, the safety tests, one hour of traffic, no internet, backup.
# Nothing is deleted here. Run it only on a throwaway machine.
set -uo pipefail
: "${BACKUP_KEY:?Set it first, for example with: export BACKUP_KEY=\$(openssl rand -hex 32)}"
if docker volume inspect private-ai_data >/dev/null 2>&1; then echo "This machine already ran one of the tests. Each script needs its own fresh machine."; exit 1; fi
cd "$(dirname "$0")"; mkdir -p results; export SHORT=${SHORT:-}   # SHORT=1 skips the default settings and the long rounds of questions
LOG=results/log${SHORT:+-short}.txt; : > $LOG; exec > >(tee -a $LOG) 2>&1
CAP=$(mktemp -d)   # traffic recordings stay outside the results folder
export PORT=8443 BASE=https://assistant.test:8443   # 443 is taken on the test machine
export MODEL=${MODEL:-qwen3.5:2b} WEBUI_ADMIN_EMAIL=admin@ventidemo.example WEBUI_ADMIN_PASSWORD=$(openssl rand -hex 16); MINUTES=${MINUTES:-60}
step(){ echo; echo "== $* ($(date -u +%H:%M:%S))"; }
wait_up(){ for i in $(seq 1 120); do curl -s -o /dev/null -w '%{http_code}' $2 "$1/health" 2>/dev/null | grep -q 200 && return 0; sleep 2; done; echo "NOT UP: $1"; docker compose logs --tail 40; return 1; }
subnet(){ docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}' "$1"; }
capture(){ N=$(subnet "$4"); sudo timeout "$3" tcpdump -i "$1" -U -w "$CAP/$2.pcap" "ip and src net $N and not dst net $N and not multicast and not dst host 255.255.255.255" >/dev/null 2>&1 & }
report(){
  sudo pkill -INT tcpdump; sleep 2; sudo chmod a+r "$CAP/$1.pcap"
  echo "packets to outside: $(tshark -r "$CAP/$1.pcap" 2>/dev/null | wc -l)"
  echo "names: $(tshark -r "$CAP/$1.pcap" -Y tls.handshake.extensions_server_name -T fields -e tls.handshake.extensions_server_name 2>/dev/null | sort | uniq -c | sort -rn | tr -s ' ' | tr '\n' ';')"
  echo "addresses: $(tshark -r "$CAP/$1.pcap" -T fields -e ip.dst -e tcp.dstport -e udp.dstport 2>/dev/null | sort | uniq -c | sort -rn | head -20 | tr -s ' \t' ' ' | tr '\n' ';')"
}

step "Machine"; nproc; free -g | sed -n 2p; df -h / | tail -1
printf 'WEBUI_ADMIN_EMAIL=%s\nWEBUI_ADMIN_PASSWORD=%s\nWEBUI_SECRET_KEY=%s\n' "$WEBUI_ADMIN_EMAIL" "$WEBUI_ADMIN_PASSWORD" "$(openssl rand -hex 32)" > secret.env; chmod 600 secret.env
grep -q assistant.test /etc/hosts || echo "127.0.0.1 assistant.test" | sudo tee -a /etc/hosts >/dev/null

step "Load the models, the only step that needs the internet"
docker compose pull -q assistant door 2>&1 | tail -2; docker pull -q alpine >/dev/null; docker pull -q curlimages/curl >/dev/null; docker compose build model 2>&1 | grep -E 'ollama|ERROR|version' | tail -4
for v in models data door; do docker volume create private-ai_$v >/dev/null; done
docker run -d --name load -v private-ai_models:/root/.ollama private-ai-model >/dev/null; sleep 5
for m in "$MODEL" bge-m3; do docker exec load ollama pull "$m" >/dev/null 2>&1 && echo "$m loaded"; done
docker exec load ollama list; docker exec load ollama --version; docker stop load >/dev/null
docker images --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}'; df -h / | tail -1

if [ -z "$SHORT" ]; then
step "A. Default settings with the audit log switched on: what goes outside, and is a question logged?"
docker network create -o com.docker.network.bridge.name=br-default default-test >/dev/null
docker run -d --name d-model --network default-test --network-alias model -v private-ai_models:/root/.ollama private-ai-model >/dev/null
capture br-default default-traffic 1200 default-test
docker run -d --name d-assistant --network default-test -p 127.0.0.1:3000:8080 -e OLLAMA_BASE_URL=http://model:11434 -e WEBUI_ADMIN_EMAIL -e WEBUI_ADMIN_PASSWORD -e AUDIT_LOG_LEVEL=REQUEST ghcr.io/open-webui/open-webui:v0.14.3 >/dev/null
wait_up http://127.0.0.1:3000 "" && BASE=http://127.0.0.1:3000 python3 - <<'P'
import os
from site_client import HERE, call, chat, login, upload
t = login(os.environ["WEBUI_ADMIN_EMAIL"], os.environ["WEBUI_ADMIN_PASSWORD"])
for p in ("/api/config", "/api/version/updates", "/api/models"):
    print(p, call("GET", p, t)[0])
f = upload(t, HERE / "docs/general/g01.md"); print("document uploaded")
s, _, a, n, sec = chat(t, os.environ["MODEL"], "MARKERQUESTION Cât este diurna în țară?", [{"type": "file", "id": f}])
print("question", s, n, sec, "s", a[:80])
print("sign-up open to anyone:", call("POST", "/api/v1/auths/signup", None, {"name": "x", "email": "x@x.example", "password": "Abcdefgh123456"})[0])
P
sleep 120; report default-traffic
echo "question found in the audit log: $(docker exec d-assistant sh -c 'grep -c MARKERQUESTION /app/backend/data/audit.log' 2>/dev/null) lines, of $(docker exec d-assistant sh -c 'wc -l < /app/backend/data/audit.log' 2>/dev/null) in the log"
docker stop d-assistant d-model >/dev/null
fi

step "B. Our settings, with the internet still open"
export INTERNAL=false; docker compose up -d 2>&1 | tail -4; sleep 3
# Our own attempt to reach the model from the front network, before the recording starts
MIP=$(docker inspect -f '{{(index .NetworkSettings.Networks "private-ai_inside").IPAddress}}' private-ai-model-1)
probe(){ docker run --rm --network "private-ai_$1" curlimages/curl -s -m 8 -o /dev/null -w '%{http_code}' "http://$MIP:11434/api/tags" 2>/dev/null; }
for i in $(seq 1 30); do [ "$(probe inside)" = 200 ] && break; sleep 2; done
echo "model reached from its own network: $(probe inside), from the front network: $(probe front)  (000 means not reachable)"
capture br-inside our-traffic 14000 private-ai_inside; capture br-front door-traffic 14000 private-ai_front; T0=$(date +%s)
sleep 8; docker compose cp door:/data/caddy/pki/authorities/local/root.crt ca.crt >/dev/null 2>&1; export CA=$PWD/ca.crt
wait_up https://assistant.test:$PORT "--cacert ca.crt" || exit 1
python3 setup.py || { docker compose logs assistant --tail 60; exit 1; }
echo "ports open to the outside: $(docker ps --format '{{.Names}} {{.Ports}}' | tr '\n' ';')"
step "Twenty attempts"; python3 safety.py safety
step "People who move or leave"; python3 people.py
step "Questions until $MINUTES minutes of traffic are recorded"; LEFT=$(( MINUTES - ($(date +%s)-T0)/60 )); [ -z "$SHORT" ] && [ $LEFT -gt 0 ] && python3 questions.py hour "$LEFT"
echo "recorded for $(( ($(date +%s)-T0)/60 )) minutes"; echo "assistant and model:"; report our-traffic; echo "front door:"; report door-traffic
step "Audit log"; docker compose cp assistant:/app/backend/data/audit.log audit.log >/dev/null 2>&1; python3 - <<'P'
import collections, json, os
rows = []
for l in open("audit.log"):
    try:
        r = json.loads(l); rows.append(r["record"].get("extra", r) if "record" in r else r)
    except json.JSONDecodeError:
        pass
usage = [r for r in rows if "model_usage" in json.dumps(r)]; c = [r for r in rows if "chat/completions" in str(r.get("request_uri")) and r not in usage]
print("entries", len(rows), "| use of the model", len(usage), "| questions", len(c), "| with a person", sum(bool((r.get("user") or {}).get("email")) for r in c),
      "| with the question text", sum("content" in str(r.get("request_object")) for r in c), "| naming a source file", sum(".md" in str(r.get("response_object")) for r in c),
      "| refused requests logged", sum(str(r.get("response_status_code")) in ("400", "401", "403", "404") for r in rows))
print("people:", dict(collections.Counter((r.get("user") or {}).get("email") for r in c)))
U = json.load(open("state.json"))["users"]; text = open("audit.log").read()
print("passwords of the staff in the log:", sum(U[u]["password"] in text for u in U))
if not os.environ.get("SHORT"):
    json.dump(c[-1:], open("results/audit-example.json", "w"), ensure_ascii=False, indent=1)
P

if [ -z "$SHORT" ]; then
step "The same questions with the instruction that comes with the software"
docker compose -f compose.yml -f default-instruction.yml up -d assistant 2>&1 | tail -1; sleep 5; wait_up https://assistant.test:$PORT "--cacert ca.crt" || exit 1
python3 questions.py default-instruction 0
fi

step "C. Internet cut off"
docker compose down 2>&1 | tail -1; export INTERNAL=true; docker compose up -d 2>&1 | tail -4; wait_up https://assistant.test:$PORT "--cacert ca.crt" || exit 1
for c in assistant model; do echo "$c reaches the internet: $(docker compose exec -T $c bash -c 'timeout 6 bash -c "</dev/tcp/1.1.1.1/443" 2>/dev/null && echo yes || echo no')"; done
python3 questions.py offline 0 6; python3 safety.py safety-offline

step "D. Backup"
t=$(date +%s); docker compose stop assistant >/dev/null 2>&1; mkdir -p backup
docker run --rm -v private-ai_data:/d:ro -v private-ai_door:/c:ro -v "$PWD/backup":/b alpine sh -c 'tar czf /b/data.tgz -C /d --exclude=./cache . && tar czf /b/door.tgz -C /c .'
docker compose start assistant >/dev/null 2>&1; echo "assistant stopped for the copy: $(( $(date +%s)-t )) seconds"
sudo chown -R "$USER" backup; tar cz secret.env state.json ca.crt backup | openssl enc -aes-256-cbc -pbkdf2 -salt -pass "pass:$BACKUP_KEY" -out backup.enc; ls -la backup.enc
step "End"
