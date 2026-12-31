#!/usr/bin/env bash
# Runs our NIS2 check for Windows (../nis2-check/windows/check-windows.ps1) on both servers and times it.
# The check reads only. The lists in the folder company say who works here and which machines exist.
# The results of 31 December in the folder results are from the check before it had a part for domain accounts.
# Then it tries the part for domain accounts: it plants three faults in the domain and runs the check again.
# Pass marks, written before the first run:
#  1 fresh office, both servers: florin, who left on 30 November, is named as an open account
#  2 the domain controller's own machine account is not named as an account without a person
#  3 on the domain controller the administrators are read, not left "by hand"
#  4 planted: an account "scanner" that belongs to nobody and needs no password is named on both servers
#  5 planted: dan put straight into Domain Admins is named as an everyday account with administrator rights
#  6 planted: elena, in a group that is inside Domain Admins, is named too
#  7 started under a local account that cannot read the domain, the check says NOT READ and the controls become by_hand
cd "$(dirname "$0")"; . ./lib.sh
DC=${DC:-210}; FS=${FS:-211}; R=results/domain-accounts; W=work; mkdir -p $R $W; : > $R/nis2-time.tsv; : > $R/nis2-domain.tsv
run(){ # run ID NAME FILE
  put $1 ../nis2-check/windows/check-windows.ps1 'C:\lab'; for f in company/*.csv; do put $1 $f 'C:\lab\company'; done
  t=$SECONDS; T=1800 win $1 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\lab\check-windows.ps1 -Company C:\lab\company -Out C:\lab\result.tsv | Out-Null; Get-Content C:\lab\result.tsv' | hide > $R/$3
  printf '%s\t%s seconds\t%s controls: %s\n' "$2" "$((SECONDS-t))" "$(grep -c '^[A-Z]' $R/$3)" "$(cut -f2 $R/$3 | grep . | sort | uniq -c | awk '{printf "%s%s %s", s, $1, $2; s=", "}')" | tee -a $R/nis2-time.tsv; }
hide(){ sed -E 's/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(\/[0-9]+)/(address in the lab network)\1/g'; }   # our lab addresses do not go into the results
mark(){ printf '%s\t%s\t%s\n' "$1" "$2" "$3" | tee -a $R/nis2-domain.tsv; }
has(){ grep "^$2" $R/$1 | grep -q -- "$3"; }   # has FILE CONTROL TEXT
ok(){ if "$@"; then echo pass; else echo FAIL; fi; }; both(){ has nis2-DC01$1.tsv "$2" "$3" && has nis2-FS01$1.tsv "$2" "$3"; }

echo "== fresh office"
run $DC DC01 nis2-DC01.tsv; run $FS FS01 nis2-FS01.tsv
mark 1 "$(ok both '' PR.AA-05.5 'left: florin')" "florin named as open on both servers"
mark 2 "$(ok eval '! grep -q "DC01\\$" $R/nis2-DC01.tsv')" "the machine account DC01\$ is not named"
mark 3 "$(ok eval 'has nis2-DC01.tsv PR.AA-05.4 "administrator groups of the domain: Administrator" && ! has nis2-DC01.tsv PR.AA-05.4 by_hand')" "administrators read on the domain controller"

echo "== three planted faults"
OU='OU=Office,DC=office,DC=example,DC=test'
win $DC "New-ADUser -Name scanner -SamAccountName scanner -Path '$OU' -PasswordNotRequired \$true -Enabled \$true
  New-ADGroup -Name Helpers -GroupScope Global -Path '$OU'; Add-ADGroupMember Helpers elena; Add-ADGroupMember 'Domain Admins' dan,Helpers"
run $DC DC01 nis2-DC01-planted.tsv; run $FS FS01 nis2-FS01-planted.tsv
mark 4 "$(ok eval 'both -planted PR.AA-01.1 "no person on the list: scanner; domain accounts marked as needing no password: scanner" && both -planted PR.AA-01.1 partly')" "scanner named on both servers"
mark 5 "$(ok eval 'both -planted PR.AA-05.4 "missing.everyday accounts with administrator rights: dan"')" "dan named as an everyday administrator on both servers"
mark 6 "$(ok both -planted PR.AA-05.4 'administrator rights: dan elena;')" "elena, inside a group inside Domain Admins, named on both servers"

echo "== started under a local account"
LP="Loc-$(openssl rand -hex 9)-D4"; printf '%s\n' "$LP" > $W/local
win $FS "New-LocalUser localadmin -Password (ConvertTo-SecureString '$LP' -AsPlainText -Force) | Out-Null; Add-LocalGroupMember -SID S-1-5-32-544 -Member localadmin
  schtasks /create /f /tn nis2local /sc once /st 23:59 /rl HIGHEST /ru FS01\\localadmin /rp '$LP' /tr 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\\lab\\check-windows.ps1 -Company C:\\lab\\company -Out C:\\lab\\local.tsv' | Out-Null
  Remove-Item C:\\lab\\local.tsv -ErrorAction SilentlyContinue; schtasks /run /tn nis2local | Out-Null
  foreach (\$i in 1..90) { Start-Sleep 2; if ((Test-Path C:\\lab\\local.tsv) -and (schtasks /query /tn nis2local /fo csv | ConvertFrom-Csv).Status -eq 'Ready') { break } }
  Get-Content C:\\lab\\local.tsv; schtasks /delete /f /tn nis2local | Out-Null; Remove-LocalUser localadmin" | hide > $R/nis2-FS01-local-account.tsv
mark 7 "$(ok eval '[ "$(grep -c "^PR.AA-0[15].[145].by_hand.NOT READ: domain accounts" $R/nis2-FS01-local-account.tsv)" = 3 ]')" "under a local account the three controls say NOT READ and by_hand"
