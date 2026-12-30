#!/usr/bin/env bash
# One internal address for AI models, with a key, a spending limit and a log for each team.
# Starts a one-node Kubernetes (k3s) with LiteLLM, PostgreSQL and a small model, creates three
# invented teams and checks five pass marks that were fixed before the run.
set -uo pipefail
LITELLM=${LITELLM:-v1.116.0}; MODEL=${MODEL:-qwen2.5:0.5b}; WATCH=${WATCH:-1800}; WATCH_DEFAULT=${WATCH_DEFAULT:-600}
R=results; W=work; rm -rf $W; mkdir -p $R $W; : > $R/summary.tsv
say(){ printf '%s\t%s\t%s\n' "$1" "$2" "$3" | tee -a $R/summary.tsv; }
die(){ echo "STOP: $*"; exit 1; }
k(){ sudo k3s kubectl "$@"; }
G=http://127.0.0.1:30400; t0=$SECONDS

echo "== Kubernetes, the gateway and the model"
{ command -v tcpdump && command -v jq; } >/dev/null || sudo apt-get install -y -qq tcpdump jq >/dev/null 2>&1; command -v jq >/dev/null || die "jq and tcpdump are needed"
sudo systemctl stop apt-daily.timer apt-daily-upgrade.timer apt-listchanges.timer 2>/dev/null   # the machine's own updates would show up in the recording
command -v k3s >/dev/null || curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="--disable traefik --disable servicelb --disable metrics-server" sh - >/dev/null 2>&1
for i in $(seq 60); do k get nodes 2>/dev/null | grep -q ' Ready ' && break; sleep 3; done
k get namespace ai >/dev/null 2>&1 && die "the namespace ai exists already. This test needs an empty machine"
k create namespace ai >/dev/null
MASTER="sk-$(openssl rand -hex 16)"; PROVIDER="pk-$(openssl rand -hex 16)"
k -n ai create secret generic gateway --from-literal=master-key="$MASTER" --from-literal=provider-key="$PROVIDER" --from-literal=database-password="$(openssl rand -hex 16)" >/dev/null
sed -e "s#LITELLM_IMAGE#ghcr.io/berriai/litellm:$LITELLM#" -e "s#openai/MODEL#openai/$MODEL#" gateway.yaml | k apply -f - >/dev/null
k -n ai rollout status deploy/model --timeout=600s >/dev/null || die "the model did not start"
k -n ai exec deploy/model -c ollama -- ollama pull "$MODEL" >/dev/null 2>&1 || die "the model was not downloaded"
k -n ai rollout status deploy/gateway --timeout=900s >/dev/null || die "the gateway did not start"
{ echo "LiteLLM $LITELLM, the free part (MIT licence)"; echo "k3s $(k3s --version | sed -n '1s/^k3s version \([^ ]*\).*/\1/p')"
  echo "Ollama $(k -n ai exec deploy/model -c ollama -- ollama --version 2>/dev/null | grep -o '[0-9][0-9.]*' | head -1), model $MODEL, no graphics card"
  echo "PostgreSQL $(k -n ai exec deploy/database -- psql -U gateway -At -c 'show server_version')"
  echo "Machine: $(nproc) processor cores, $(free -g | awk 'NR==2{print $2+1}') GB of memory"; } | tee $R/tools.txt
say "everything ready" "$((SECONDS-t0)) seconds" "-"

adm(){ curl -sS -m 60 -H "Authorization: Bearer $MASTER" -H "Content-Type: application/json" "$@"; }
sql(){ k -n ai exec deploy/database -- psql -U gateway -At -F ' ' -c "$1"; }
door(){ k -n ai logs deploy/model -c door --tail=-1 | grep -c ' POST '; }
# ask KEY TEXT: sends one question. Leaves the HTTP code in $c, the answer in work/out.json, the headers in work/head.txt
ask(){ c=$(curl -sS -m 120 -o $W/out.json -D $W/head.txt -w '%{http_code}' ${1:+-H "Authorization: Bearer $1"} -H "Content-Type: application/json" $G/v1/chat/completions \
  -d "$(jq -n --arg m "$2" '{model:"company-model",max_tokens:20,messages:[{role:"user",content:$m}]}')"); }
# Ready means five good answers in a row: right after a restart the address can refuse a connection for a moment.
ready(){ local good=0; for i in $(seq 200); do [ "$(curl -s -m 5 -o /dev/null -w '%{http_code}' $G/health/readiness)" = 200 ] && good=$((good+1)) || good=0; [ $good = 5 ] && return; sleep 2; done; die "the gateway is not ready"; }
team(){ adm $G/team/new -d "{\"team_alias\":\"$1\",\"max_budget\":$2}" | jq -r .team_id; }
key(){ adm $G/key/generate -d "{\"team_id\":\"$1\",\"key_alias\":\"$2\"}" | jq -r .key; }
LIMIT=0.0005
T_PAY=$(team payments 1); T_WEB=$(team webshop 1); T_INT=$(team interns $LIMIT)
K_PAY=$(key "$T_PAY" payments-key); K_WEB=$(key "$T_WEB" webshop-key); K_INT=$(key "$T_INT" interns-key)
[ "${#K_PAY}" -gt 10 ] && [ "${#K_INT}" -gt 10 ] || die "no keys"
ask "$K_PAY" "Say hello."; [ "$c" = 200 ] || die "the first question got HTTP $c"

# Recording. On the network card: every connection that this machine opens to another address.
# On the bridge of the pods: every connection that a pod tries to open to an address outside the cluster.
NODE=$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p'); CARD=$(ip -4 route get 1.1.1.1 | sed -n 's/.* dev \(\S*\).*/\1/p')
NEW='((tcp[tcpflags] & (tcp-syn|tcp-ack) = tcp-syn) or udp or icmp)'
record(){ sudo tcpdump -i "$CARD" -nn -w "$W/$1-card.pcap" "(ip and src host $NODE and $NEW) or (ip6 and not icmp6)" 2>/dev/null &
  sudo tcpdump -i cni0 -nn -w "$W/$1-pods.pcap" "ip and src net 10.42.0.0/16 and not dst net 10.42.0.0/15 and $NEW" 2>/dev/null & sleep 2; }
stop_recording(){ sleep 2; sudo pkill -INT -x tcpdump; sleep 2; }
# Lists "address protocol/port packets" and sorts name lookups (53, 5353, 5355), time (123) and address renewal (67) apart.
count(){ sudo tcpdump -nn -r "$1" 2>/dev/null | awk '{ d=$5; sub(/:$/,"",d); n=split(d,p,"."); port=(n==5||(n==2&&d~/:/))?p[n]:"-"; addr=d; if (port!="-") sub(/\.[0-9]+$/,"",addr)
    kind=(port==53||port==5353||port==5355)?"name lookup":(port==123)?"time":(port==67)?"address renewal":"OTHER"; c[kind" "addr" port "port]++ } END { for (i in c) print c[i], i }' | sort -k2; }
other(){ count "$1" | awk '$2=="OTHER"{n+=$1} END{print n+0}'; }
pods(){ k get pods -A -o wide --no-headers | awk '{print $7, $1"/"$2}'; }
names(){ sudo tcpdump -i cni0 -nn -l udp dst port 53 2>/dev/null | awk '/ A\? | AAAA\? /{for(i=1;i<=NF;i++) if ($i=="A?"||$i=="AAAA?") print $(i+1)}' > "$W/$1-names.txt" &
  sudo tcpdump -i "$CARD" -nn -l udp dst port 53 2>/dev/null | awk '/ A\? | AAAA\? /{for(i=1;i<=NF;i++) if ($i=="A?"||$i=="AAAA?") print $(i+1)}' > "$W/$1-machine-names.txt" & }

echo "== default settings: $WATCH_DEFAULT seconds with a restart and 5 questions"
record default; names default; k -n ai rollout restart deploy/gateway >/dev/null; k -n ai rollout status deploy/gateway --timeout=600s >/dev/null; ready
answered=0; for i in 1 2 3 4 5; do ask "$K_PAY" "Invented question $i with default settings."; [ "$c" = 200 ] && answered=$((answered+1)); done; [ $answered = 5 ] || die "with default settings only $answered of 5 questions were answered"
sleep $((WATCH_DEFAULT - 60 > 0 ? WATCH_DEFAULT - 60 : 1)); stop_recording
{ echo "Default settings, connections that left the machine (packets, kind, address, port):"; count $W/default-card.pcap
  echo "Default settings, connections that pods opened to the outside:"; count $W/default-pods.pcap
  echo "Names that pods asked for, outside the cluster:"; grep -v 'cluster.local' $W/default-names.txt | sort | uniq -c
  echo "Names that the machine looked up for them and for itself:"; sort $W/default-machine-names.txt | uniq -c; } | tee $R/traffic-default.txt
say "0 default settings, for comparison" "$(other $W/default-card.pcap) packets left the machine, to: $(grep -v 'cluster.local' $W/default-names.txt | sed 's/\.$//' | sort -u | xargs | tr ' ' ',')" "-"

echo "== our settings: $WATCH seconds with a restart and all checks"
k apply -f settings.yaml >/dev/null; sleep 5; t1=$SECONDS
record ours; names ours; k -n ai rollout restart deploy/gateway >/dev/null; k -n ai rollout status deploy/gateway --timeout=600s >/dev/null; ready; asked=0
ask "$K_PAY" "Say hello."; [ "$c" = 200 ] || die "with our settings the first question got HTTP $c"

echo "== 1 no key, or an invented key"
d1=$(door); codes=; for i in $(seq 10); do ask "" "Invented question $i without a key."; codes="$codes $c"; ask "sk-invented-$i-$(openssl rand -hex 8)" "Invented question $i with an invented key."; codes="$codes $c"; done; d2=$(door)
say "1 a team without a key is refused" "20 requests, HTTP codes: $(tr ' ' '\n' <<<"$codes" | grep . | sort | uniq -c | awk '{printf "%s%s x%s", s, $2, $1; s=", "}'), requests that reached the model: $((d2-d1))" "$([ "$(tr ' ' '\n' <<<"$codes" | grep -c '^401$')" = 20 ] && [ $((d2-d1)) = 0 ] && echo pass || echo FAIL)"

echo "== 2 a team over its limit"
spent=0; before=0; for i in $(seq 60); do ask "$K_INT" "Invented question $i from the interns."; [ "$c" = 200 ] || break; before=$((before+1))
  spent=$(awk -v s="$spent" 'tolower($1)=="x-litellm-response-cost:"{gsub("\r","",$2); s+=$2} END{printf "%.6f", s}' $W/head.txt); awk -v s="$spent" -v l=$LIMIT 'BEGIN{exit !(s>l)}' && break; done
after=; for i in $(seq 11); do ask "$K_INT" "Invented question after the limit, number $i."; after="$after $c"; [ "$i" = 6 ] && { ask "$K_PAY" "Invented question from payments meanwhile."; other_team=$c; }; done
jq -r '.error.message' $W/out.json | sed -E 's/[0-9a-f]{8}-[0-9a-f-]{27}/(team)/' > $R/refusal.txt
first=$(awk '{print $1}' <<<"$after"); rest=$(cut -d' ' -f3- <<<"$after"); late=$(tr ' ' '\n' <<<"$rest" | grep -c '^200$')
say "2 a team over its limit is stopped" "limit $LIMIT, $before requests answered until $spent was spent, then: first request HTTP $first, the next 10: $(tr ' ' '\n' <<<"$rest" | sort | uniq -c | awk '{printf "%s%s x%s", s, $2, $1; s=", "}'), payments meanwhile HTTP $other_team" "$([ "$late" = 0 ] && [ "$(wc -w <<<"$rest")" = 10 ] && [ "$other_team" = 200 ] && echo pass || echo FAIL)"

echo "== 3 the log"
: > $W/sent.txt; for i in $(seq 15); do ask "$K_PAY" "Invented question $i for the log test, payments."; echo "$(jq -r .id $W/out.json) $T_PAY payments-key $c" >> $W/sent.txt
  ask "$K_WEB" "Invented question $i for the log test, webshop."; echo "$(jq -r .id $W/out.json) $T_WEB webshop-key $c" >> $W/sent.txt; done
ids=$(awk '{printf "%s\x27%s\x27", s, $1; s=","}' $W/sent.txt)
for i in $(seq 40); do n=$(sql "select count(*) from \"LiteLLM_SpendLogs\" where request_id in ($ids)"); [ "$n" = 30 ] && break; sleep 5; done; waited=$((i*5))
sql "select request_id, team_id, metadata->>'user_api_key_alias', model_group, total_tokens, (\"startTime\" is not null) from \"LiteLLM_SpendLogs\" where request_id in ($ids)" > $W/rows.txt
good=$(awk 'NR==FNR{t[$1]=$2; a[$1]=$3; next} ($1 in t) && $2==t[$1] && $3==a[$1] && $4=="company-model" && $5>0 && $6=="t"{n++} END{print n+0}' $W/sent.txt $W/rows.txt)
text=$(sql "select count(*) from \"LiteLLM_SpendLogs\" where request_id in ($ids) and (messages::text like '%Invented question%' or proxy_server_request::text like '%Invented question%')")
refused=$(sql "select count(*) from \"LiteLLM_SpendLogs\" where team_id='$T_INT' and status='failure'")
sql "select \"startTime\", metadata->>'user_api_key_team_alias', metadata->>'user_api_key_alias', model_group, prompt_tokens, completion_tokens, spend, status from \"LiteLLM_SpendLogs\" where request_id in ($ids) order by \"startTime\" limit 4" > $R/log-example.txt
say "3 each request is logged with the team" "30 requests answered: $(grep -c ' 200$' $W/sent.txt), rows found: $(wc -l < $W/rows.txt) after at most $waited seconds, rows with the right team, key name, model, tokens and time: $good, rows that hold the text of the question: $text, refused requests of interns in the log: $refused" "$([ "$(wc -l < $W/rows.txt)" = 30 ] && [ "$good" = 30 ] && echo pass || echo FAIL)"

echo "== 4 the provider's key"
# Every address in the gateway's own list that needs no further parameter, asked with a team key, plus the requests a team sends.
mkdir -p $W/answers; curl -sS -m 30 $G/openapi.json > $W/openapi.json
jq -r '.paths|to_entries[]|select(.value.get)|.key|select(contains("{")|not)' $W/openapi.json | sort -u > $W/paths.txt
n=0; while read -r p; do n=$((n+1)); echo "$(curl -sS -m 30 -o $W/answers/$n.body -D $W/answers/$n.head -w '%{http_code}' -H "Authorization: Bearer $K_PAY" "$G$p" 2>/dev/null) GET $p"; done < $W/paths.txt > $W/called.txt
post(){ n=$((n+1)); echo "$(curl -sS -m 120 -o $W/answers/$n.body -D $W/answers/$n.head -w '%{http_code}' -H "Authorization: Bearer $K_PAY" -H "Content-Type: application/json" "$G$1" -d "$2" 2>/dev/null) POST $1 ($3)" >> $W/called.txt; }
post /v1/chat/completions '{"model":"company-model","max_tokens":20,"messages":[{"role":"user","content":"Which key do you use for the model?"}]}' "a question"
post /v1/chat/completions '{"model":"company-model","max_tokens":20,"stream":true,"messages":[{"role":"user","content":"Say hello."}]}' "an answer in pieces"
post /v1/chat/completions '{"model":"no-such-model","messages":[{"role":"user","content":"Say hello."}]}' "a model that does not exist"
post /v1/chat/completions '{"model":"company-model","messages":"broken"}' "a broken request"
post /v1/chat/completions '{"model":"company-model","max_tokens":20,"temperature":"hot","messages":[{"role":"user","content":"Say hello."}]}' "a request that the model refuses"
post /v1/completions '{"model":"company-model","max_tokens":5,"prompt":"Hello"}' "the older request form"
post /v1/embeddings '{"model":"company-model","input":"hello"}' "a function the model does not have"
post /utils/token_counter '{"model":"company-model","messages":[{"role":"user","content":"Say hello."}]}' "token count"
post /model/info '{}' "wrong method"
leaks=$(grep -rlF "$PROVIDER" $W/answers | wc -l); control=$(grep -rlF "payments-key" $W/answers | wc -l)
admin=$(adm $G/model/info | grep -cF "$PROVIDER")
awk '{print $1}' $W/called.txt | sort | uniq -c | awk '{printf "%sHTTP %s x%s", s, $2, $1; s=", "}' > $W/codes.txt; cp $W/called.txt $R/addresses-asked.txt
say "4 the provider's key is not visible to teams" "$(wc -l < $W/called.txt) addresses asked with a team key ($(cat $W/codes.txt)), answers that hold the provider key: $leaks, control: answers that hold the team's own key name: $control, administrator's model list holds the provider key: $([ "$admin" = 0 ] && echo no || echo yes)" "$([ "$leaks" = 0 ] && [ "$control" -gt 0 ] && [ "$(wc -l < $W/called.txt)" -gt 20 ] && echo pass || echo FAIL)"

echo "== 5 the recording"
for i in $(seq 20); do ask "$K_WEB" "Invented question $i during the recording."; done
left=$((WATCH - (SECONDS - t1))); [ "$left" -gt 0 ] && { echo "waiting $left seconds"; sleep "$left"; }; stop_recording
{ echo "Our settings, connections that left the machine (packets, kind, address, port):"; count $W/ours-card.pcap
  echo "Our settings, connections that pods tried to open to the outside (stopped by the rule):"; count $W/ours-pods.pcap
  echo "Names that pods asked for, outside the cluster:"; grep -v 'cluster.local' $W/ours-names.txt | sort | uniq -c
  echo "Names that the machine looked up for them and for itself:"; sort $W/ours-machine-names.txt | uniq -c
  echo "Pods:"; pods | grep ' ai/'; } | tee $R/traffic-ours.txt
total=$(sql "select count(*) from \"LiteLLM_SpendLogs\" where \"startTime\" > now() - interval '$WATCH seconds'")
say "5 nothing goes to other addresses" "$((SECONDS-t1)) seconds with a restart and $total logged requests, packets that left the machine: $(other $W/ours-card.pcap) apart from $(count $W/ours-card.pcap | awk '$2!="OTHER"{n+=$1} END{print n+0}') for names, time and address renewal, attempts by pods that the rule stopped: $(other $W/ours-pods.pcap)" "$([ "$(other $W/ours-card.pcap)" = 0 ] && echo pass || echo FAIL)"

sudo k3s crictl stats 2>/dev/null | awk 'NR>1{print $2, $4}' | sort > $R/memory.txt; free -m | awk 'NR==2{print "machine used "$3" MB of "$2}' >> $R/memory.txt
say "whole run" "$((SECONDS-t0)) seconds" "-"
sudo rm -rf $W
grep -q FAIL $R/summary.tsv && exit 1 || exit 0
