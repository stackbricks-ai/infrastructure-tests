#!/usr/bin/env bash
# A full restore of the office: copy both machines, delete them, bring them back from the copies,
# and check that the domain, the access rights and every file are as before. Times each step.
set -uo pipefail
cd "$(dirname "$0")"; . ./lib.sh
DC=${DC:-210}; FS=${FS:-211}; R=results; : > $R/restore.tsv
say(){ printf '%s\t%s\t%s\n' "$1" "$2" "${3:--}" | tee -a $R/restore.tsv; }
[ -f $R/files.sum ] || { echo "STOP: run build.sh first"; exit 1; }
./check-office.sh > $R/before-restore.tsv; grep -q FAIL $R/before-restore.tsv && { echo "STOP: the office does not work before the test"; exit 1; }
# One more file after the build, so the copy must hold today's state and not only the build.
T=120 win $FS 'Set-Content C:\Shares\Common\written-before-the-copy.txt "invented note"' >/dev/null
T=600 win $FS '$h = Get-ChildItem C:\Shares -Recurse -File | Sort-Object FullName | ForEach-Object { (Get-FileHash $_.FullName -Algorithm SHA256).Hash }; $sha = [Security.Cryptography.SHA256]::Create(); ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($h -join ""))) -replace "-","").Substring(0,16) + " " + $h.Count' > $R/files.sum

t=$SECONDS; ssh $H "vzdump $DC $FS --storage local --mode snapshot --compress zstd --quiet 1" || { echo "STOP: the copy failed"; exit 1; }
say "copy of both running machines" "$((SECONDS-t)) seconds" "$(ssh $H "du -ch /var/lib/vz/dump/vzdump-qemu-{$DC,$FS}-*.vma.zst | tail -1 | cut -f1") on the host"
ssh $H "for id in $DC $FS; do qm stop \$id; qm destroy \$id --purge 1 --destroy-unreferenced-disks 1; done" >/dev/null 2>&1
say "both machines deleted" "machines left: $(ssh $H "qm list | grep -cE ' (DC01|FS01) '")"

t=$SECONDS
for id in $DC $FS; do ssh $H "qmrestore \$(ls /var/lib/vz/dump/vzdump-qemu-$id-*.vma.zst | tail -1) $id --storage local-lvm >/dev/null 2>&1" || { echo "STOP: restore of $id failed"; exit 1; }; done
say "both machines written back" "$((SECONDS-t)) seconds"
# The domain controller starts first. In our first attempt both started together, and the file server
# reported its link to the domain as broken until we asked it to try again.
ssh $H "qm start $DC"; up $DC; for i in $(seq 60); do [ "$(T=60 win $DC '(Get-ADDomain).DNSRoot' 2>/dev/null)" = office.example.test ] && break; sleep 5; done
say "domain controller answers" "$((SECONDS-t)) seconds"
ssh $H "qm start $FS"; up $FS
for i in $(seq 60); do ./check-office.sh > $R/after-restore.tsv 2>/dev/null; grep -q FAIL $R/after-restore.tsv || break; sleep 10; done
say "office usable again, from the start of the restore" "$((SECONDS-t)) seconds" "$(grep -q FAIL $R/after-restore.tsv && echo FAIL || echo pass)"
cat $R/after-restore.tsv | tee -a $R/restore.tsv
ssh $H "rm -f /var/lib/vz/dump/vzdump-qemu-{$DC,$FS}-*"
grep -q FAIL $R/restore.tsv && exit 1 || exit 0
