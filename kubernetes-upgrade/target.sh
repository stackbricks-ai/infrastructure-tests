#!/bin/bash
# Asks a fresh cluster of each version which interfaces it offers, so the check does not depend on a list from memory. About three minutes.
set -euo pipefail; . "$(dirname "$0")/lib.sh"
for v in $KUBE $NEW; do for all in default all; do   # "all" also switches on the test versions that are off by default
  { echo "kind: Cluster"; echo "apiVersion: kind.x-k8s.io/v1alpha4"; [ $all = default ] || echo 'runtimeConfig: {"api/all": "true"}'; echo "nodes: [{role: control-plane}]"; } > $W/ask.yaml
  kind create cluster --name ask --image kindest/node:$v --config $W/ask.yaml -q; K="kubectl --context kind-ask get --raw"
  for g in /api/v1 $($K /apis | jq -r '.groups[].versions[].groupVersion | "/apis/" + .'); do $K $g | jq -r '.groupVersion as $g | .resources[] | select(.name | contains("/") | not) | [$g, .kind] | @tsv'; done | sort -u > target/served-$v-$all.txt
  kind delete cluster --name ask -q
done; done
wc -l target/*
for all in default all; do echo "offered by $KUBE and no longer by $NEW ($all):"; comm -23 target/served-$KUBE-$all.txt target/served-$NEW-$all.txt; done
