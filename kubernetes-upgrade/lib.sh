# Shared by all steps. MOVE is the folder of the ingress-nginx test, whose shop, visitors and questions are used again.
U=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); export MOVE=${MOVE:-$U/../ingress-nginx} OUT=${OUT:-$U/results}
. "$MOVE/lib.sh"; cd "$U"; . ./versions.env; export PATH=$W/bin:$PATH KUBE NEW; mkdir -p $W/bin $W/old $W/new
CP=shop-control-plane; WORKERS="shop-worker shop-worker2"; NODES="$CP $WORKERS"; B=$W/backup
kubectl() { command timeout 320 kubectl "$@"; }   # nothing may wait forever
version_of() { kubectl get node $1 -o jsonpath='{.status.nodeInfo.kubeletVersion} {.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null; }
ready_as() { for i in $(seq 1 ${3:-240}); do [ "$(version_of $1)" = "$2 True" ] && return 0; sleep 1; done; echo "$1 is not ready as $2: $(version_of $1)"; return 1; }
# the control plane counts as back after five answers in a row, because it can restart once more and refuses everybody while it loads its rules
api_ready() { local n=0; for i in $(seq 1 300); do kubectl get deploy -A >/dev/null 2>&1 && n=$((n + 1)) || n=0; [ $n = 5 ] && return 0; sleep 1; done; echo "the control plane does not answer"; return 1; }
incomplete() { local x; x=$(kubectl get deploy,sts -A -o json) || return 1; jq -r '.items[] | .spec.replicas as $r | select(.status.observedGeneration != .metadata.generation or ([.status.replicas, .status.updatedReplicas, .status.availableReplicas] | any((. // 0) != $r))) | .metadata.namespace + "/" + .metadata.name' <<< "$x"; }
settled() { for i in $(seq 1 150); do incomplete > $W/incomplete.txt && [ ! -s $W/incomplete.txt ] && return 0; sleep 2; done; echo "not complete: $(xargs < $W/incomplete.txt)"; return 1; }
again() { for i in $(seq 1 30); do "$@" && return 0; sleep 2; done; return 1; }
empty() { kubectl drain $1 --ignore-daemonsets --delete-emptydir-data --timeout=300s; }
spread() { kubectl get pods -A -o json | jq -r '.items[] | select(.metadata.ownerReferences[0].kind != "DaemonSet" and .metadata.ownerReferences[0].kind != "Node") | [.spec.nodeName, .metadata.namespace] | @tsv' | sort | uniq -c; }
# put <machine> <folder with kubeadm, kubelet and kubectl>: replaces the programs; running ones keep the old file until they restart
put() { for p in kubeadm kubelet kubectl; do docker cp -q $2/$p $1:/usr/bin/$p.next && docker exec $1 mv -f /usr/bin/$p.next /usr/bin/$p; done; }
# true_state: waits until every container that the control plane lists as ready really runs on its machine. After a restore the list is old, so it cannot be believed.
true_state() { for i in $(seq 1 150); do
  for n in $NODES; do docker exec $n crictl ps -q --no-trunc; done | sort > $W/really.txt
  kubectl get pods -A -o json | jq -r '.items[] | select(.metadata.deletionTimestamp == null and .status.phase != "Succeeded" and .status.phase != "Failed") | .status.containerStatuses // [{ready: false}] | .[] | [(.ready | tostring), (.containerID // "none" | sub("containerd://"; ""))] | @tsv' > $W/listed.txt
  [ ! -s $W/listed.txt ] || grep -q "^false" $W/listed.txt || [ -n "$(cut -f2 $W/listed.txt | sort | comm -23 - $W/really.txt)" ] || return 0; sleep 1; done; echo "the list and the machines still differ"; return 1; }
