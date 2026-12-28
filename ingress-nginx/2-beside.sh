#!/bin/bash
# Installs the new gateway next to the old one. No visitor notices, because the name server still gives the old address.
set -euo pipefail; . "$(dirname "$0")/lib.sh"
say "Envoy Gateway $ENVOY_GATEWAY beside Ingress NGINX"; T=$(now)
helm install eg oci://docker.io/envoyproxy/gateway-helm --version $ENVOY_GATEWAY -n envoy-gateway-system --create-namespace --wait --timeout 5m 2>&1 | grep -E "STATUS|WARN|rror" || true
kubectl apply -f new/gateway.yaml
for s in "shop $SHOP" "shop-copy $COPY"; do set -- $s
  # the old password file has two kinds of entries that the new gateway cannot read, so the passwords are set again
  { docker run -q --rm httpd:2.4-alpine htpasswd -nbs owner demo-owner; docker run -q --rm httpd:2.4-alpine htpasswd -nbs helper demo-helper; } | grep . > $W/htpasswd
  kubectl -n $1 create secret generic admin-users-new --from-file=.htpasswd=$W/htpasswd --dry-run=client -o yaml | kubectl apply -f -
  fill new/routes.yaml $1 $2 | kubectl apply -f -
done
kubectl -n edge wait gateway/edge --for=condition=Programmed --timeout=240s; kubectl -n envoy-gateway-system rollout status deploy -l gateway.envoyproxy.io/owning-gateway-name=edge --timeout=240s
rec "new gateway ready beside the old one" $(since $T) "$(kubectl -n envoy-gateway-system get pods -o jsonpath='{range .items[*].spec.containers[*]}{.image}{"\n"}{end}' | sort -u | xargs)"
sleep 5
# every route and policy must be accepted; a refused one would silently do nothing
kubectl -n edge get gateway edge -o json | jq -r '.status.listeners[] | .name as $n | .conditions[] | ["Gateway", $n, .type, .status, .message] | @tsv' | tee $O/entrances.tsv
kubectl get httproute,securitypolicy,backendtrafficpolicy,clienttrafficpolicy -A -o json | jq -r '.items[] | . as $i | (.status.parents // .status.ancestors // [])[] | .conditions[] | [$i.kind, $i.metadata.namespace, $i.metadata.name, .type, .status, .message] | @tsv' | sort -u | tee $O/accepted_by_gateway.tsv
