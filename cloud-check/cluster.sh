#!/bin/bash
# One control plane and five workers. Every worker offers 2 processors, like an AWS m7i.large.
set -euo pipefail
N=$(nproc); R=$((N-2)); [ $R -lt 0 ] && R=0
{ echo "kind: Cluster"; echo "apiVersion: kind.x-k8s.io/v1alpha4"; printf 'kubeadmConfigPatches:\n- |\n  apiVersion: kubelet.config.k8s.io/v1beta1\n  kind: KubeletConfiguration\n  systemReserved: {cpu: "%s"}\n' $R
echo "nodes:"; echo "- role: control-plane"; for i in 1 2 3 4 5; do echo "- role: worker"; done; } > /tmp/kind.yaml
cat /tmp/kind.yaml
kind create cluster --name shop --config /tmp/kind.yaml --wait 180s
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
kubectl -n kube-system patch deployment metrics-server --type=json -p '[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"},{"op":"add","path":"/spec/template/spec/nodeSelector","value":{"node-role.kubernetes.io/control-plane":""}},{"op":"add","path":"/spec/template/spec/tolerations","value":[{"operator":"Exists"}]}]'
kubectl -n kube-system rollout status deployment metrics-server --timeout=180s
