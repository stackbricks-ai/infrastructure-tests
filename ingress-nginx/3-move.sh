#!/bin/bash
# Moves the test copy, then the shop, goes back once, and moves again, while requests keep coming. Nothing is removed here.
set -uo pipefail; . "$(dirname "$0")/lib.sh"; OLD=$(oldip); NEW=$(newip); echo "old $OLD, new $NEW"
# waits until no request came through the given entrance for 20 seconds, and says how long the last one took to stop
quiet() { python3 - $1 $2 $3 <<'P'
import sys, time
f, gate, since = sys.argv[1], sys.argv[2], float(sys.argv[3])
while True:
    last = max([float(l.split("\t")[0]) for l in open(f) if l.count("\t") == 5 and l.split("\t")[2] == gate] + [since])
    if time.time() - last > 20 or time.time() - since > 240: break
    time.sleep(1)
print(f"{last - since:.0f}")
P
}
say "preparation: old connections must not live forever"; event "part: preparation"
kubectl -n ingress-nginx patch configmap ingress-nginx-controller -p '{"data":{"keep-alive-requests":"10"}}'; sleep 30
say "test copy first"; event "part: test copy moved"; T=$(now); point $COPY $NEW; rec "test copy: seconds until the last request through the old gateway" "$(quiet $O/traffic_copy.tsv old $T)" "addresses remembered for $TTL s"
FAST=1 python3 check.py $COPY dns $O/moved_copy.tsv; python3 compare.py $O/before_copy_fast.tsv $O/moved_copy.tsv accepted.tsv > $O/compare_moved_copy.txt; echo "exit $?, $(head -1 $O/compare_moved_copy.txt)"
say "the shop"; event "part: shop moved"; T=$(now); point $SHOP $NEW; rec "shop: seconds until the last request through the old gateway" "$(quiet $O/traffic_shop.tsv old $T)" "addresses remembered for $TTL s"; sleep 30
say "the way back"; event "part: way back"; T=$(now); point $SHOP $OLD; rec "way back: seconds until the last request through the new gateway" "$(quiet $O/traffic_shop.tsv new $T)" "addresses remembered for $TTL s"; sleep 20
FAST=1 python3 check.py $SHOP dns $O/back_shop.tsv; python3 compare.py $O/before_shop_fast.tsv $O/back_shop.tsv > $O/compare_back_shop.txt; echo "exit $?, $(head -1 $O/compare_back_shop.txt)"
say "the shop again"; event "part: shop moved again"; T=$(now); point $SHOP $NEW; rec "shop again: seconds until the last request through the old gateway" "$(quiet $O/traffic_shop.tsv old $T)" "addresses remembered for $TTL s"; sleep 30
