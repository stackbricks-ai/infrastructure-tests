#!/usr/bin/env bash
# Runs one release three ways: outdated components, fixed components, altered file.
set -uo pipefail
R=results; O=out; mkdir -p $R $O; : > $R/summary.tsv
say(){ printf '%s\t%s\t%s\n' "$1" "$2" "$3" | tee -a $R/summary.tsv; }
t0=$SECONDS
# The trial updates the two components in package.json. Afterwards the old files come back, so it can run again.
K=$(mktemp -d); cp package.json package-lock.json "$K/"; trap 'cp "$K"/* .; rm -rf "$K" cosign.key cosign.pub' EXIT
rm -f cosign.key cosign.pub
syft version | sed -n 's/^Version: */syft /p' | tee $R/tools.txt
grype version | sed -n 's/^Version: */grype /p' | tee -a $R/tools.txt
cosign version 2>&1 | sed -n 's/^GitVersion: */cosign /p' | tee -a $R/tools.txt
build(){ # $1 = name, $2 = Dockerfile
  docker build -q -f "${2:-Dockerfile}" -t "demo:$1" . >/dev/null && docker save "demo:$1" -o "$O/$1.tar"
  syft -q "docker-archive:$O/$1.tar" -o "cyclonedx-json=$O/$1.cdx.json" -o "spdx-json=$O/$1.spdx.json"
  cp "$O/$1.cdx.json" "$R/"; jq '.components|length' "$O/$1.cdx.json"
}
scan(){ grype -q "sbom:$O/$1.cdx.json" -c scan-rules.yaml -o json > "$O/$1.scan.json"; code=$?
  jq -r '.matches[]|[.vulnerability.severity,.artifact.name,.artifact.version,(.vulnerability.fix.versions|join(" ")),.vulnerability.id]|@tsv' "$O/$1.scan.json" | sort > "$R/$1.scan.tsv"; return $code; }

n=$(build before); scan before; c=$?
say "1 outdated components: list" "$n components" "$([ "${n:-0}" -gt 2 ] && echo pass || echo FAIL)"
say "1 outdated components: scan" "exit $c, $(wc -l < $R/before.scan.tsv) findings" "$([ $c -ne 0 ] && echo 'pass, release stopped' || echo 'FAIL, not stopped')"

npm pkg set dependencies.lodash=4.18.1 dependencies.minimist=1.2.8 >/dev/null && npm install --package-lock-only --silent
n=$(build after); scan after; c=$?
say "2a fixed components, same image: scan" "exit $c, $(wc -l < $R/after.scan.tsv) findings" "$([ $c -eq 0 ] && echo 'pass, release allowed' || echo 'stopped by the base image')"
n=$(build after Dockerfile.lean); scan after; c=$?
say "2b fixed components, lean image: scan" "exit $c, $n components, $(wc -l < $R/after.scan.tsv) findings" "$([ $c -eq 0 ] && echo 'pass, release allowed' || echo 'FAIL, see list')"
say "2 fixed components: program runs" "$(docker run --rm demo:after --rows 2 | tr '\n' ' ')" "$(docker run --rm demo:after --rows 2 | grep -q '1001,50' && echo pass || echo FAIL)"

export COSIGN_PASSWORD=demo-only
cosign generate-key-pair >/dev/null 2>&1
( cd $O && sha256sum after.tar after.cdx.json after.spdx.json > SHA256SUMS )
cosign sign-blob --yes --key cosign.key --tlog-upload=false --bundle $O/SHA256SUMS.bundle $O/SHA256SUMS >/dev/null 2>$R/sign.err; s=$?
say "3 sign" "exit $s" "$([ $s -eq 0 ] && echo pass || echo FAIL)"
cosign verify-blob --key cosign.pub --insecure-ignore-tlog=true --bundle $O/SHA256SUMS.bundle $O/SHA256SUMS >/dev/null 2>$R/verify.err; v=$?
( cd $O && sha256sum -c --quiet SHA256SUMS ); h=$?
say "3 customer check, genuine file" "signature $v, checksum $h" "$([ $v -eq 0 ] && [ $h -eq 0 ] && echo pass || echo FAIL)"
printf 'x' >> $O/after.tar; ( cd $O && sha256sum -c --quiet SHA256SUMS >/dev/null 2>&1 ); h=$?
say "4 altered program" "checksum $h" "$([ $h -ne 0 ] && echo 'pass, change detected' || echo FAIL)"
( cd $O && sha256sum after.tar after.cdx.json after.spdx.json > SHA256SUMS )
cosign verify-blob --key cosign.pub --insecure-ignore-tlog=true --bundle $O/SHA256SUMS.bundle $O/SHA256SUMS >/dev/null 2>&1; v=$?
say "4 altered program and checksum list" "signature $v" "$([ $v -ne 0 ] && echo 'pass, change detected' || echo FAIL)"
say "time on the build machine" "$((SECONDS-t0)) seconds" "-"
grep -q FAIL $R/summary.tsv && exit 1 || exit 0
