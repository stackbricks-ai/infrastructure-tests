# Shared by all steps.
cd "$(dirname "${BASH_SOURCE[0]}")"; . ./versions.env; O=${OUT:-$PWD/results}; W=/tmp/demo; mkdir -p $O $W/dns
export CA=$W/ca.crt DNS_IP=127.0.0.1 DNS_PORT=5300
SHOP=shop.test; COPY=shop-copy.test; TTL=${TTL:-30}
# clean: a trial needs a machine without the cluster of an earlier one. It stops before old results are emptied.
clean() { local c; for c in shop next; do ! kind get clusters 2>/dev/null | grep -qx $c || { echo "The cluster $c of an earlier run is still there. Remove it first: kind delete cluster --name $c"; exit 1; }; done; }
say() { echo; echo "=== $(date -u +%H:%M:%S) $*"; }
rec() { printf "%s\t%s\t%s\n" "$1" "$2" "${3:-}" | tee -a $O/times.tsv; }
now() { date +%s.%N; }; since() { echo "$(now) $1" | awk '{printf "%.0f", $1-$2}'; }
event() { printf "%s\t%s\n" "$(now)" "$*" | tee -a $O/events.tsv; }
fill() { sed "s/\$NS/$2/g; s/\$DOMAIN/$3/g" $1; }   # fill <file> <namespace> <domain>
oldip() { kubectl -n ingress-nginx get svc ingress-nginx-controller -o jsonpath='{.status.loadBalancer.ingress[0].ip}'; }
newip() { kubectl -n edge get gateway edge -o jsonpath='{.status.addresses[0].value}'; }
# point <domain> <address>: changes the address of a shop in the name server, like a change in the DNS panel
point() { touch $W/dns/hosts; { grep -v " $1 " $W/dns/hosts || true; echo "$2 $1 www.$1 help.$1 #"; } > $W/hosts.new; cat $W/hosts.new > $W/dns/hosts; event "$1 now points to $2"; }
