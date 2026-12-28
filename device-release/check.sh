#!/usr/bin/env bash
# Scans, starts and signs the two device images.
set -uo pipefail
R=results; mkdir -p $R; : > $R/summary.tsv
say(){ printf '%s\t%s\t%s\n' "$1" "$2" "$3" | tee -a $R/summary.tsv; }
{ syft version; grype version; cosign version; qemu-system-arm --version; } 2>&1 | grep -E '^Version|GitVersion|QEMU emul|Application' | tee $R/tools.txt
git clone -q --depth 1 https://git.kernel.org/pub/scm/linux/security/vulns.git vulns; echo "kernel records: $(ls vulns/cve/published/*/CVE-*.json | wc -l)" | tee -a $R/tools.txt
for V in "$@"; do
  D=out-$V; grype -q "sbom:$D/device.cdx.json" -o json --file "$D/scan.json"
  python3 -I count.py "$D/device.cdx.json" "$D/scan.json" "$D/kernel-files.txt" vulns "$R/findings-$V.tsv" | tee "$R/count-$V.json"
  j(){ python3 -I -c "import json,sys;d=json.load(open('$R/count-$V.json'));print($1)"; }
  say "$V component list" "$(j "d['components_on_device']") components on the device, $(j "d['build_tools_in_list']") build tools" "built in $(cat "$D/build-seconds.txt") seconds"
  say "$V applications" "$(j "d['apps']") findings, $(j "d['apps_patched']") already patched, $(j "d['apps_open']") open" "$(j "len(d['apps_open_high'])") open are high or critical"
  say "$V kernel" "$(j "d['kernel']") findings, $(j "d['kernel_labels'].get('not compiled',0)") in code that is not on the device" "$(j "sum(v for k,v in d['kernel_labels'].items() if k.startswith('open'))") left, $(j "d['kernel_open_high']") high or critical"
  cp "$D/rootfs.ext2" "$D/run.ext2"
  timeout 180 qemu-system-arm -M versatilepb -kernel "$D/zImage" -dtb "$D/versatile-pb.dtb" -drive "file=$D/run.ext2,if=scsi,format=raw" -append "rootwait root=/dev/sda console=ttyAMA0,115200" -serial stdio -monitor none -net nic,model=rtl8139 -net user -display none -no-reboot > "$D/boot.log" 2>&1 < /dev/null
  tr -d '\r' < "$D/boot.log" | grep -a '^DEVICE' | tee "$R/boot-$V.txt"
  say "$V starts" "$(grep -c '^DEVICE' "$R/boot-$V.txt") lines from the device" "$(grep -q '^DEVICE ready' "$R/boot-$V.txt" && echo pass || echo FAIL)"
  k=$(sed -n 's/^DEVICE kernel //p' "$R/boot-$V.txt"); python3 -I - "$D/device.cdx.json" "$R/boot-$V.txt" <<'P' | tee "$R/match-$V.txt"
import json,re,sys
c={x["name"]:x.get("version","") for x in json.load(open(sys.argv[1]))["components"]}
b=dict(re.match(r"DEVICE (\S+) (.*)",l).groups() for l in open(sys.argv[2]) if l.count(" ")>1)
for n,k in (("linux","kernel"),("busybox","busybox"),("libopenssl","openssl"),("libcurl","curl"),("dropbear","dropbear")):
    d=b.get(k,"?"); v=c.get(n,"missing"); print(f"{n}: list {v}, device {d}, {'same' if v and v in d else 'DIFFERENT'}")
print("C library in the list:", [f"{n} {v}" for n,v in c.items() if "libc" in n and "curl" not in n or "toolchain" in n], "| on the device:", b.get("libc"))
P
  say "$V list matches the running device" "$(grep -c ', same' "$R/match-$V.txt") of 5 versions" "$([ "$(grep -c ', same' "$R/match-$V.txt")" = 5 ] && echo pass || echo CHECK)"
done
# The list has no entry for the C library, because it came with a ready-made compiler package. Look it up by hand.
L=$(sed -n 's/.*release version \([0-9.]*[0-9]\).*/\1/p' "$R/boot-${*: -1}.txt")
printf '{"bomFormat":"CycloneDX","specVersion":"1.6","version":1,"components":[{"bom-ref":"glibc","type":"library","name":"glibc","version":"%s","cpe":"cpe:2.3:a:gnu:glibc:%s:*:*:*:*:*:*:*"}]}' "$L" "$L" > glibc.cdx.json
say "C library $L, missing from the list" "$(grype -q sbom:glibc.cdx.json -o json | tee glibc.json | python3 -I -c "import json,sys;m=json.load(sys.stdin)['matches'];print(len({x['vulnerability']['id'] for x in m}),'findings,',len({x['vulnerability']['id'] for x in m if x['vulnerability']['severity'] in ('High','Critical')}),'high or critical')")" "-"
L="${*: -1}"; D=out-$L; export COSIGN_PASSWORD=$(openssl rand -hex 16); K=$(mktemp -d); ( cd "$K" && cosign generate-key-pair >/dev/null 2>&1 )
( cd "$D" && sha256sum zImage versatile-pb.dtb rootfs.ext2 device.cdx.json > SHA256SUMS && cosign sign-blob --yes --key "$K/cosign.key" --tlog-upload=false --bundle SHA256SUMS.bundle SHA256SUMS >/dev/null 2>&1 )
v(){ cosign verify-blob --key "$K/cosign.pub" --insecure-ignore-tlog=true --bundle "$D/SHA256SUMS.bundle" "$D/SHA256SUMS" >/dev/null 2>&1; a=$?; ( cd "$D" && sha256sum -c --quiet SHA256SUMS >/dev/null 2>&1 ); b=$?; }
v; say "genuine image" "signature $a, checksums $b" "$([ $a = 0 ] && [ $b = 0 ] && echo pass || echo FAIL)"
printf x >> "$D/rootfs.ext2"; v; say "image changed by one byte" "signature $a, checksums $b" "$([ $b != 0 ] && echo 'pass, change detected' || echo FAIL)"
( cd "$D" && sha256sum zImage versatile-pb.dtb rootfs.ext2 device.cdx.json > SHA256SUMS ); v; say "image and checksum list changed" "signature $a" "$([ $a != 0 ] && echo 'pass, change detected' || echo FAIL)"
rm -rf "$K"; for V in "$@"; do cp "out-$V/device.cdx.json" "$R/device-$V.cdx.json"; done
