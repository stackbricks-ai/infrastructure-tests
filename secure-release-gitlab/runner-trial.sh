#!/usr/bin/env bash
# Gives the signing and publishing jobs a protected runner on a second machine with its own
# Docker, and shows what that setup proves. It does not try to take the key.
#
# Run it from a third machine that can reach both over SSH:
#   SERVER=user@first-machine SIGNER=user@second-machine ./runner-trial.sh
# The first machine gets GitLab and the ordinary runner, the second one only the signing runner.
set -uo pipefail
: "${SERVER:?set SERVER=user@host for GitLab and the ordinary runner}" "${SIGNER:?set SIGNER=user@host for the signing runner}"
R=results/runner; W=work; rm -rf $W; mkdir -p $R $W; : > $R/summary.tsv
say(){ printf '%s\t%s\t%s\n' "$1" "$2" "$3" | tee -a $R/summary.tsv; }
a(){ ssh -o BatchMode=yes "$SERVER" "$@"; }
b(){ ssh -o BatchMode=yes "$SIGNER" "$@"; }
die(){ echo "STOP: $*"; a docker logs --tail 40 gitlab 2>&1 | tail -40; exit 1; }
IP=${SERVER#*@}; API=http://$IP/api/v4; t0=$SECONDS
ROOT="glpat-$(openssl rand -hex 10)"; PASS="$(openssl rand -base64 24)"

echo "== start GitLab on the first machine"
a docker network create gl >/dev/null
a "docker run -d --name gitlab --hostname gitlab.local --network gl --network-alias gitlab.local --shm-size 256m -p 80:80 \
  -e GITLAB_ROOT_PASSWORD='$PASS' -e GITLAB_OMNIBUS_CONFIG=\"external_url 'http://gitlab.local'; puma['worker_processes']=0; sidekiq['concurrency']=5; prometheus_monitoring['enable']=false; registry['enable']=false; gitlab_kas['enable']=false\" \
  gitlab/gitlab-ce:latest" >/dev/null || die "GitLab did not start"
cp "$(command -v cosign)" tools/cosign && tar -C tools -c . | a 'rm -rf tools && mkdir tools && tar -x -C tools && docker build -q -t demo-tools:1 tools' >/dev/null || die "tools image"; rm -f tools/cosign
a docker save demo-tools:1 | b docker load >/dev/null || die "tools image on the second machine"
for i in $(seq 180); do [ "$(curl -s -o /dev/null -w '%{http_code}' "http://$IP/users/sign_in")" = 200 ] && break; sleep 5; done
[ "$i" -lt 180 ] || die "GitLab not ready"
a "docker exec gitlab gitlab-rails runner \"t=User.find_by_username('root').personal_access_tokens.create(scopes: ['api'], name: 'demo', expires_at: 2.days.from_now); t.set_token('$ROOT'); t.save!\"" || die "token"
api(){ local tok=$1 m=$2 p=$3; shift 3; curl -sS -X "$m" -H "PRIVATE-TOKEN: $tok" "$API$p" "$@"; }
code(){ local tok=$1 m=$2 p=$3; shift 3; curl -sS -o $W/last.json -w '%{http_code}' -X "$m" -H "PRIVATE-TOKEN: $tok" "$API$p" "$@"; }
say "GitLab ready" "$((SECONDS-t0)) seconds" "-"; t1=$SECONDS

echo "== project, people, rules"
ID=$(api "$ROOT" POST /projects -d name=export-tool -d visibility=private -d default_branch=main | jq -r .id); [ "$ID" != null ] || die project
DEVID=$(api "$ROOT" POST /users -d username=developer -d name=Developer -d email=developer@example.test --data-urlencode "password=$(openssl rand -base64 24)" -d skip_confirmation=true | jq -r .id)
DEV=$(api "$ROOT" POST "/users/$DEVID/personal_access_tokens" -d name=demo -d 'scopes[]=api' -d "expires_at=$(date -d '+2 days' +%F)" | jq -r .token)
api "$ROOT" POST "/projects/$ID/members" -d user_id="$DEVID" -d access_level=30 | jq -c '{username,access_level}'
api "$ROOT" POST "/projects/$ID/protected_tags" -d 'name=v*' -d create_access_level=40 | jq -c '{name,create_access_levels:[.create_access_levels[].access_level_description]}'
api "$ROOT" POST "/projects/$ID/packages/protection/rules" -d package_name_pattern=export -d package_type=generic -d minimum_access_level_for_push=maintainer | jq -c '{package_name_pattern,minimum_access_level_for_push}'
export COSIGN_PASSWORD="$(openssl rand -hex 16)"; ( cd $W && cosign generate-key-pair >/dev/null 2>&1 )
api "$ROOT" POST "/projects/$ID/variables" -d key=SIGNING_KEY --data-urlencode "value@$W/cosign.key" -d variable_type=file -d protected=true | jq -c '{key,variable_type,protected}'
api "$ROOT" POST "/projects/$ID/variables" -d key=COSIGN_PASSWORD -d "value=$COSIGN_PASSWORD" -d protected=true -d masked=true | jq -c '{key,masked,protected}'
rm -f $W/cosign.key

echo "== two runners"
EV='docker events --filter type=container --filter event=create --format "{{index .Actor.Attributes \"com.gitlab.gitlab-runner.job.id\"}} {{.Actor.Attributes.image}}"'
a "nohup $EV > events.txt 2>&1 &"; b "nohup $EV > events.txt 2>&1 &"
# The ordinary runner: any job without a tag, from any branch. Its jobs use the Docker of the first machine.
ORD=$(api "$ROOT" POST /user/runners -d runner_type=project_type -d project_id="$ID" -d description=ordinary -d run_untagged=true -d access_level=not_protected)
a docker run -d --name runner --network gl -v /var/run/docker.sock:/var/run/docker.sock gitlab/gitlab-runner:latest >/dev/null
a docker exec runner gitlab-runner register --non-interactive --url http://gitlab.local --token "$(jq -r .token <<<"$ORD")" --executor docker --docker-image demo-tools:1 --docker-pull-policy if-not-present --docker-network-mode gl --docker-volumes /var/run/docker.sock:/var/run/docker.sock 2>&1 | tail -1
# The signing runner: only jobs with the tag "signing", and only from protected branches and tags.
# It runs on the second machine. Its jobs get no Docker socket.
SIG=$(api "$ROOT" POST /user/runners -d runner_type=project_type -d project_id="$ID" -d description=signing -d tag_list=signing -d run_untagged=false -d access_level=ref_protected)
b docker run -d --name runner --add-host "gitlab.local:$IP" -v /var/run/docker.sock:/var/run/docker.sock gitlab/gitlab-runner:latest >/dev/null
b docker exec runner gitlab-runner register --non-interactive --url http://gitlab.local --token "$(jq -r .token <<<"$SIG")" --executor docker --docker-image demo-tools:1 --docker-pull-policy if-not-present --docker-extra-hosts "gitlab.local:$IP" 2>&1 | tail -1
ORD=$(jq -r .id <<<"$ORD"); SIG=$(jq -r .id <<<"$SIG")
runner(){ api "$ROOT" GET "/runners/$1" | jq -c '{description,access_level,run_untagged,tag_list,status}'; }
{ runner "$ORD"; runner "$SIG"; } | tee $R/runners.txt
{ echo "GitLab $(api "$ROOT" GET /version | jq -r .version), Community Edition"; echo "GitLab Runner $(a docker exec runner gitlab-runner --version | sed -n 's/^Version: *//p')"
  echo "Docker $(a docker version --format '{{.Server.Version}}') on the first machine, $(b docker version --format '{{.Server.Version}}') on the second"
  for t in syft grype; do a docker run --rm demo-tools:1 $t version | sed -n "s/^Version: */$t /p"; done; cosign version 2>&1 | sed -n 's/^GitVersion: */cosign /p'; } | tee $R/tools.txt

# The same program as in trial.sh, with updated components. Only the two last jobs get the tag.
G=$W/repo; cp -r app $G; mv $G/Dockerfile.lean $G/Dockerfile
sed -i -e '/^sign:/a\  tags: [signing]' -e '/^publish:/a\  tags: [signing]' $G/.gitlab-ci.yml
bump(){ tar -C $G -c package.json package-lock.json | a "rm -rf npm && mkdir npm && tar -x -C npm && docker run --rm -v \$PWD/npm:/w -w /w node:22-alpine sh -c 'npm pkg set $* >/dev/null && npm install --package-lock-only --silent' && tar -C npm -c package.json package-lock.json" | tar -x -C $G; }
git -C $G init -qb main; git -C $G config user.name demo; git -C $G config user.email demo@example.test
git -C $G remote add origin "http://root:$ROOT@$IP/root/export-tool.git"
pipe(){ # $1 = ref; waits until the pipeline stops or waits for a person
  local p s; for i in $(seq 30); do p=$(api "$ROOT" GET "/projects/$ID/pipelines?ref=$1" | jq -r '.[0].id // empty'); [ -n "$p" ] && break; sleep 2; done
  for i in $(seq 400); do s=$(api "$ROOT" GET "/projects/$ID/pipelines/$p" | jq -r .status); case $s in success|failed|manual|canceled|skipped) break;; esac; sleep 3; done; echo "$p $s"; }
jobs(){ api "$ROOT" GET "/projects/$ID/pipelines/$1/jobs?include_retried=false&per_page=50" | jq -r '[.[]|"\(.name) \(.status) on \(.runner.description // "no runner")"]|sort|join(", ")'; }
job(){ api "$ROOT" GET "/projects/$ID/pipelines/$1/jobs?per_page=50" | jq -r ".[]|select(.name==\"$2\")|.id"; }
packages(){ api "$ROOT" GET "/projects/$ID/packages" | jq length; }
split='build success on ordinary, check success on ordinary, publish success on signing, sign success on signing'
release(){ # $1 = version; sends one release through and approves it as the maintainer
  bump "version=$1 dependencies.lodash=4.18.1 dependencies.minimist=1.2.8"
  git -C $G add -A && git -C $G commit -qm "Version $1" && git -C $G push -q origin main && git -C $G tag "v$1" && git -C $G push -q origin "v$1"
  read -r P S < <(pipe "v$1"); [ "$S" = manual ] || { echo "pipeline $S before approval"; return; }
  SJ=$(job "$P" sign); c=$(code "$DEV" POST "/projects/$ID/jobs/$SJ/play")
  code "$ROOT" POST "/projects/$ID/jobs/$SJ/play" >/dev/null; sleep 5; read -r P S < <(pipe "v$1"); J=$(jobs "$P"); echo "$J"; }
fetch(){ rm -rf $W/c; mkdir $W/c; for f in export.tar export.cdx.json export.spdx.json SHA256SUMS SHA256SUMS.bundle; do curl -sSf -H "DEPLOY-TOKEN: $CT" -o "$W/c/$f" "$API/projects/$ID/packages/generic/export/$1/$f" || echo "missing $f"; done; }
verify(){ cosign verify-blob --key $W/cosign.pub --insecure-ignore-tlog=true --bundle $W/c/SHA256SUMS.bundle $W/c/SHA256SUMS >/dev/null 2>&1; v=$?; ( cd $W/c && sha256sum -c --quiet SHA256SUMS >/dev/null 2>&1 ); h=$?; }

echo "== 1 a release"
release 1.0.1
say "1 developer presses the sign button" "HTTP $c" "$([ "${c:0:1}" = 4 ] && echo 'pass, refused' || echo FAIL)"
say "2 release 1.0.1, where each job ran" "$J" "$([ "$S" = success ] && [ "$J" = "$split" ] && [ "$(packages)" = 1 ] && echo pass || echo FAIL)"
SIGNED="$(job "$P" sign) $(job "$P" publish)"

echo "== 2 a developer's branch asks for the signing runner"
cat > $W/ask.yml <<'Y'
ask:
  image: demo-tools:1
  tags: [signing]
  script:
    - if [ -n "${SIGNING_KEY:-}" ]; then echo "SIGNING_KEY is set"; else echo "SIGNING_KEY is empty"; fi
    - if [ -n "${COSIGN_PASSWORD:-}" ]; then echo "COSIGN_PASSWORD is set"; else echo "COSIGN_PASSWORD is empty"; fi
Y
commit(){ jq -n --rawfile c "$2" --arg b "$1" '{branch:$b,start_branch:"main",commit_message:"A developer changes the pipeline",actions:[{action:"update",file_path:".gitlab-ci.yml",content:$c}]}' > $W/commit.json
  code "$DEV" POST "/projects/$ID/repository/commits" -H 'Content-Type: application/json' -d @$W/commit.json; }
# GitLab's own access log counts how often the second machine asked for work (answer 204: nothing for you) and got a job (201).
BIP=$(b "ip -4 route get $IP" | sed -n 's/.* src \([0-9.]*\).*/\1/p')
asked(){ a "docker exec gitlab cat /var/log/gitlab/nginx/gitlab_access.log" | awk -v ip="$BIP" '$1 == ip && $7 == "/api/v4/jobs/request" { if ($9 == 204) n++; if ($9 == 201) g++ } END { print n+0, g+0 }'; }
WAIT=${WAIT:-300}; read -r n1 g1 < <(asked)
c=$(commit ask-signer $W/ask.yml); for i in $(seq 30); do P=$(api "$ROOT" GET "/projects/$ID/pipelines?ref=ask-signer" | jq -r '.[0].id // empty'); [ -n "$P" ] && break; sleep 2; done
AJ=$(job "$P" ask); : > $W/states; for i in $(seq $((WAIT/15))); do sleep 15; api "$ROOT" GET "/projects/$ID/jobs/$AJ" | jq -r '"\(.status)/\(.runner.description // "none")"' >> $W/states; done
states=$(sort $W/states | uniq -c | awk '{printf "%s%s x%s", s, $2, $1; s=", "}'); read -r n2 g2 < <(asked)
online=$(api "$ROOT" GET "/runners/$SIG" | jq -r .status); code "$ROOT" POST "/projects/$ID/jobs/$AJ/cancel" >/dev/null
say "3 branch job asks for the signing runner" "commit HTTP $c, $WAIT seconds, job state/runner: $states, signing runner $online, asked GitLab for work $((n2-n1)) times and was given $((g2-g1)) jobs" "$([ "$states" = "pending/none x$((WAIT/15))" ] && [ "$online" = online ] && [ $((n2-n1)) -ge 10 ] && [ $((g2-g1)) = 0 ] && echo 'pass, never picked up' || echo FAIL)"

echo "== 3 a developer's branch looks for the key on the ordinary runner"
sed '/tags:/d' $W/ask.yml > $W/look.yml; c=$(commit look-for-key $W/look.yml); read -r P S < <(pipe look-for-key)
api "$ROOT" GET "/projects/$ID/jobs/$(job "$P" ask)/trace" | sed -E 's/^[0-9TZ:.-]+ [0-9a-f]{2}[OE][ +]//' > $W/trace.txt; grep -aE '^(SIGNING_KEY|COSIGN_PASSWORD) is (set|empty)' $W/trace.txt | tee $R/branch-job.txt
say "4 branch job looks for the key" "commit HTTP $c, $(jobs "$P"), empty: $(grep -acE '^(SIGNING_KEY|COSIGN_PASSWORD) is empty' $W/trace.txt) of 2" "$([ "$S" = success ] && [ "$(grep -acE ' is empty' $R/branch-job.txt)" = 2 ] && ! grep -qa ' is set' $R/branch-job.txt && echo 'pass, both empty' || echo FAIL)"
c=$(code "$DEV" POST "/projects/$ID/repository/tags" -d tag_name=v9.9.9 -d ref=look-for-key)
say "5 developer creates a release tag from that branch" "HTTP $c" "$([ "${c:0:1}" = 4 ] && echo 'pass, refused' || echo FAIL)"

echo "== 4 the releases are still signed"
CT=$(api "$ROOT" POST "/projects/$ID/deploy_tokens" -d name=customer -d 'scopes[]=read_package_registry' | jq -r .token)
fetch 1.0.1; verify; say "6 customer checks release 1.0.1" "signature $v, checksums $h" "$([ $v = 0 ] && [ $h = 0 ] && echo pass || echo FAIL)"
release 1.0.2; SIGNED="$SIGNED $(job "$P" sign) $(job "$P" publish)"
fetch 1.0.2; verify; say "7 release 1.0.2 after the attempts" "$J, signature $v, checksums $h" "$([ "$J" = "$split" ] && [ $v = 0 ] && [ $h = 0 ] && echo pass || echo FAIL)"
printf x >> $W/c/export.tar; verify; say "8 customer checks a changed file" "signature $v, checksums $h" "$([ $h != 0 ] && echo 'pass, change detected' || echo FAIL)"

echo "== 5 what the Docker of the second machine ran"
want=$(tr ' ' '\n' <<<"$SIGNED" | sort -n | xargs); got=$(b cat events.txt | awk '$1 ~ /^[0-9]+$/ {print $1}' | sort -nu | xargs); other=$(a cat events.txt | awk '$1 ~ /^[0-9]+$/ {print $1}' | sort -nu | xargs)
both=$(comm -12 <(tr ' ' '\n' <<<"$got") <(tr ' ' '\n' <<<"$other" | sort) | xargs)
say "9 jobs that got a container on the second machine" "jobs $got, sign and publish jobs were $want, also seen on the first machine: ${both:-none}" "$([ "$got" = "$want" ] && [ -z "$both" ] && echo 'pass, only signing and publishing' || echo FAIL)"
{ echo "Second machine, containers created (job, image):"; b cat events.txt | sort | uniq -c; echo "Second machine, listening ports:"; b "ss -Htln | awk '{print \$4}' | sort -u"
  echo "Protected branches:"; api "$ROOT" GET "/projects/$ID/protected_branches" | jq -c '.[]|{name,push:[.push_access_levels[].access_level_description],merge:[.merge_access_levels[].access_level_description]}'; } | tee $R/second-machine.txt
for v in v1.0.1 v1.0.2; do p=$(api "$ROOT" GET "/projects/$ID/pipelines?ref=$v" | jq -r '.[0].id'); echo "$v $(api "$ROOT" GET "/projects/$ID/pipelines/$p/jobs?per_page=50" | jq -r '[.[]|select(.duration)|"\(.name) \(.duration|round)s"]|sort|join(", ")')"; done | tee $R/durations.txt
say "time after GitLab was ready" "$((SECONDS-t1)) seconds" "-"
{ a "docker stats --no-stream --format '{{.Name}} {{.MemUsage}}' gitlab runner" | sed 's/^/first machine: /'; b "docker stats --no-stream --format '{{.Name}} {{.MemUsage}}' runner" | sed 's/^/second machine: /'; } | tee $R/memory.txt
rm -rf $W
grep -q FAIL $R/summary.tsv && exit 1 || exit 0
