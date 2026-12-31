#!/usr/bin/env bash
# Checks that the office works: the domain answers, the file server trusts it, people reach only
# their own folders, and every file has the checksum it had after the build.
cd "$(dirname "$0")"; . ./lib.sh
DC=${DC:-210}; FS=${FS:-211}; W=work; R=results
row(){ printf '%s\t%s\t%s\n' "$1" "$2" "$3"; }
d=$(T=120 win $DC '(Get-ADDomain).DNSRoot + ", " + @(Get-ADUser -Filter * -SearchBase "OU=Office,DC=office,DC=example,DC=test").Count + " people"')
row "domain answers" "$d" "$([ "$d" = "office.example.test, 6 people" ] && echo pass || echo FAIL)"
s=$(T=120 win $FS 'Test-ComputerSecureChannel'); row "file server trusts the domain" "$s" "$([ "$s" = True ] && echo pass || echo FAIL)"
# A sign-in over the network with a person's own password, from the domain controller to the file server.
try(){ local p; p=$(awk -v u="$1" '$1==u{print $2}' $W/people)
  T=120 win $DC "net use \\\\FS01.office.example.test\\$2 /user:OFFICE\\$1 '$p' 2>&1 | Out-Null; if (\$LASTEXITCODE -eq 0) { try { \$n = (Get-ChildItem \\\\FS01.office.example.test\\$2 -ErrorAction Stop).Count; \"reads \$n files\" } catch { 'refused' }; net use \\\\FS01.office.example.test\\$2 /delete /y | Out-Null } else { 'refused' }"; }
a=$(try ana Engineering); b=$(try bogdan Engineering); c=$(try bogdan Common); m=$(try ana Management)
row "ana (engineering) opens Engineering" "$a" "$([ "$a" = "reads 200 files" ] && echo pass || echo FAIL)"
row "bogdan (office) opens Engineering" "$b" "$([ "$b" = refused ] && echo 'pass, refused' || echo FAIL)"
row "bogdan (office) opens Common" "$c" "$(case $c in "reads 20"[01]" files") echo pass;; *) echo FAIL;; esac)"
row "ana (engineering) opens Management" "$m" "$([ "$m" = refused ] && echo 'pass, refused' || echo FAIL)"
# One checksum over the checksums of all files, in name order.
sum=$(T=600 win $FS '$h = Get-ChildItem C:\Shares -Recurse -File | Sort-Object FullName | ForEach-Object { (Get-FileHash $_.FullName -Algorithm SHA256).Hash }; $sha = [Security.Cryptography.SHA256]::Create(); ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($h -join ""))) -replace "-","").Substring(0,16) + " " + $h.Count')
if [ -f $R/files.sum ]; then row "files compared with the build" "$sum" "$([ "$sum" = "$(cat $R/files.sum)" ] && echo 'pass, identical' || echo FAIL)"; else echo "$sum" > $R/files.sum; row "files after the build" "$sum" "-"; fi
