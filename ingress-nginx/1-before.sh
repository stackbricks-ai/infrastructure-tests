#!/bin/bash
# A cluster with the shop, its test copy and Ingress NGINX. KUBE=v1.36.4 ./1-before.sh builds it on another version.
set -euo pipefail; . "$(dirname "$0")/lib.sh"
say "cluster on Kubernetes $KUBE"; T=$(now)
cat > $W/kind.yaml <<Y
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
nodes: [{role: control-plane}, {role: worker}, {role: worker}]
Y
[ -z "${KIND_EXTRA:-}" ] || cat "$KIND_EXTRA" >> $W/kind.yaml   # extra cluster settings, used by the upgrade trial
kind create cluster --name shop --image kindest/node:$KUBE --config $W/kind.yaml --wait 180s -q; kubectl get nodes -o wide
rec "cluster built" $(since $T) "Kubernetes $KUBE, 3 machines"
say "load balancer addresses"
helm repo add metallb https://metallb.github.io/metallb >/dev/null; helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx >/dev/null
helm install metallb metallb/metallb --version $METALLB -n metallb-system --create-namespace --set speaker.frr.enabled=false --set frrk8s.enabled=false --wait --timeout 4m >/dev/null
NET=$(docker network inspect kind | jq -r '.[0].IPAM.Config[].Subnet' | grep -v : | cut -d. -f1-2)
for i in $(seq 1 20); do kubectl apply -f - <<Y && break || sleep 3; done
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata: {name: pool, namespace: metallb-system}
spec: {addresses: [$NET.250.10-$NET.250.50]}
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: pool, namespace: metallb-system}
Y
say "certificates and passwords, made for this trial only"
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout $W/ca.key -out $CA -subj "/CN=StackBricks demo authority" -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign" 2>/dev/null
for d in $SHOP $COPY; do
  openssl req -newkey rsa:2048 -nodes -keyout $W/$d.key -out $W/$d.csr -subj "/CN=$d" 2>/dev/null
  openssl x509 -req -in $W/$d.csr -CA $CA -CAkey $W/ca.key -days 30 -out $W/$d.crt -extfile <(echo "subjectAltName=DNS:$d,DNS:www.$d,DNS:help.$d"; echo "authorityKeyIdentifier=keyid") 2>/dev/null
done
{ echo "owner:$(openssl passwd -apr1 demo-owner)"; docker run -q --rm httpd:2.4-alpine htpasswd -nbB helper demo-helper; } | grep . > $W/auth   # the two usual kinds of password file entries
say "the shop and its test copy"; T=$(now)
for s in "shop $SHOP" "shop-copy $COPY"; do set -- $s
  kubectl create namespace $1; kubectl -n $1 create configmap code --from-file=shop.py; kubectl -n $1 create secret tls shop-tls --cert=$W/$2.crt --key=$W/$2.key; kubectl -n $1 create secret generic admin-users --from-file=auth=$W/auth
  fill shop.yaml $1 $2 | kubectl apply -f -
done
say "Ingress NGINX"
helm install ingress-nginx ingress-nginx/ingress-nginx --version $INGRESS_NGINX -n ingress-nginx --create-namespace -f old/values.yaml --wait --timeout 5m | grep -E "STATUS|WARN|DEPREC" || true
for s in "shop $SHOP" "shop-copy $COPY"; do set -- $s; fill old/ingress.yaml $1 $2 | kubectl apply -f -; kubectl -n $1 rollout status deploy/shop --timeout=240s; done
rec "shop, test copy and Ingress NGINX ready" $(since $T) "$(kubectl -n ingress-nginx get deploy ingress-nginx-controller -o jsonpath='{.spec.template.spec.containers[0].image}' | cut -d@ -f1)"
say "name server"
cat > $W/dns/Corefile <<Y
.:53 {
  hosts /etc/coredns/hosts {
    ttl $TTL
    reload 500ms
  }
}
Y
for d in $SHOP $COPY; do point $d $(oldip); done
docker rm -f dns >/dev/null 2>&1 || true; docker run -q -d --name dns -p 127.0.0.1:5300:53/udp -v $W/dns:/etc/coredns coredns/coredns:$COREDNS -conf /etc/coredns/Corefile >/dev/null
cat > $W/reach.py <<'Y'
import sys; sys.path.insert(0, sys.argv[1]); import web
for d in sys.argv[2:]:
    ip, ttl = web.lookup(d); c = web.connect(d, ip, timeout=2); c.request("GET", "/"); r = c.getresponse(); print(d, ip, ttl, r.status); assert r.status == 200
Y
OK=0; for i in $(seq 1 30); do python3 $W/reach.py $PWD $SHOP $COPY 2>$W/reach.err && OK=1 && break || sleep 2; done
[ $OK = 1 ] || { echo "the shops cannot be reached by name"; cat $W/reach.err; docker logs dns | tail; exit 1; }
kubectl get pods -A -o wide | grep -vE "kube-system|local-path"; kubectl get ingress -A
