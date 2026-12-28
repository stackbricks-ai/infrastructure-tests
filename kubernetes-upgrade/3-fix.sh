#!/bin/bash
# Corrects every STOP of the check, still on the old version.
set -euo pipefail; . "$(dirname "$0")/lib.sh"; say "corrections"; T=$(now)
kubectl delete -f system/before/leftover.yaml                                         # 8. first, because it blocks the rest
kubectl -n office delete pod notes --wait                                             # 3. cannot be changed in place
kubectl apply -f system/after/office.yaml; kubectl apply -f system/after/nightly-report.yaml; kubectl apply -f system/after/one-at-a-time.yaml
kubectl patch servicecidr office --type=merge -p '{"metadata":{"managedFields":[{}]}}'   # 5. forget who wrote it with the test version. Deleting the range does not work: it waits until no program uses an address from it
echo "addresses in use from the extra range:"; kubectl get ipaddresses -o json | jq -r '.items[] | select(.metadata.name | startswith("10.97.0.")) | .metadata.name + " " + .spec.parentRef.namespace + "/" + .spec.parentRef.name' | tee $O/extra_range.txt
kubectl -n edge patch envoyproxy edge --type=merge -p '{"spec":{"provider":{"kubernetes":{"envoyPDB":{"minAvailable":1}}}}}'
# ENTRANCE=Cluster tries another setting of the entrance: its address can stay where it is, but the shop no longer sees the visitor's address
[ "${ENTRANCE:-Local}" = Local ] || kubectl -n edge patch envoyproxy edge --type=merge -p "{\"spec\":{\"provider\":{\"kubernetes\":{\"envoyService\":{\"externalTrafficPolicy\":\"$ENTRANCE\"}}}}}"
helm upgrade cert-manager jetstack/cert-manager --version $CERT_NEW -n cert-manager --set crds.enabled=true --wait --timeout 5m | grep STATUS
# the old switches: in the cluster's stored settings, then on every machine
for x in kubeadm-config:ClusterConfiguration kubelet-config:kubelet kube-proxy:config.conf; do kubectl -n kube-system get cm ${x%:*} -o json | python3 clean-settings.py ${x#*:} | kubectl apply -f - 2>&1 | grep -v "missing the kubectl.kubernetes.io/last-applied"; done
kubectl -n kube-system rollout restart ds/kube-proxy; kubectl -n kube-system rollout status ds/kube-proxy --timeout=120s
for c in kube-apiserver kube-controller-manager kube-scheduler; do docker exec $CP sh -c "sed -e '/--feature-gates=/d' -e 's/--runtime-config=.*/--runtime-config=/' /etc/kubernetes/manifests/$c.yaml > /tmp/$c.yaml && mv /tmp/$c.yaml /etc/kubernetes/manifests/"; done
for i in $(seq 1 120); do sleep 2; [ "$(kubectl -n kube-system get pods -l 'tier=control-plane,component!=etcd' -o json 2>/dev/null | jq '[.items[] | select((.spec.containers[0].command | join(" ") | contains("feature-gates") | not) and any(.status.conditions[]?; .type == "Ready" and .status == "True"))] | length')" = 3 ] && break; done; api_ready
for n in $NODES; do docker exec $n sh -c 'kubeadm upgrade node phase kubelet-config >/dev/null && systemctl restart kubelet && grep -c featureGates /var/lib/kubelet/config.yaml || true'; done; sleep 10
for n in $NODES; do ready_as $n $KUBE; done; settled; rec "corrections made" $(since $T)
