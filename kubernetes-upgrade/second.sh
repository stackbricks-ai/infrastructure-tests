#!/bin/bash
# The other way: a second cluster on the new version next to the old one. Only the name moves, so the way back is the name again.
set -uo pipefail; . "$(dirname "$0")/lib.sh"; clean; exec > >(tee $O/log.txt) 2>&1; ALL=$(now); ./tools.sh || exit 1
OUT=$O/ready $MOVE/ready.sh || exit 1; FIRST=$(newip); FAST=1 python3 $MOVE/check.py $SHOP $FIRST $O/first.tsv; free -m
rm -f $W/stop; python3 $MOVE/traffic.py $SHOP $FIRST $O/traffic_shop.tsv $W/stop & P=$!; event "part: before"; sleep 30
say "a second cluster on $NEW"; event "part: second cluster built beside the first"; T=$(now); kubectl config use-context kind-shop
cat > $W/next.yaml <<Y
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes: [{role: control-plane}, {role: worker}, {role: worker}]
Y
kind create cluster --name next --image kindest/node:$NEW --config $W/next.yaml --wait 180s -q || exit 1; kubectl config use-context kind-next; kubectl get nodes
helm install metallb metallb/metallb --version $METALLB -n metallb-system --create-namespace --set speaker.frr.enabled=false --set frrk8s.enabled=false --wait --timeout 4m | grep STATUS
NET=$(docker network inspect kind | jq -r '.[0].IPAM.Config[].Subnet' | grep -v : | cut -d. -f1-2)
for i in $(seq 1 20); do kubectl apply -f - <<Y && break || sleep 3; done
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata: {name: pool, namespace: metallb-system}
spec: {addresses: [$NET.251.10-$NET.251.50]}
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: pool, namespace: metallb-system}
Y
helm install eg oci://docker.io/envoyproxy/gateway-helm --version $ENVOY_GATEWAY -n envoy-gateway-system --create-namespace --wait --timeout 5m 2>&1 | grep STATUS; kubectl apply -f $MOVE/new/gateway.yaml
for s in "shop $SHOP" "shop-copy $COPY"; do set -- $s   # the same programs, certificates and passwords as in the first cluster
  kubectl create namespace $1; kubectl -n $1 create configmap code --from-file=$MOVE/shop.py; kubectl -n $1 create secret tls shop-tls --cert=$W/$2.crt --key=$W/$2.key; kubectl -n $1 create secret generic admin-users-new --from-file=.htpasswd=$W/htpasswd
  for f in shop.yaml new/routes.yaml; do fill $MOVE/$f $1 $2 | kubectl apply -f -; done; kubectl -n $1 rollout status deploy/shop --timeout=240s; done
kubectl -n edge wait gateway/edge --for=condition=Programmed --timeout=240s; kubectl -n envoy-gateway-system rollout status deploy -l gateway.envoyproxy.io/owning-gateway-name=edge --timeout=240s; sleep 5
SECOND=$(newip); rec "second cluster ready" $(since $T) "$(kubectl version -o json | jq -r .serverVersion.gitVersion), address $SECOND"; free -m
FAST=1 python3 $MOVE/check.py $SHOP $SECOND $O/second.tsv; python3 $MOVE/compare.py $O/first.tsv $O/second.tsv | tee $O/compare_second.txt; [ ${PIPESTATUS[0]} = 0 ] || { echo "the second cluster answers differently, so nothing moves"; touch $W/stop; exit 1; }
# last <gate> <since>: seconds until the last request that still went there; ends when it was quiet for 20 seconds
last() { while :; do L=$(awk -F'\t' -v g=$1 '$3 == g && NF == 6 {t = $1} END {printf "%.2f", t}' $O/traffic_shop.tsv); L=$(printf '%s\n%.2f\n' $L $2 | sort -n | tail -1); awk -v n=$(now) -v l=$L -v s=$2 'BEGIN {exit !(n - l > 20 || n - s > 240)}' && break; sleep 1; done; awk -v l=$L -v s=$2 'BEGIN {printf "%.0f", l - s}'; }
for m in "moved to the second cluster:$SECOND:old" "way back to the first cluster:$FIRST:new" "moved again:$SECOND:old"; do IFS=: read what to left <<< "$m"
  say "$what"; event "part: $what"; T=$(now); point $SHOP $to; rec "$what: seconds until the last request to the cluster being left" "$(last $left $T)" "addresses remembered for $TTL s"; sleep 20; done
touch $W/stop; wait $P; python3 $MOVE/summary.py $O/traffic_shop.tsv $O/events.tsv | tee $O/summary_shop.tsv; rec "whole trial" $(since $ALL); cat $O/times.tsv
