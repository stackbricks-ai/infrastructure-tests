#!/usr/bin/env bash
# Runs our NIS2 check for Windows (../nis2-check/windows/check-windows.ps1) on both servers and times it.
# The check reads only. The lists in the folder company say who works here and which machines exist.
cd "$(dirname "$0")"; . ./lib.sh
DC=${DC:-210}; FS=${FS:-211}; R=results; mkdir -p $R; : > $R/nis2-time.tsv
for m in "$DC DC01" "$FS FS01"; do set -- $m
  put $1 ../nis2-check/windows/check-windows.ps1 'C:\lab'; for f in company/*.csv; do put $1 $f 'C:\lab\company'; done
  t=$SECONDS; T=1800 win $1 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\lab\check-windows.ps1 -Company C:\lab\company -Out C:\lab\result.tsv | Out-Null; Get-Content C:\lab\result.tsv' > $R/nis2-$2.tsv
  printf '%s\t%s seconds\t%s controls: %s\n' "$2" "$((SECONDS-t))" "$(grep -c '^[A-Z]' $R/nis2-$2.tsv)" "$(cut -f2 $R/nis2-$2.tsv | grep . | sort | uniq -c | awk '{printf "%s%s %s", s, $1, $2; s=", "}')" | tee -a $R/nis2-time.tsv
done
