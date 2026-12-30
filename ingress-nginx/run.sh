#!/bin/bash
# The whole trial. FAST=1 leaves out the questions that take more than a minute.
set -uo pipefail; . "$(dirname "$0")/lib.sh"; clean; rm -rf "${O:?}"/*; exec > >(tee $O/log.txt) 2>&1; export FAST=${FAST:-}; ALL=$(now)
say "machine: $(nproc) processors, $(free -g | awk '/Mem/{print $2}') GB"
./1-before.sh || exit 1; OLD=$(oldip)
{ echo "node image	$KUBE"; kubectl version | sed 's/: /\t/'; echo "kind	$(kind version | cut -d' ' -f2)"; echo "helm	$(helm version --short)"; } | tee $O/versions.tsv
say "what every route does before the change"; T=$(now)
python3 check.py $SHOP $OLD $O/before_shop.tsv & A=$!; python3 check.py $COPY $OLD $O/before_copy.tsv; wait $A; rec "all questions before the change" $(since $T) "shop and test copy"
for s in shop copy; do grep -v "	70 s" $O/before_$s.tsv > $O/before_${s}_fast.tsv; done; cat $O/before_shop.tsv
say "is the record stable, and are the shop and its copy the same?"; FAST=1 python3 check.py $SHOP $OLD $O/again_shop.tsv; { python3 compare.py $O/before_shop_fast.tsv $O/again_shop.tsv; python3 compare.py $O/before_shop.tsv $O/before_copy.tsv; } | tee $O/compare_stable.txt
./2-beside.sh || exit 1; NEW=$(newip)
say "the official converter, tried on the test copy only"; ./converter.sh
say "every route through the new gateway, before any visitor uses it"; T=$(now)
python3 check.py $SHOP $NEW $O/after_shop.tsv & A=$!; python3 check.py $COPY $NEW $O/after_copy.tsv; wait $A; rec "all questions through the new gateway" $(since $T) "shop and test copy"
GO=1; for s in shop copy; do python3 compare.py $O/before_$s.tsv $O/after_$s.tsv accepted.tsv > $O/compare_after_$s.txt || GO=0; cat $O/compare_after_$s.txt; done
rec "move allowed by the comparison" $GO "1 means that every difference is on the accepted list"
[ $GO = 1 ] || [ "${ANYWAY:-0}" = 1 ] || { echo "a difference is not accepted, so nothing moves"; exit 1; }
rm -f $W/stop; python3 traffic.py $SHOP $OLD $O/traffic_shop.tsv $W/stop & A=$!; RATE=2 CUSTOMERS=6 python3 traffic.py $COPY $OLD $O/traffic_copy.tsv $W/stop & B=$!; event "part: before"; sleep 30
./3-move.sh; ./4-remove.sh; sleep 45; touch $W/stop; wait $A $B
say "every route after the removal"; python3 check.py $SHOP dns $O/end_shop.tsv; python3 compare.py $O/before_shop.tsv $O/end_shop.tsv accepted.tsv > $O/compare_end_shop.txt; echo "exit $?, $(head -1 $O/compare_end_shop.txt)"
say "result"; python3 summary.py $O/traffic_shop.tsv $O/events.tsv | tee $O/summary_shop.tsv; python3 summary.py $O/traffic_copy.tsv $O/events.tsv | tee $O/summary_copy.tsv
kubectl get pods -A -o wide | grep -vE "kube-system|local-path"; rec "whole trial" $(since $ALL); cat $O/times.tsv
