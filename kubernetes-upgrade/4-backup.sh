#!/bin/bash
# The backup that makes a way back possible: the cluster's database, and the settings, keys and programs of every machine.
set -euo pipefail; . "$(dirname "$0")/lib.sh"; say "backup before the upgrade"; event "part: backup"; T=$(now); rm -rf $B; mkdir -p $B
E="--endpoints=https://127.0.0.1:2379 --cacert=/etc/kubernetes/pki/etcd/ca.crt --cert=/etc/kubernetes/pki/etcd/server.crt --key=/etc/kubernetes/pki/etcd/server.key"
kubectl -n kube-system exec etcd-$CP -- etcdctl $E snapshot save /var/lib/etcd/backup.db 2>&1 | tail -1
docker cp -q $CP:/var/lib/etcd/backup.db $B/etcd.db; docker exec $CP rm /var/lib/etcd/backup.db
docker run --rm -v $B:/b registry.k8s.io/etcd:$ETCD etcdutl snapshot status /b/etcd.db -w table
for n in $NODES; do docker exec $n tar -cf - -C / etc/kubernetes var/lib/kubelet/config.yaml var/lib/kubelet/kubeadm-flags.env var/lib/kubelet/instance-config.yaml > $B/$n.tar; tar -tf $B/$n.tar | wc -l; done
rec "backup taken" $(since $T) "database $(du -k $B/etcd.db | cut -f1) kB"
