#!/bin/bash
# The way back: first the machines, one at a time, then the control plane.
# WAY=backup (default) puts the backup back. WAY=direct lets the old kubeadm install the old version over the new one, which the documentation does not describe.
# Without --skip-phases the old kubeadm stops halfway, because it does not know the newer name server of the cluster (CoreDNS). See history/direct-first-attempt.
set -uo pipefail; . "$(dirname "$0")/lib.sh"; WAY=${WAY:-backup}; docker cp -q $W/old/kubeadm $CP:/usr/bin/kubeadm-old
say "what does the old kubeadm say about going back directly?"
timeout 180 docker exec $CP kubeadm-old upgrade apply $KUBE --yes --dry-run --ignore-preflight-errors=all > $O/direct_dry_run.txt 2>&1; echo "exit $?" | tee -a $O/direct_dry_run.txt; grep -iE "downgrad|lower|skew|not supported|force|version" $O/direct_dry_run.txt | grep -v "apiVersion" | cut -c1-300 | head -20
say "something new after the backup, to see what gets lost"
kubectl -n office create configmap written-after-the-backup --from-literal=note="$(date -u)"; kubectl -n office scale deploy/payments --replicas=3; kubectl -n office rollout status deploy/payments --timeout=60s
ALL=$(now); for n in $WORKERS; do say "$n back"; event "part: $n back"; T=$(now); empty $n || exit 1
  put $n $W/old; docker exec -i $n tar -xf - -C / < $B/$n.tar; docker exec $n sh -c 'systemctl daemon-reload; systemctl restart kubelet'; 
  ready_as $n $KUBE 60 || { echo "the old kubelet does not start with the notes of the new one"; docker exec $n journalctl -u kubelet -n 15 --no-pager | cut -c1-400 | tee $O/kubelet_$n.txt; docker exec $n sh -c 'rm -f /var/lib/kubelet/*_state; systemctl restart kubelet'; ready_as $n $KUBE || exit 1; }
  again kubectl uncordon $n; settled || exit 1; rec "$n back" $(since $T); sleep 15; done
if [ $WAY = direct ]; then say "control plane directly back to $KUBE"; event "part: control plane directly back"; T=$(now)
  docker exec $CP kubeadm-old upgrade apply $KUBE --yes --ignore-preflight-errors=all --skip-phases=addon/coredns 2>&1 | tee $O/direct_apply.txt; [ ${PIPESTATUS[0]} = 0 ] || { echo "the direct way back does not work"; exit 1; }
  api_ready || exit 1; rec "control plane directly back" $(since $T) "$(kubectl version -o json | jq -r .serverVersion.gitVersion)"
  event "part: machine of the control plane back"; T=$(now); empty $CP || exit 1; put $CP $W/old; docker exec $CP sh -c 'systemctl daemon-reload; systemctl restart kubelet'; sleep 5; api_ready && ready_as $CP $KUBE || exit 1; again kubectl uncordon $CP; settled || exit 1; rec "machine of the control plane back" $(since $T)
else
say "control plane from the backup"; IP=$(docker exec $CP sh -c "grep -oE 'initial-advertise-peer-urls=.*' /etc/kubernetes/manifests/etcd.yaml" | cut -d= -f2); echo "$IP"
T=$(now); rm -rf $W/etcd; mkdir -p $W/etcd; docker run --rm -v $B:/b -v $W/etcd:/new registry.k8s.io/etcd:$ETCD etcdutl snapshot restore /b/etcd.db --data-dir /new/etcd --name $CP --initial-cluster $CP=$IP --initial-advertise-peer-urls $IP --bump-revision 1000000000 --mark-compacted || exit 1
rec "database unpacked beside the running one" $(since $T)
event "part: control plane from the backup"; T=$(now)
docker exec $CP sh -c 'systemctl stop kubelet; for c in kube-apiserver kube-controller-manager kube-scheduler etcd; do crictl pods -q --label component=$c | xargs -r crictl rmp -f; done; mv /var/lib/etcd /var/lib/etcd-new-version; rm -rf /etc/kubernetes/manifests; mkdir -p /var/lib/etcd'
sudo tar -cf - -C $W/etcd/etcd . | docker exec -i $CP tar -xf - -C /var/lib/etcd; docker exec $CP chmod 700 /var/lib/etcd
docker exec -i $CP tar -xf - -C / < $B/$CP.tar; put $CP $W/old; docker exec $CP sh -c 'systemctl daemon-reload; systemctl start kubelet'
sleep 15; [ "$(docker exec $CP systemctl show -p NRestarts --value kubelet)" -lt 3 ] || { echo "the old kubelet does not start with the notes of the new one"; docker exec $CP journalctl -u kubelet -n 15 --no-pager | cut -c1-400 | tee $O/kubelet_$CP.txt; docker exec $CP sh -c 'rm -f /var/lib/kubelet/*_state; systemctl restart kubelet'; }
api_ready || exit 1; rec "control plane answers again" $(since $T) "$(kubectl version -o json | jq -r .serverVersion.gitVersion)"
for n in $WORKERS; do docker exec $n systemctl restart kubelet; done   # so that nothing keeps old knowledge
true_state || exit 1; settled || exit 1; for n in $NODES; do ready_as $n $KUBE || exit 1; done; rec "every program complete again" $(since $T)
fi
event "part: after the way back"; rec "whole way back" $(since $ALL)
{ kubectl -n office get configmap written-after-the-backup 2>&1; echo "copies of payments: $(kubectl -n office get deploy payments -o jsonpath='{.spec.replicas}'), 3 before the way back"; kubectl get nodes; kubectl -n kube-system get pods -l tier=control-plane -o custom-columns=NAME:.metadata.name,IMAGE:.spec.containers[0].image; } | tee $O/lost.txt; sleep 45
