#!/bin/bash
# Puts the problems into the test system. Each one is explained in system/before.
set -euo pipefail; . "$(dirname "$0")/lib.sh"; say "a test system with built-in problems"; T=$(now)
for n in $NODES; do docker exec $n sh -c 'apt-get -qq update && apt-get -qq install -y git >/dev/null 2>&1; git --version'; done   # the old kind of volume needs git on the machine
sed "s/\$BIG/$(( $(nproc) * 700 ))m/" system/before/office.yaml > $W/office.yaml
kubectl create namespace office
python3 - $W/office.yaml <<'P' | kubectl apply -f -
import sys; print(open(sys.argv[1]).read().split("---\n# 2.")[0])   # the big program first, while there is room
P
helm install cert-manager jetstack/cert-manager --version $CERT_OLD -n cert-manager --create-namespace --set crds.enabled=true --wait --timeout 5m | grep STATUS
for i in $(seq 1 20); do kubectl apply -f $W/office.yaml && break || sleep 3; done
kubectl -n office create configmap orders-code --from-file=orders.py; kubectl apply -f system/orders.yaml
settled; kubectl -n office wait certificate/office --for=condition=Ready --timeout=120s; kubectl -n office wait pod/notes --for=condition=Ready --timeout=60s
kubectl apply -f system/before/leftover.yaml; rec "test system with problems ready" $(since $T)
kubectl get pods -A -o wide | grep -vE "kube-system|local-path"
