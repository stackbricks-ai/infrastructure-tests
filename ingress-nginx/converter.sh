#!/bin/bash
# What the converter of the Kubernetes project makes of our old routes, without any correction by hand.
set -uo pipefail; . "$(dirname "$0")/lib.sh"; C=$O/converter; mkdir -p $C
curl -sSfL https://github.com/kubernetes-sigs/ingress2gateway/releases/download/$INGRESS2GATEWAY/ingress2gateway_Linux_x86_64.tar.gz | tar xz -C $W ingress2gateway && $W/ingress2gateway version
$W/ingress2gateway print --help 2>&1 | grep -E "^ +(-|--)" | cut -c1-200 > $C/options.txt
$W/ingress2gateway print --providers=ingress-nginx --emitter=envoy-gateway --namespace shop-copy > $C/output.yaml 2> $C/messages.txt; echo "exit $?"; cut -c1-300 $C/messages.txt | tail -40
[ -s $C/output.yaml ] || exit 0
grep -E "^kind:" $C/output.yaml | sort | uniq -c
sed 's/gatewayClassName: .*/gatewayClassName: edge/' $C/output.yaml > $W/converted.yaml; kubectl apply -f $W/converted.yaml 2>&1 | tee $C/apply.txt
G=$(kubectl -n shop-copy get gateway -o name | head -1); [ -n "$G" ] || exit 0; kubectl -n shop-copy wait $G --for=condition=Programmed --timeout=120s; sleep 10
IP=$(kubectl -n shop-copy get $G -o jsonpath='{.status.addresses[0].value}'); echo "address $IP"
kubectl -n shop-copy get gateway,httproute,securitypolicy,backendtrafficpolicy -o json | jq -r '.items[] | . as $i | (.status.parents // .status.ancestors // [.status])[] | (.conditions // [])[] | [$i.kind, $i.metadata.name, .type, .status, .message] | @tsv' | sort -u > $C/status.tsv; grep -v "	True	" $C/status.tsv
[ -n "$IP" ] && { FAST=1 python3 check.py $COPY $IP $C/check.tsv; python3 compare.py $O/before_copy_fast.tsv $C/check.tsv | tee $C/compare.txt; rec "converter without corrections: questions with another answer" "$(sed -n '1s/.*same, \([0-9]*\) different.*/\1/p' $C/compare.txt)" "of $(wc -l < $C/check.tsv)"; }
kubectl delete -f $W/converted.yaml --wait=true 2>&1 | tail -20

say "can the new gateway read the old password file?"   # one MD5 entry and one bcrypt entry, tried on the test copy only
kubectl -n shop-copy create secret generic admin-users-old --from-file=.htpasswd=$W/auth; kubectl -n shop-copy patch securitypolicy admin --type=merge -p '{"spec":{"basicAuth":{"users":{"name":"admin-users-old"}}}}'; sleep 8
{ kubectl -n shop-copy get securitypolicy admin -o json | jq -r '.status.ancestors[0].conditions[] | [.type, .status, .message] | @tsv'
python3 - $COPY $(newip) <<'Y'
import base64, sys; sys.path.insert(0, "."); import web
for name, h in (("no password", {}), ("the right password", {"Authorization": "Basic " + base64.b64encode(b"owner:demo-owner").decode()})):
    c = web.connect(sys.argv[1], sys.argv[2]); c.request("GET", "/admin", headers=h); print(name, c.getresponse().status, sep="\t")
Y
} | tee $O/old_passwords.txt
kubectl -n shop-copy patch securitypolicy admin --type=merge -p '{"spec":{"basicAuth":{"users":{"name":"admin-users-new"}}}}'; kubectl -n shop-copy delete secret admin-users-old; sleep 5
