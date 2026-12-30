#!/bin/bash
# For the next test: the same cluster with the move already done and Ingress NGINX removed. About five minutes.
# KUBE=v1.36.4 ./ready.sh does the same on another version. OUT says where the notes go.
set -uo pipefail; export OUT=${OUT:-$(cd "$(dirname "$0")" && pwd)/results-ready}; . "$(dirname "$0")/lib.sh"; clean; exec > >(tee $O/log.txt) 2>&1; ALL=$(now)
./1-before.sh || exit 1; ./2-beside.sh || exit 1; for d in $SHOP $COPY; do point $d $(newip); done; sleep $((TTL + 35)); ./4-remove.sh || exit 1
for s in "shop $SHOP" "shop-copy $COPY"; do set -- $s; FAST=1 python3 check.py $2 dns $O/$1.tsv; done
grep -v "	70 s" results/end_shop.tsv > $W/expected.tsv; BAD=0; for s in shop shop-copy; do python3 compare.py $W/expected.tsv $O/$s.tsv || BAD=1; done
rec "ready for the next test" $(since $ALL) "$([ $BAD = 0 ] && echo "every answer as at the end of the trial" || echo "SOME ANSWERS DIFFER")"; exit $BAD
