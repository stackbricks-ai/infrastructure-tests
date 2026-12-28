#!/bin/bash
# Shows that the findings are real, before anything is corrected.
set -uo pipefail; . "$(dirname "$0")/lib.sh"; { say "are the findings real?"
echo; echo "# the control plane of each version with the old switch"
for v in $KUBE $NEW; do echo "$v: $(docker run --rm registry.k8s.io/kube-apiserver:$v kube-apiserver --feature-gates=TopologyAwareHints=true 2>&1 | grep -iE 'error|gate' | tail -1 | cut -c1-300)"; done
echo; echo "# the kubelet of each version with the settings of shop-worker"
docker cp -q shop-worker:/var/lib/kubelet/config.yaml $W/kubelet.yaml
for v in $KUBE $NEW; do docker run --rm --privileged -v $W/kubelet.yaml:/kubelet.yaml:ro --entrypoint timeout kindest/node:$v 8 kubelet --config /kubelet.yaml > $W/kubelet.txt 2>&1; echo "$v: $(grep -iE 'feature gate' $W/kubelet.txt | grep -vE '^[IW]' | head -1 | cut -c1-400 | grep . || echo 'no complaint about switches')"; done
echo; echo "# emptying each machine, without doing it"
for n in $WORKERS; do echo "$n:"; kubectl drain $n --ignore-daemonsets --delete-emptydir-data --dry-run=server --timeout=15s > $W/drain.txt 2>&1 && echo "nothing refuses"; grep -iE "^error|cannot|unable" $W/drain.txt | sort -u | cut -c1-400
  echo "$n, also deleting programs started by hand:"; kubectl drain $n --ignore-daemonsets --delete-emptydir-data --force --dry-run=server --timeout=15s > $W/drain.txt 2>&1 && echo "nothing refuses"; grep -iE "^error|violate" $W/drain.txt | sort | uniq -c | cut -c1-400; done
echo; echo "# a new program in the space with the leftover rule"; kubectl -n office run new --image=python:3.13-alpine --dry-run=server 2>&1 | cut -c1-400
echo; echo "# the forgotten file"; kubectl apply -f system/before/nightly-report.yaml 2>&1 | cut -c1-400
echo; echo "# the test version of the interface"; kubectl apply --dry-run=server -f <(python3 - <<'P'
print([d for d in open("system/before/office.yaml").read().split("---\n") if "kind: ServiceCIDR" in d][0])
P
) 2>&1 | cut -c1-400; } | tee $O/proof.txt
