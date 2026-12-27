# Trial on a throwaway Windows server: build gaps, check, correct, check again. Never run this on a machine that you need.
$ErrorActionPreference = 'Continue'; Set-Location $PSScriptRoot; New-Item -ItemType Directory -Force results | Out-Null
Start-Transcript results\log.txt -Force | Out-Null
function Pw { -join ((48..57)+(65..90)+(97..122) | Get-Random -Count 20 | ForEach-Object { [char]$_ }) + '!a1' }
function Snap {   # everything that the check must leave alone
  $o = @(); $o += Get-LocalUser | ForEach-Object { "$($_.Name) $($_.Enabled) $($_.PasswordRequired)" }; $o += (Get-LocalGroupMember Administrators).Name
  $o += Get-Service | ForEach-Object { "$($_.Name) $($_.StartType)" }; $o += Get-NetFirewallProfile | ForEach-Object { "$($_.Name) $($_.Enabled) $($_.DefaultInboundAction)" }
  $o += Get-NetFirewallRule | ForEach-Object { "$($_.Name) $($_.Enabled) $($_.Action)" }; $l = Get-WinEvent -ListLog Security; $o += "$($l.MaximumSizeInBytes) $($l.LogMode)"
  foreach ($k in 'HKLM\SOFTWARE\Policies','HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server','HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies') { $o += reg query $k /s }
  $o }
function Check($n) { $a = Snap; $t = Measure-Command { & .\check-windows.ps1 -Company .\company -Out "$PSScriptRoot\results\$n.tsv" | Out-Host }; $b = Snap; $d = Compare-Object $a $b
  "$n`t$([math]::Round($t.TotalSeconds)) seconds`tsettings changed by the check: $(@($d).Count) of $(@($a).Count) compared" | Note; $d | Out-Host }
function Note { process { $_ | Out-Host; $_ | Out-File -Append -Encoding ascii results\summary.txt } }
Remove-Item results\summary.txt -ErrorAction SilentlyContinue
"$((Get-CimInstance Win32_OperatingSystem).Caption) build $((Get-CimInstance Win32_OperatingSystem).BuildNumber), PowerShell $($PSVersionTable.PSVersion)" | Note

'=== build the gaps'
foreach ($u in 'ana','bogdan','maria','support') { New-LocalUser $u -Password (ConvertTo-SecureString (Pw) -AsPlainText -Force) | Out-Null; Add-LocalGroupMember Administrators $u }
Set-NetFirewallProfile -All -Enabled False
Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' fDenyTSConnections 0; Enable-NetFirewallRule -DisplayGroup 'Remote Desktop'; Restart-Service TermService -Force
$pg = Get-Service postgresql* | Select-Object -First 1; if ($pg) { Set-Service $pg.Name -StartupType Manual; Start-Service $pg.Name; "database: $($pg.Name) $((Get-Service $pg.Name).Status)" }
Set-Service wuauserv -StartupType Manual; Start-Service wuauserv
wevtutil sl Security /ms:20971520
Check before

'=== correct'
foreach ($u in 'maria','support') { Disable-LocalUser $u }
foreach ($u in 'bogdan','ana') { Remove-LocalGroupMember Administrators $u }
foreach ($u in 'ana','bogdan') { net user $u /passwordreq:yes | Out-Null }
New-LocalUser 'ana-admin' -Password (ConvertTo-SecureString (Pw) -AsPlainText -Force) | Out-Null; Add-LocalGroupMember Administrators 'ana-admin'; net user ana-admin /passwordreq:yes | Out-Null
Stop-Service sshd, WinRM -Force; Set-Service sshd -StartupType Disabled; Set-Service WinRM -StartupType Disabled
Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' fDenyTSConnections 1; Disable-NetFirewallRule -DisplayGroup 'Remote Desktop'
if ($pg) { Stop-Service $pg.Name -Force; Set-Service $pg.Name -StartupType Disabled }
Set-NetFirewallProfile -All -Enabled True -DefaultInboundAction Block
wevtutil sl Security /ms:1073741824
# A copy of a folder on a second disk, then a restore that is compared file by file
Install-WindowsFeature Windows-Server-Backup | Out-Host; Import-Module WindowsServerBackup
New-Item -ItemType Directory C:\shop, C:\back | Out-Null; 1..200 | ForEach-Object { "order $_ total $($_*3.5)" | Set-Content "C:\shop\$_.txt" }
"create vdisk file=C:\disk2.vhdx maximum=8000 type=expandable`nselect vdisk file=C:\disk2.vhdx`nattach vdisk`ncreate partition primary`nformat fs=ntfs quick label=copies`nassign letter=X" | Set-Content dp.txt; diskpart /s dp.txt | Select-Object -Last 3; Remove-Item dp.txt
wbadmin start backup -backupTarget:X: -include:C:\shop -vssFull -quiet | Select-Object -Last 6
$v = (Get-WBBackupSet | Select-Object -Last 1).VersionId; Rename-Item C:\shop shop-old
wbadmin start recovery "-version:$v" -itemType:File -items:C:\shop -recoveryTarget:C:\back -quiet | Select-Object -Last 4
$x = Get-ChildItem C:\shop-old -File | Get-FileHash | ForEach-Object Hash; $y = Get-ChildItem C:\back -File -Recurse | Get-FileHash | ForEach-Object Hash
$same = @($x).Count -eq 200 -and -not (Compare-Object $x @($y)); "restored files: $(@($y).Count), identical: $same" | Note
if ($same) { "$(Get-Date -Format yyyy-MM-dd),shop folder,restored next to the original,identical,ana" | Add-Content company\restore-tests.csv }
"name,use,owner`n$env:COMPUTERNAME,web shop,ana" | Set-Content company\machines.csv
'runneradmin,account of the test machine,' | Add-Content company\people.csv
'process,use,owner', 'dockerd,containers,ana', 'mqsvc,message queue,ana', 'vmms,virtual machines,ana' | Set-Content company\software.csv
Check after

'=== readings that fail must not look clean'
function Get-LocalUser { throw 'refused for the test' }; function Get-NetFirewallProfile { throw 'refused for the test' }
& .\check-windows.ps1 -Company .\company -Out "$PSScriptRoot\results\refused.tsv" | Out-Host
$bad = Get-Content results\refused.tsv | Where-Object { $_ -match '^PR\.(AA-01\.1|AA-05\.4|AA-05\.5|IR-01\.1)\t' -and $_ -notmatch '\tby_hand\tNOT READ' }
"refused readings that still look clean: $(@($bad).Count)" | Note
Stop-Transcript | Out-Null
