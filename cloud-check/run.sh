#!/bin/bash
set -uo pipefail; cd "$(dirname "$0")"
if kind get clusters 2>/dev/null | grep -qx shop; then echo "A cluster named shop is still there. Remove it first: kind delete cluster --name shop"; exit 1; fi
O=results; mkdir -p $O; exec > >(tee $O/log.txt) 2>&1
say() { echo; echo "=== $(date -u +%H:%M:%S) $*"; }
say "machine: $(nproc) processors, $(free -g | awk '/Mem/{print $2}') GB"
./cluster.sh || exit 1
CP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' shop-control-plane); URL=http://$CP:30080/order
kubectl apply -f before.yaml
for d in web api worker cache; do kubectl rollout status deploy/$d --timeout=240s; done; kubectl rollout status sts/db --timeout=240s; sleep 20
kubectl delete pod old-job --ignore-not-found; kubectl get nodes; kubectl get pods -o wide | tee $O/before_pods.txt
kubectl get nodes -o custom-columns=N:.metadata.name,CPU:.status.allocatable.cpu,MEM:.status.allocatable.memory | tee $O/nodes.txt
curl -s $URL; echo; ./checks.sh | tee $O/before_checks.txt
sample() { for i in $(seq 1 $1); do kubectl top pods --no-headers >> $2 2>/dev/null; sleep 15; done; }
nodeof() { kubectl get pods -l app=$1 --field-selector=status.phase=Running -o jsonpath='{.items[0].spec.nodeName}'; }
say "ten minutes of traffic, before"
python3 probe.py $URL $O/before_traffic.tsv 600 & P=$!; sample 40 $O/before_top.txt; wait $P
kubectl get pods -o json > /tmp/pods.json; python3 usage.py /tmp/pods.json $O/before_top.txt | tee $O/before_usage.tsv; python3 summary.py $O/before_traffic.tsv "before, traffic" | tee $O/tests.tsv
say "planned maintenance, before"
W=$(nodeof web); python3 probe.py $URL $O/before_drain.tsv 120 & P=$!; sleep 15; kubectl drain $W --ignore-daemonsets --delete-emptydir-data --timeout=90s; sleep 20; kubectl get pods -o wide | tee $O/before_drain_pods.txt; echo "waiting for room: $(kubectl get pods --field-selector=status.phase=Pending --no-headers | wc -l)" | tee $O/before_drain_pending.txt; wait $P; python3 summary.py $O/before_drain.tsv "before, planned maintenance" | tee -a $O/tests.tsv
kubectl uncordon $W; sleep 45; kubectl get pods -o wide
say "sudden loss of a server, before"
W=$(nodeof web); python3 probe.py $URL $O/before_crash.tsv 540 & P=$!; sleep 15; docker kill $W; wait $P; python3 summary.py $O/before_crash.tsv "before, sudden loss" | tee -a $O/tests.tsv; kubectl get pods -o wide
docker start $W; sleep 60; kubectl wait --for=condition=Ready nodes --all --timeout=180s; kubectl get pods -o wide
say "corrections"
python3 after.py $O/before_usage.tsv; cp after.yaml $O/after.yaml; kubectl apply -f after.yaml; kubectl delete svc old-shop; kubectl delete pvc old-uploads old-db-copy
for d in web api worker cache; do kubectl rollout status deploy/$d --timeout=300s; done; kubectl rollout status sts/db --timeout=300s
DB=$(kubectl get pod db-0 -o jsonpath='{.spec.nodeName}'); GONE=$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o name | cut -d/ -f2 | grep -v "^$DB$" | tail -2); echo "removing $GONE"
for n in $GONE; do kubectl drain $n --ignore-daemonsets --delete-emptydir-data --timeout=120s; kubectl delete node $n; docker rm -f $n >/dev/null; done
kubectl rollout restart deploy/web deploy/api; for d in web api worker cache; do kubectl rollout status deploy/$d --timeout=300s; done; sleep 30
kubectl get nodes; kubectl get pods -o wide | tee $O/after_pods.txt; ./checks.sh | tee $O/after_checks.txt
say "ten minutes of traffic, after, on three servers"
python3 probe.py $URL $O/after_traffic.tsv 600 & P=$!; sample 40 $O/after_top.txt; wait $P
kubectl get pods -o json > /tmp/pods.json; python3 usage.py /tmp/pods.json $O/after_top.txt | tee $O/after_usage.tsv; python3 summary.py $O/after_traffic.tsv "after, traffic" | tee -a $O/tests.tsv
say "planned maintenance, after"
W=$(nodeof web); python3 probe.py $URL $O/after_drain.tsv 120 & P=$!; sleep 15; kubectl drain $W --ignore-daemonsets --delete-emptydir-data --timeout=90s; sleep 20; kubectl get pods -o wide; echo "waiting for room: $(kubectl get pods --field-selector=status.phase=Pending --no-headers | wc -l)" | tee $O/after_drain_pending.txt; wait $P; python3 summary.py $O/after_drain.tsv "after, planned maintenance" | tee -a $O/tests.tsv
kubectl uncordon $W; kubectl rollout restart deploy/web deploy/api; for d in web api; do kubectl rollout status deploy/$d --timeout=300s; done; sleep 30; kubectl get pods -o wide
say "sudden loss of a server, after"
W=$(nodeof web); python3 probe.py $URL $O/after_crash.tsv 300 & P=$!; sleep 15; docker kill $W; wait $P; python3 summary.py $O/after_crash.tsv "after, sudden loss" | tee -a $O/tests.tsv; kubectl get pods -o wide
say "prices"; ./prices.sh | tee $O/prices.tsv
say "result"; cat $O/tests.tsv; kubectl version | tee $O/version.txt
