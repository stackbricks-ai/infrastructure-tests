#!/bin/bash
# The acceptance tests of the platform package, on a local cluster. Every time is wall-clock seconds.
set -uo pipefail; cd "$(dirname "$0")"
if kind get clusters 2>/dev/null | grep -qx staging; then echo "The cluster of an earlier run is still there. Remove it first: kind delete cluster --name staging && rm -f 1-cluster/*.tfstate* 2-platform/*.tfstate*"; exit 1; fi
O=$PWD/results; mkdir -p $O; : > $O/times.tsv; : > $O/tests.tsv; exec > >(tee $O/log.txt) 2>&1
export TF_IN_AUTOMATION=1 KUBECONFIG=/tmp/staging.kubeconfig TF_VAR_backup_dir=/tmp/backup; mkdir -p /tmp/backup; chmod 777 /tmp/backup
say() { echo; echo "=== $(date -u +%H:%M:%S) $*"; }
rec() { printf "%s\t%s\t%s\n" "$1" "$2" "$3" | tee -a $O/times.tsv; }
now() { date +%s.%N; }; since() { echo "$(now)-$1" | bc | xargs printf "%.0f"; }
K="kubectl -n shop"; U=http://127.0.0.1:8080
cluster() { terraform -chdir=1-cluster apply -auto-approve -no-color | tail -2; kind load docker-image shop:v1 shop:v2 shop:v3 --name staging 2>&1 | tail -1; }
platform() { terraform -chdir=2-platform apply -auto-approve -no-color -var release=$1 2>&1 | grep -vE "Refreshing|Still|^$" | tail -${2:-4}; return ${PIPESTATUS[0]}; }
sql() { $K exec -i db-0 -- psql -U postgres -At -v ON_ERROR_STOP=1 "$@"; }
waitup() { for i in $(seq 1 120); do curl -sf $U/health >/dev/null && return 0; sleep 1; done; return 1; }
probe() { python3 probe.py $U/orders/1000 $O/$1.tsv $2 & P=$!; sleep 10; }
endprobe() { wait $P; python3 summary.py $O/$1.tsv "$2" | tee -a $O/tests.tsv; }
say "machine: $(nproc) processors"; terraform version | head -1
terraform -chdir=1-cluster init -no-color | grep -E "Installed|rror"; terraform -chdir=2-platform init -no-color | grep -E "Installed|rror"
for v in v1 v2 v3; do docker build -q --build-arg VERSION=$v -t shop:$v app; done

say "1 build from an empty machine"; T=$(now); cluster; platform v1 6; waitup; rec "first build, from nothing to a working sign of life" $(since $T) "$(curl -s $U/health)"
$K get pods -o wide
sql -d shop <<'S'
create table orders(id bigserial primary key, created_at timestamptz not null, total numeric(12,2) not null);
select setseed(0.27);
insert into orders(created_at,total) select now()-random()*interval '700 days', round((5+random()*495)::numeric,2) from generate_series(1,500000);
analyze;
S
curl -s $U/summary | tee $O/data_before.json; echo

say "2 a release under traffic"; probe release 100; T=$(now); platform v2; E=$?; rec "release v1 to v2" $(since $T) "exit $E, now $(curl -s $U/health)"; endprobe release "release of a new version"
say "3 a broken release"; probe broken 200; T=$(now); platform v3 12; E=$?; rec "broken release stopped" $(since $T) "exit $E, still $(curl -s $U/health)"; $K get pods; T2=$(now); platform v2; rec "back to the working version" $(since $T2) "exit $?, now $(curl -s $U/health)"; endprobe broken "broken release, stopped and removed"
say "4 return to the previous version"; probe rollback 100; T=$(now); platform v1; E=$?; rec "return v2 to v1" $(since $T) "exit $E, now $(curl -s $U/health)"; endprobe rollback "return to the previous version"

say "5 a change made by hand"; $K scale deploy/shop --replicas=1; sleep 5; T=$(now); terraform -chdir=2-platform plan -no-color -detailed-exitcode -var release=v1 > /tmp/plan.txt; E=$?; rec "manual change found by the code" $(since $T) "exit $E"; grep -E "replicas|Plan:" /tmp/plan.txt | tee $O/drift.txt; platform v1; terraform -chdir=2-platform plan -no-color -detailed-exitcode -var release=v1 >/dev/null; rec "check after the correction" 0 "exit $?"

say "6 an alert when the shop stops"; T=$(now); $K scale deploy/shop --replicas=0; for i in $(seq 1 180); do $K logs deploy/receiver | grep -q "firing ShopDown" && break; sleep 1; done; rec "alert received after the shop stopped" $(since $T) "$($K logs deploy/receiver | tail -1)"; platform v1; waitup

say "7 backup, then restore into a second database"; T=$(now); $K create job --from=cronjob/backup backup-now; $K wait --for=condition=complete job/backup-now --timeout=120s; rec "backup" $(since $T) "$(du -h /tmp/backup/shop.dump | cut -f1)"; ( cd /tmp/backup && sudo sed -i 's# /backup/# #' shop.sha256 && sha256sum -c shop.sha256 )
Q="select count(*), sum(total), max(id), md5(string_agg(id||':'||total, ',' order by id)) from orders"
T=$(now); sql -d postgres -c "create database restored"; $K exec -i db-0 -- pg_restore -U postgres -d restored --exit-on-error < /tmp/backup/shop.dump; A=$(sql -d shop -c "$Q"); B=$(sql -d restored -c "$Q"); rec "database restore and comparison" $(since $T) "$([ "$A" = "$B" ] && echo identical || echo DIFFERENT)"; echo "$A" | tee $O/data_compare.txt; echo "$B" | tee -a $O/data_compare.txt

say "8 delete everything and rebuild from the code"; T=$(now); terraform -chdir=2-platform destroy -auto-approve -no-color -var release=v1 | tail -1; terraform -chdir=1-cluster destroy -auto-approve -no-color | tail -1; rec "delete staging" $(since $T) "clusters left: $(kind get clusters 2>/dev/null | grep -c staging)"
T=$(now); cluster; platform v1 4; waitup; rec "rebuild from the code" $(since $T) "$(curl -s $U/health)"; T2=$(now); $K exec -i db-0 -- pg_restore -U postgres -d shop --exit-on-error < /tmp/backup/shop.dump; rec "data restored into the rebuilt staging" $(since $T2) "$(curl -s $U/summary)"; rec "rebuild with data, total" $(since $T) "-"
C=$(sql -d shop -c "$Q"); [ "$A" = "$C" ] && echo "same data as before the deletion" | tee -a $O/data_compare.txt || echo "DATA DIFFERS" | tee -a $O/data_compare.txt
terraform -chdir=2-platform plan -no-color -detailed-exitcode -var release=v1 >/dev/null; rec "code and staging match at the end" 0 "exit $?"
say "result"; cat $O/times.tsv $O/tests.tsv; kubectl version | tee $O/version.txt; terraform version | tee -a $O/version.txt; find 1-cluster 2-platform app -name "*.tf" -o -name "*.py" | xargs wc -l | tail -1
