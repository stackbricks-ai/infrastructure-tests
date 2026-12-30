#!/bin/bash
# The whole trial: a cluster on the old version, problems, check, corrections, upgrade under traffic, and the way back.
# ENTRANCE=Cluster OUT=$PWD/results-entrance ./run.sh repeats it with another setting of the entrance. WAY=direct goes back without the backup. CHECK_ONLY=1 stops before the corrections.
set -uo pipefail; . "$(dirname "$0")/lib.sh"; clean; rm -rf "${O:?}"/*; exec > >(tee $O/log.txt) 2>&1; ALL=$(now); export OWN=shop,shop-copy,office
say "machine: $(nproc) processors, $(free -g | awk '/Mem/{print $2}') GB"; ./tools.sh || exit 1
KIND_EXTRA=$U/system/cluster.yaml OUT=$O/ready $MOVE/ready.sh || exit 1
{ echo "from	$KUBE"; echo "to	$NEW"; echo "kubectl	$(kubectl version --client -o json | jq -r .clientVersion.gitVersion)"; echo "kind	$(kind version | cut -d' ' -f2)"; echo "helm	$(helm version --short)"; echo "cert-manager	$CERT_OLD, then $CERT_NEW"; echo "entrance	${ENTRANCE:-Local}"; echo "way back	${WAY:-backup}"; } | tee $O/versions.tsv
./1-problems.sh || exit 1
say "the check, before the corrections"; T=$(now); python3 ready-check.py $NEW $O/check_before.tsv system/before; C=$?; rec "check before the corrections" $(since $T) "exit $C"; [ $C = 1 ] || { echo "the check should have found the problems"; exit 1; }
./2-proof.sh; [ -z "${CHECK_ONLY:-}" ] || exit 0; ./3-fix.sh || exit 1
say "the check, after the corrections"; T=$(now); python3 ready-check.py $NEW $O/check_after.tsv system/after; C=$?; rec "check after the corrections" $(since $T) "exit $C"; [ $C = 0 ] || { echo "not ready, so no upgrade"; exit 1; }
say "what every route does before the upgrade"; FAST=1 python3 $MOVE/check.py $SHOP dns $O/before_shop.tsv
rm -f $W/stop; python3 $MOVE/traffic.py $SHOP none $O/traffic_shop.tsv $W/stop & P1=$!
python3 watch.py orders $(kubectl -n office get svc orders -o jsonpath='{.status.loadBalancer.ingress[0].ip}') $O/orders.tsv $W/stop > $O/orders_result.tsv & P2=$!
python3 watch.py control-plane $(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}' | cut -d/ -f3) $O/control_plane.tsv $W/stop & P3=$!
event "part: before"; sleep 60; ./4-backup.sh || exit 1; ./5-upgrade.sh; R=$?
if [ $R = 0 ]; then event "part: after the upgrade"; say "after the upgrade"; FAST=1 python3 $MOVE/check.py $SHOP dns $O/after_shop.tsv; python3 $MOVE/compare.py $O/before_shop.tsv $O/after_shop.tsv | tee $O/compare_after.txt
  kubectl -n office delete secret office-tls; sleep 3; kubectl -n office wait certificate/office --for=condition=Ready --timeout=60s; kubectl -n office get secret office-tls | tee $O/new_certificate.txt
  say "the old kind of volume on $NEW"; python3 - <<'P' | kubectl apply -f - 2>&1 | tee $O/old_volume.txt
print([d for d in open("system/before/office.yaml").read().split("---\n") if "name: help-pages" in d][0].replace("help-pages", "help-pages-old"))
P
  sleep 25; { kubectl -n office get pods -l app=help-pages-old; kubectl -n office get events --field-selector type=Warning -o json | jq -r '.items[] | select(.involvedObject.name | startswith("help-pages-old")) | .reason + ": " + .message' | sort -u; } | tee -a $O/old_volume.txt; kubectl -n office delete deploy help-pages-old
  ./6-back.sh; R=$?; [ $R = 0 ] && { FAST=1 python3 $MOVE/check.py $SHOP dns $O/back_shop.tsv; python3 $MOVE/compare.py $O/before_shop.tsv $O/back_shop.tsv | tee $O/compare_back.txt; }; fi
touch $W/stop; wait $P1 $P2 $P3; say "result"
python3 $MOVE/summary.py $O/traffic_shop.tsv $O/events.tsv > $O/summary_shop.tsv; python3 away.py $O/orders.tsv $O/events.tsv > $O/summary_orders.tsv; python3 away.py $O/control_plane.tsv $O/events.tsv > $O/summary_control_plane.tsv
head -40 $O/summary_*.tsv $O/orders_result.tsv; kubectl get pods -A -o wide; kubectl get events -A --field-selector type=Warning --sort-by=.lastTimestamp | tail -40; rec "whole trial" $(since $ALL) "exit $R"; cat $O/times.tsv; exit $R
