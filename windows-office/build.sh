#!/usr/bin/env bash
# Builds a small invented Windows office on a Proxmox host: a domain controller and a file server,
# both Windows Server 2025 Standard (evaluation, 180 days, for testing only), with six invented
# people, three groups and three shared folders. Run it from a machine that reaches the host as "ssh lenovo".
# It needs the two discs in the host's ISO folder: winserver2025-eval.iso and virtio-win.iso.
set -uo pipefail
cd "$(dirname "$0")"; . ./lib.sh
DC=${DC:-210}; FS=${FS:-211}; DOMAIN=office.example.test; R=results; W=work; mkdir -p $R $W; chmod 700 $W
say(){ printf '%s\t%s\n' "$1" "$2" | tee -a $R/build.tsv; }
die(){ echo "STOP: $*"; exit 1; }
: > $R/build.tsv; t0=$SECONDS
# All passwords are made here and stay in the folder work, which is not published.
PASS="Lab-$(openssl rand -hex 9)-A1"; DSRM="Dsrm-$(openssl rand -hex 9)-B2"; printf '%s\n' "$PASS" > $W/admin; printf '%s\n' "$DSRM" > $W/dsrm
for u in ana bogdan carmen dan elena florin; do printf '%s %s\n' "$u" "Pw-$(openssl rand -hex 8)-c3"; done > $W/people

echo "== two machines install themselves"
make $DC DC01 4096 >/dev/null 2>&1 || die "DC01 was not created"; make $FS FS01 4096 >/dev/null 2>&1 || die "FS01 was not created"
up $DC || die "DC01 did not answer"; say "DC01 installed and answering" "$((SECONDS-t0)) seconds"
up $FS || die "FS01 did not answer"; say "FS01 installed and answering" "$((SECONDS-t0)) seconds"

echo "== the domain"
T=1500 win $DC "Install-WindowsFeature AD-Domain-Services -IncludeManagementTools | Out-Null; Install-ADDSForest -DomainName $DOMAIN -DomainNetbiosName OFFICE -InstallDns -SafeModeAdministratorPassword (ConvertTo-SecureString '$DSRM' -AsPlainText -Force) -Force -WarningAction SilentlyContinue | Select-Object -Expand Status"
sleep 60; up $DC; for i in $(seq 60); do [ "$(T=60 win $DC '(Get-ADDomain).DNSRoot' 2>/dev/null)" = "$DOMAIN" ] && break; sleep 10; done
[ "$i" -lt 60 ] || die "the domain does not answer"; say "domain $DOMAIN answers" "$((SECONDS-t0)) seconds"
DCIP=$(win $DC '(Get-NetIPAddress -AddressFamily IPv4 | Where-Object InterfaceAlias -notlike "Loopback*").IPAddress | Select-Object -First 1')

echo "== people and groups"
win $DC "New-ADOrganizationalUnit -Name Office -Path 'DC=office,DC=example,DC=test'
  'Engineering','Management','Staff' | ForEach-Object { New-ADGroup -Name \$_ -GroupScope Global -Path 'OU=Office,DC=office,DC=example,DC=test' }"
while read -r u p; do win $DC "New-ADUser -Name $u -SamAccountName $u -Path 'OU=Office,DC=office,DC=example,DC=test' -AccountPassword (ConvertTo-SecureString '$p' -AsPlainText -Force) -Enabled \$true; Add-ADGroupMember Staff $u"; done < $W/people
win $DC "Add-ADGroupMember Engineering ana,dan,florin; Add-ADGroupMember Management carmen"
say "people and groups" "$(win $DC '@(Get-ADUser -Filter * -SearchBase "OU=Office,DC=office,DC=example,DC=test").Count') people, $(win $DC '@(Get-ADGroup -Filter * -SearchBase "OU=Office,DC=office,DC=example,DC=test").Count') groups"

echo "== the file server joins and gets its folders"
win $FS "Set-DnsClientServerAddress -InterfaceIndex (Get-NetAdapter | Where-Object Status -eq Up | Select-Object -First 1).ifIndex -ServerAddresses $DCIP
  Add-Computer -DomainName $DOMAIN -Credential (New-Object pscredential('OFFICE\\Administrator',(ConvertTo-SecureString '$PASS' -AsPlainText -Force))) -Restart -Force"
sleep 45; up $FS; for i in $(seq 60); do [ "$(T=60 win $FS '(Get-CimInstance Win32_ComputerSystem).Domain' 2>/dev/null)" = "$DOMAIN" ] && break; sleep 10; done
[ "$i" -lt 60 ] || die "FS01 did not join"; say "FS01 joined the domain" "$((SECONDS-t0)) seconds"
# Each folder: administrators and the system have full control, one group may change files, nobody else gets in.
win $FS "Install-WindowsFeature FS-FileServer | Out-Null
  foreach (\$s in @(@('Common','Staff'),@('Engineering','Engineering'),@('Management','Management'))) { \$p = 'C:\\Shares\\' + \$s[0]; New-Item -ItemType Directory \$p -Force | Out-Null
    icacls \$p /inheritance:r /grant 'BUILTIN\\Administrators:(OI)(CI)F' 'NT AUTHORITY\\SYSTEM:(OI)(CI)F' ('OFFICE\\' + \$s[1] + ':(OI)(CI)M') | Out-Null
    New-SmbShare -Name \$s[0] -Path \$p -FullAccess 'BUILTIN\\Administrators' -ChangeAccess ('OFFICE\\' + \$s[1]) | Out-Null }
  # 600 invented files, about 120 MB, so that a restore has something to prove
  \$r = New-Object Random 7; foreach (\$s in 'Common','Engineering','Management') { 1..200 | ForEach-Object { \$b = New-Object byte[] (\$r.Next(20000, 400000)); \$r.NextBytes(\$b); [IO.File]::WriteAllBytes(('C:\\Shares\\' + \$s + '\\invented-' + \$_ + '.bin'), \$b) } }"
say "folders and files" "$(win $FS '(Get-SmbShare | Where-Object Path -like "C:\Shares\*").Count') shared folders, $(win $FS '(Get-ChildItem C:\Shares -Recurse -File).Count') files, $(win $FS '[math]::Round((Get-ChildItem C:\Shares -Recurse -File | Measure-Object Length -Sum).Sum/1MB)') MB"

echo "== does it work"
./check-office.sh | tee -a $R/build.tsv
say "whole build" "$((SECONDS-t0)) seconds"
grep -q FAIL $R/build.tsv && exit 1 || exit 0
