#!/bin/bash
# One version up: the control plane first, then the machines one at a time, while requests keep coming.
set -uo pipefail; . "$(dirname "$0")/lib.sh"; say "upgrade from $KUBE to $NEW"; ALL=$(now); spread | tee $O/spread_before.txt
T=$(now); docker exec $CP kubeadm version -o short; docker cp -q $W/new/kubeadm $CP:/usr/bin/kubeadm.next; docker exec $CP mv -f /usr/bin/kubeadm.next /usr/bin/kubeadm
docker exec $CP kubeadm config images pull --kubernetes-version $NEW; rec "new images fetched in advance" $(since $T)
docker exec $CP kubeadm upgrade plan $NEW --ignore-preflight-errors=all 2>&1 | tee $O/plan.txt
say "control plane"; event "part: control plane upgraded"; T=$(now)
docker exec $CP kubeadm upgrade apply $NEW --yes --ignore-preflight-errors=all 2>&1 | tee $O/apply.txt; [ ${PIPESTATUS[0]} = 0 ] || { echo "the control plane was not upgraded"; exit 1; }
api_ready || exit 1; rec "control plane upgraded" $(since $T) "$(kubectl version -o json | jq -r .serverVersion.gitVersion)"
event "part: machine of the control plane"; T=$(now); empty $CP || exit 1; put $CP $W/new; docker exec $CP sh -c 'systemctl daemon-reload; systemctl restart kubelet'; sleep 5   # the new kubelet restarts the control plane once more
api_ready && ready_as $CP $NEW || exit 1; again kubectl uncordon $CP
settled || exit 1; rec "machine of the control plane upgraded" $(since $T); sleep 15
for n in $WORKERS; do say "$n"; event "part: $n upgraded"; T=$(now); empty $n || exit 1; D=$(since $T)
  put $n $W/new; docker exec $n kubeadm upgrade node --ignore-preflight-errors=all 2>&1 | tail -3; docker exec $n sh -c 'systemctl daemon-reload; systemctl restart kubelet'; ready_as $n $NEW || exit 1; again kubectl uncordon $n
  settled || exit 1; rec "$n upgraded" $(since $T) "of which $D s to empty it"; sleep 15; done
rec "whole upgrade" $(since $ALL) "with pauses of 15 s after each machine"
kubectl get nodes -o wide | tee $O/nodes_after.txt; spread | tee $O/spread_after.txt
