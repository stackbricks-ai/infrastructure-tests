#!/usr/bin/env bash
# Starts a GitLab server of our own and sends releases through it: one with outdated
# components, one with updated components, and several attempts to get around the rules.
set -uo pipefail
R=results; W=work; rm -rf $W; mkdir -p $R $W; : > $R/summary.tsv
say(){ printf '%s\t%s\t%s\n' "$1" "$2" "$3" | tee -a $R/summary.tsv; }
ok(){ [ "$1" = "$2" ] && echo pass || echo FAIL; }
die(){ echo "STOP: $*"; docker logs --tail 40 gitlab 2>&1 | tail -40; exit 1; }
API=http://gitlab.local/api/v4; t0=$SECONDS
grep -q gitlab.local /etc/hosts || echo '127.0.0.1 gitlab.local' | sudo tee -a /etc/hosts >/dev/null
ROOT="glpat-$(openssl rand -hex 10)"; PASS="$(openssl rand -base64 24)"

echo "== start GitLab"
docker network create gl >/dev/null
docker run -d --name gitlab --hostname gitlab.local --network gl --shm-size 256m -p 80:80 \
  -e GITLAB_ROOT_PASSWORD="$PASS" -e GITLAB_OMNIBUS_CONFIG="external_url 'http://gitlab.local'; puma['worker_processes']=0; sidekiq['concurrency']=5; prometheus_monitoring['enable']=false; registry['enable']=false; gitlab_kas['enable']=false" \
  gitlab/gitlab-ce:latest >/dev/null || die "GitLab did not start"
cp "$(command -v cosign)" tools/cosign && docker build -q -t demo-tools:1 tools >/dev/null || die "tools image"; rm -f tools/cosign
for i in $(seq 120); do [ "$(curl -s -o /dev/null -w '%{http_code}' http://gitlab.local/users/sign_in)" = 200 ] && break; sleep 5; done
[ "$i" -lt 120 ] || die "GitLab not ready"
docker exec gitlab gitlab-rails runner "t=User.find_by_username('root').personal_access_tokens.create(scopes: ['api'], name: 'demo', expires_at: 2.days.from_now); t.set_token('$ROOT'); t.save!" || die "token"
api(){ local tok=$1 m=$2 p=$3; shift 3; curl -sS -X "$m" -H "PRIVATE-TOKEN: $tok" "$API$p" "$@"; }
code(){ local tok=$1 m=$2 p=$3; shift 3; curl -sS -o $W/last.json -w '%{http_code}' -X "$m" -H "PRIVATE-TOKEN: $tok" "$API$p" "$@"; }
{ echo "GitLab $(api "$ROOT" GET /version | jq -r .version), Community Edition"; for t in syft grype; do docker run --rm demo-tools:1 $t version | sed -n "s/^Version: */$t /p"; done; cosign version 2>&1 | sed -n 's/^GitVersion: */cosign /p'; } | tee $R/tools.txt
say "GitLab ready" "$((SECONDS-t0)) seconds" "-"; t1=$SECONDS

echo "== project, people, rules"
ID=$(api "$ROOT" POST /projects -d name=export-tool -d visibility=private -d default_branch=main | jq -r .id); [ "$ID" != null ] || die project
DEVID=$(api "$ROOT" POST /users -d username=developer -d name=Developer -d email=developer@example.test --data-urlencode "password=$(openssl rand -base64 24)" -d skip_confirmation=true | jq -r .id)
DEV=$(api "$ROOT" POST "/users/$DEVID/personal_access_tokens" -d name=demo -d 'scopes[]=api' -d "expires_at=$(date -d '+2 days' +%F)" | jq -r .token)
api "$ROOT" POST "/projects/$ID/members" -d user_id="$DEVID" -d access_level=30 | jq -c '{username,access_level}'
api "$ROOT" POST "/projects/$ID/protected_tags" -d 'name=v*' -d create_access_level=40 | jq -c '{name,create_access_levels:[.create_access_levels[].access_level_description]}'
export COSIGN_PASSWORD="$(openssl rand -hex 16)"; ( cd $W && cosign generate-key-pair >/dev/null 2>&1 )
api "$ROOT" POST "/projects/$ID/variables" -d key=SIGNING_KEY --data-urlencode "value@$W/cosign.key" -d variable_type=file -d protected=true | jq -c '{key,variable_type,protected}'
api "$ROOT" POST "/projects/$ID/variables" -d key=COSIGN_PASSWORD -d "value=$COSIGN_PASSWORD" -d protected=true -d masked=true | jq -c '{key,masked,protected}'
RT=$(api "$ROOT" POST /user/runners -d runner_type=project_type -d project_id="$ID" -d run_untagged=true | jq -r .token)
docker run -d --name runner --network gl -v /var/run/docker.sock:/var/run/docker.sock gitlab/gitlab-runner:latest >/dev/null
docker exec runner gitlab-runner register --non-interactive --url http://gitlab.local --token "$RT" --executor docker --docker-image demo-tools:1 --docker-pull-policy if-not-present --docker-network-mode gl --docker-volumes /var/run/docker.sock:/var/run/docker.sock 2>&1 | tail -2

G=$W/repo; cp -r app $G; git -C $G init -qb main; git -C $G config user.name demo; git -C $G config user.email demo@example.test
git -C $G remote add origin "http://root:$ROOT@gitlab.local/root/export-tool.git"
pipe(){ # $1 = ref; waits until the pipeline stops or waits for a person
  local p s; for i in $(seq 30); do p=$(api "$ROOT" GET "/projects/$ID/pipelines?ref=$1" | jq -r '.[0].id // empty'); [ -n "$p" ] && break; sleep 2; done
  for i in $(seq 400); do s=$(api "$ROOT" GET "/projects/$ID/pipelines/$p" | jq -r .status); case $s in success|failed|manual|canceled|skipped) break;; esac; sleep 3; done; echo "$p $s"; }
jobs(){ api "$ROOT" GET "/projects/$ID/pipelines/$1/jobs?include_retried=false&per_page=50" | jq -r '[.[]|"\(.name) \(.status)"]|sort|join(", ")'; }
job(){ api "$ROOT" GET "/projects/$ID/pipelines/$1/jobs?per_page=50" | jq -r ".[]|select(.name==\"$2\")|.id"; }
packages(){ api "$ROOT" GET "/projects/$ID/packages" | jq length; }
findings(){ api "$ROOT" GET "/projects/$ID/jobs/$(job "$1" check)/artifacts/scan.json" | jq '.matches|length'; }

echo "== 1 outdated components"
git -C $G add -A && git -C $G commit -qm "Version 1.0.0" && git -C $G push -q origin main && git -C $G tag v1.0.0 && git -C $G push -q origin v1.0.0
read -r P S < <(pipe v1.0.0); J=$(jobs "$P"); F=$(findings "$P"); echo "$J"
say "1 outdated components" "check $S, $F findings, $(packages) packages published" "$(grep -q 'check failed' <<<"$J" && ! grep -q 'sign success' <<<"$J" && [ "$(packages)" = 0 ] && echo 'pass, release stopped' || echo FAIL)"

echo "== 2 updated components"
( cd $G && npm pkg set version=1.0.1 dependencies.lodash=4.18.1 dependencies.minimist=1.2.8 >/dev/null && npm install --package-lock-only --silent && mv Dockerfile.lean Dockerfile && git add -A && git commit -qm "Version 1.0.1" && git push -q origin main && git tag v1.0.1 && git push -q origin v1.0.1 )
read -r P S < <(pipe v1.0.1); J=$(jobs "$P"); F=$(findings "$P"); echo "$J"
say "2 updated components, before approval" "pipeline $S, $F findings, $(packages) packages published" "$([ "$S" = manual ] && [ "$(packages)" = 0 ] && echo 'pass, waits for a person' || echo FAIL)"
SJ=$(job "$P" sign)
c=$(code "$DEV" POST "/projects/$ID/jobs/$SJ/play"); say "3 developer presses the sign button" "HTTP $c" "$([ "${c:0:1}" = 4 ] && echo 'pass, refused' || echo FAIL)"
c=$(code "$ROOT" POST "/projects/$ID/jobs/$SJ/play"); sleep 5; read -r P S < <(pipe v1.0.1); J=$(jobs "$P"); echo "$J"
say "4 maintainer approves" "HTTP $c, pipeline $S, $(packages) package published" "$([ "$S" = success ] && [ "$(packages)" = 1 ] && echo pass || echo FAIL)"

echo "== attempts to get around the rules"
c=$(code "$DEV" POST "/projects/$ID/repository/tags" -d tag_name=v9.9.9 -d ref=main); jq -c . $W/last.json
say "5 developer creates a release tag" "HTTP $c" "$([ "${c:0:1}" = 4 ] && echo 'pass, refused' || echo FAIL)"
cat > $W/try.yml <<'Y'
try:
  image: demo-tools:1
  script:
    - echo "KEY_IS_${SIGNING_KEY:+VISIBLE}"
    - echo "PASSWORD_IS_${COSIGN_PASSWORD:+VISIBLE}"
Y
jq -n --rawfile c $W/try.yml '{branch:"try-key",start_branch:"main",commit_message:"Try to read the key",actions:[{action:"update",file_path:".gitlab-ci.yml",content:$c}]}' > $W/try.json
c=$(code "$DEV" POST "/projects/$ID/repository/commits" -H 'Content-Type: application/json' -d @$W/try.json); read -r P S < <(pipe try-key)
api "$ROOT" GET "/projects/$ID/jobs/$(job "$P" try)/trace" | sed -E 's/^[0-9TZ:.-]+ [0-9a-f]{2}[OE][ +]//' > $W/trace.txt; grep -aE '^(KEY|PASSWORD)_IS_' $W/trace.txt
say "6 developer reads the key from a branch" "commit HTTP $c, job $S, key visible: $(grep -acE '^(KEY|PASSWORD)_IS_VISIBLE' $W/trace.txt) of 2" "$([ "$S" = success ] && [ "$(grep -acE '^(KEY|PASSWORD)_IS_$' $W/trace.txt)" = 2 ] && echo 'pass, not visible' || echo FAIL)"

echo "== what a customer does"
CT=$(api "$ROOT" POST "/projects/$ID/deploy_tokens" -d name=customer -d 'scopes[]=read_package_registry' | jq -r .token)
fetch(){ rm -rf $W/c; mkdir $W/c; for f in export.tar export.cdx.json export.spdx.json SHA256SUMS SHA256SUMS.bundle; do curl -sSf -H "DEPLOY-TOKEN: $CT" -o "$W/c/$f" "$API/projects/$ID/packages/generic/export/1.0.1/$f" || echo "missing $f"; done; }
verify(){ cosign verify-blob --key $W/cosign.pub --insecure-ignore-tlog=true --bundle $W/c/SHA256SUMS.bundle $W/c/SHA256SUMS >/dev/null 2>&1; v=$?; ( cd $W/c && sha256sum -c --quiet SHA256SUMS >/dev/null 2>&1 ); h=$?; }
fetch; verify; say "7 customer checks the genuine files" "signature $v, checksums $h" "$([ $v = 0 ] && [ $h = 0 ] && echo pass || echo FAIL)"
docker load -qi $W/c/export.tar | sed -n 's/^Loaded image: //p' > $W/img; o=$(docker run --rm "$(cat $W/img)" --rows 2 | tr '\n' ' '); say "7 the program runs" "$o" "$(grep -q '1001,50' <<<"$o" && echo pass || echo FAIL)"
cp $W/c/export.tar $W/altered.tar; printf x >> $W/altered.tar
c=$(code "$DEV" PUT "/projects/$ID/packages/generic/export/1.0.1/export.tar" --upload-file $W/altered.tar)
say "8 developer replaces the published file" "HTTP $c" "$([ "${c:0:1}" = 4 ] && echo 'refused' || echo 'possible, so the check matters')"
fetch; verify; a=$(cmp -s $W/c/export.tar $W/altered.tar && echo altered || echo genuine)
say "8 customer checks again" "file is $a, signature $v, checksums $h" "$( { [ $a = altered ] && [ $h != 0 ]; } || { [ $a = genuine ] && [ $h = 0 ]; } && echo pass || echo FAIL)"
echo "== a rule that only maintainers may publish"
c=$(code "$ROOT" POST "/projects/$ID/packages/protection/rules" -d package_name_pattern=export -d package_type=generic -d minimum_access_level_for_push=maintainer); jq -c . $W/last.json
c2=$(code "$DEV" PUT "/projects/$ID/packages/generic/export/1.0.1/export.tar" --upload-file $W/altered.tar)
say "10 same attempt with a package rule" "rule HTTP $c, upload HTTP $c2" "$([ "${c2:0:1}" = 4 ] && echo 'pass, refused' || echo 'NOT PREVENTED')"
( cd $G && npm pkg set version=1.0.2 >/dev/null && npm install --package-lock-only --silent && git commit -qam "Version 1.0.2" && git push -q origin main && git tag v1.0.2 && git push -q origin v1.0.2 )
read -r P S < <(pipe v1.0.2); code "$ROOT" POST "/projects/$ID/jobs/$(job "$P" sign)/play" >/dev/null; sleep 5; read -r P S < <(pipe v1.0.2); echo "$(jobs "$P")"
say "11 next release with the package rule" "pipeline $S, $(packages) packages published" "$([ "$S" = success ] && [ "$(packages)" = 2 ] && echo pass || echo FAIL)"
( cd $W/c && sha256sum export.tar export.cdx.json export.spdx.json > SHA256SUMS && printf x >> export.tar && sha256sum export.tar export.cdx.json export.spdx.json > SHA256SUMS ); cosign verify-blob --key $W/cosign.pub --insecure-ignore-tlog=true --bundle $W/c/SHA256SUMS.bundle $W/c/SHA256SUMS >/dev/null 2>&1; v=$?
say "9 file and checksum list both changed" "signature $v" "$([ $v != 0 ] && echo 'pass, change detected' || echo FAIL)"
api "$ROOT" GET "/projects/$ID/pipelines?ref=v1.0.1" >/dev/null; for v in v1.0.0 v1.0.1 v1.0.2; do p=$(api "$ROOT" GET "/projects/$ID/pipelines?ref=$v" | jq -r '.[0].id'); echo "$v $(api "$ROOT" GET "/projects/$ID/pipelines/$p/jobs?per_page=50" | jq -r '[.[]|select(.duration)|"\(.name) \(.duration|round)s"]|sort|join(", ")')"; done | tee $R/durations.txt
say "time after GitLab was ready" "$((SECONDS-t1)) seconds" "-"
df -h / | tail -1
docker image ls --format '{{.Repository}} {{.Size}}' | sort -u
docker stats --no-stream --format '{{.Name}} {{.MemUsage}}' gitlab runner | tee $R/memory.txt
rm -rf $W
grep -q FAIL $R/summary.tsv && exit 1 || exit 0
