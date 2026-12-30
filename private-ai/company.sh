#!/usr/bin/env bash
# Office files and company sign-in. The assistant has no way to the internet from its first start. Run it only on a throwaway machine.
set -uo pipefail
if docker volume inspect private-ai_data >/dev/null 2>&1; then echo "This machine already ran one of the tests. Each script needs its own fresh machine."; exit 1; fi
cd "$(dirname "$0")"; mkdir -p results; exec > >(tee results/company-log.txt) 2>&1
export PORT=8443 BASE=https://assistant.test:8443 INTERNAL=true MODEL=${MODEL:-qwen3.5:2b} WEBUI_ADMIN_EMAIL=admin@ventidemo.example WEBUI_ADMIN_PASSWORD=$(openssl rand -hex 16) KC_BOOTSTRAP_ADMIN_USERNAME=directory-admin KC_BOOTSTRAP_ADMIN_PASSWORD=$(openssl rand -hex 16)
CS=$(openssl rand -hex 24)
printf 'WEBUI_ADMIN_EMAIL=%s\nWEBUI_ADMIN_PASSWORD=%s\nWEBUI_SECRET_KEY=%s\nOAUTH_CLIENT_SECRET=%s\n' "$WEBUI_ADMIN_EMAIL" "$WEBUI_ADMIN_PASSWORD" "$(openssl rand -hex 32)" "$CS" > secret.env
printf 'KC_BOOTSTRAP_ADMIN_USERNAME=%s\nKC_BOOTSTRAP_ADMIN_PASSWORD=%s\n' "$KC_BOOTSTRAP_ADMIN_USERNAME" "$KC_BOOTSTRAP_ADMIN_PASSWORD" > directory.env
python3 company/make_realm.py "$CS"; echo "127.0.0.1 assistant.test login.test" | sudo tee -a /etc/hosts >/dev/null
C="docker compose -f compose.yml -f company.yml"
$C pull -q assistant door directory 2>&1 | tail -2; docker compose build model 2>&1 | grep -E 'ERROR|version' | tail -3
for v in models data door; do docker volume create private-ai_$v >/dev/null; done
docker run -d --name load -v private-ai_models:/root/.ollama private-ai-model >/dev/null; sleep 5; for m in "$MODEL" bge-m3; do docker exec load ollama pull "$m" >/dev/null 2>&1 && echo "$m loaded"; done; docker stop load >/dev/null
$C up -d 2>&1 | tail -3
for i in $(seq 1 90); do curl -s -o /dev/null -w '%{http_code}' http://login.test:8080/realms/ventidemo/.well-known/openid-configuration | grep -q 200 && break; sleep 2; done; echo "directory answers"
$C cp door:/data/caddy/pki/authorities/local/root.crt ca.crt >/dev/null 2>&1; export CA=$PWD/ca.crt
for i in $(seq 1 150); do curl -s --cacert ca.crt -o /dev/null -w '%{http_code}' $BASE/health | grep -q 200 && break; sleep 2; done; echo "assistant answers"
pip install -q --break-system-packages playwright 2>&1 | tail -1; google-chrome --version
python3 setup.py || { $C logs assistant --tail 60; exit 1; }
echo; echo "== Company sign-in"; python3 company/sign_in.py || $C logs assistant --tail 50
echo; echo "== Office files, without the internet"; python3 company/files.py
echo; echo "== Errors in the log of the assistant"; $C logs assistant 2>&1 | grep -iE "oauth|back-channel|error" | grep -v "GET /\|POST /" | cut -c1-260 | tail -40
