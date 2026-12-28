#!/bin/bash
# Removes Ingress NGINX, but only if it is no longer used.
set -uo pipefail; . "$(dirname "$0")/lib.sh"
say "is the old gateway still used?"; N=$(for p in $(kubectl -n ingress-nginx get pods -l app.kubernetes.io/component=controller -o name); do kubectl -n ingress-nginx logs $p --since=30s; done | grep -c '" [1-5][0-9][0-9] ')
rec "requests at the old gateway in its last 30 seconds" "$N"; [ "$N" = 0 ] || { echo "still used, so it stays"; exit 1; }
event "part: old gateway removed"; T=$(now)
for s in shop shop-copy; do kubectl -n $s delete ingress --all; kubectl -n $s delete secret admin-users; done
helm uninstall ingress-nginx -n ingress-nginx --wait; kubectl delete namespace ingress-nginx; kubectl delete ingressclass nginx --ignore-not-found
rec "old gateway removed" $(since $T) "objects left: $(kubectl get pods,svc,ingress,validatingwebhookconfiguration,clusterrole,clusterrolebinding -A -o name 2>/dev/null | grep -c ingress-nginx)"
