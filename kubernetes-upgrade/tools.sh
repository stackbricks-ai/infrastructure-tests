#!/bin/bash
# Downloads the official programs of both versions and checks their sums.
set -euo pipefail; . "$(dirname "$0")/lib.sh"; T=$(now)
for v in "old $KUBE" "new $NEW"; do set -- $v; for p in kubeadm kubelet kubectl; do
  curl -sSfL -o $W/$1/$p https://dl.k8s.io/release/$2/bin/linux/amd64/$p; echo "$(curl -sSfL https://dl.k8s.io/release/$2/bin/linux/amd64/$p.sha256)  $W/$1/$p" | sha256sum -c -; chmod 755 $W/$1/$p
done; done
cp $W/new/kubectl $W/bin/kubectl; hash -r; kubectl version --client   # one version away from both clusters, as the rules ask
helm repo add jetstack https://charts.jetstack.io >/dev/null; rec "programs downloaded" $(since $T)
