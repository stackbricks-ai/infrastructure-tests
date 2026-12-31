# NIS2 technical check for one Windows server. On a server that is joined to a domain it also reads the accounts of the domain. Reads only: it changes no settings, accounts, services or files,
# except the result file that it writes. Run it in PowerShell as an administrator, with the customer's administrator present.
#   .\check-windows.ps1 -Company .\company -Out .\result.tsv
# Status: in_place, partly, missing, or by_hand when the server alone cannot show the answer.
# A reading that fails is named in the result, and its control becomes by_hand. It never looks clean.
# The domain accounts can be read only when the script runs under a domain account or as the system account.
param([string]$Company = "$PSScriptRoot\company", [string]$Out = "$PSScriptRoot\result.tsv")
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Write-Error 'Start PowerShell as an administrator.'; exit 1 }
$ErrorActionPreference = 'SilentlyContinue'
$lines = New-Object System.Collections.Generic.List[string]
$failed = @{}
function Get-Reading($name, [scriptblock]$what) { try { $ErrorActionPreference = 'Stop'; & $what } catch { $failed[$name] = "$($_.Exception.Message)".Split("`n")[0].Trim() } }
function St($code, $status, $evidence, $needs = @()) {
  $no = @($needs | Where-Object { $failed.ContainsKey($_) })
  if ($no.Count) { $status = 'by_hand'; $evidence = "NOT READ: $(($no | ForEach-Object { "$_ ($($failed[$_]))" }) -join ', '). $evidence" }
  $l = "$code`t$status`t$evidence"; $lines.Add($l); Write-Output $l }
function List($x) { $x = @($x | Where-Object { $_ }); if ($x.Count) { $x -join ' ' } else { 'none' } }
function Csv($f) { $p = Join-Path $Company $f; if (Test-Path $p) { @(Import-Csv $p) } else { @() } }
$people = Csv 'people.csv'; $os = Get-CimInstance Win32_OperatingSystem; $today = Get-Date

# Inventory
$listed = @((Csv 'machines.csv').name) -contains $env:COMPUTERNAME
St 'ID.AM-01.1' $(if ($listed) { 'in_place' } else { 'partly' }) "this server is on the equipment list: $listed; $($os.Caption) $($os.Version)"
$own = 'svchost','lsass','wininit','services','spoolsv','System','Idle'
$tcp = Get-Reading 'open ports' { Get-NetTCPConnection -State Listen } | Where-Object { $_.LocalAddress -notin '127.0.0.1','::1' }
$prog = $tcp | ForEach-Object { (Get-Process -Id $_.OwningProcess).ProcessName } | Sort-Object -Unique | Where-Object { $_ -notin $own }
$unk = $prog | Where-Object { $_ -notin @((Csv 'software.csv').process) }
St 'ID.AM-02.1' $(if ($unk) { 'partly' } else { 'in_place' }) "programs that accept connections, besides Windows itself: $(List $prog); not on the list: $(List $unk)" 'open ports'

# Sign-in. A domain controller has no local accounts: there the accounts of the domain take their place.
$domain = (Get-CimInstance Win32_ComputerSystem).PartOfDomain; $dc = $os.ProductType -eq 2
$all = @(if (-not $dc) { Get-Reading 'accounts' { Get-LocalUser } }); $users = @($all | Where-Object Enabled)
$known = @($people.account) + @($people.account | ForEach-Object { "$_-admin" })
$shared = $users.Name | Where-Object { $_ -notin $known }
$noexp = $users | Where-Object { -not $_.PasswordRequired } | ForEach-Object Name
# Domain accounts of people only: the accounts of computers are left out. Administrator groups are followed through groups inside groups.
$dOn = @(); $dAdm = @(); $loc = @(if (-not $dc) { 'accounts' }); $dom = @(if ($domain) { 'domain accounts' })
function DirFind($filter, $props) { $q = New-Object DirectoryServices.DirectorySearcher([adsi]'', $filter, [string[]]$props); $q.PageSize = 500; $q.FindAll() }
if ($domain) {
  $dAll = @(Get-Reading 'domain accounts' { DirFind '(&(objectCategory=person)(objectClass=user))' 'samaccountname','useraccountcontrol','lastlogontimestamp','whencreated' | ForEach-Object { $p = $_.Properties; $uac = [int]$p['useraccountcontrol'][0]
    [pscustomobject]@{ Name = [string]$p['samaccountname'][0]; Enabled = -not ($uac -band 2); NoPassword = [bool]($uac -band 32); Last = $(if ($p['lastlogontimestamp'].Count) { [datetime]::FromFileTime($p['lastlogontimestamp'][0]) }); Created = [datetime]$p['whencreated'][0] } } })
  $dOn = @($dAll | Where-Object Enabled)
  $dAdm = @(Get-Reading 'domain administrators' { $sid = (New-Object Security.Principal.SecurityIdentifier(([adsi]'').objectSid[0], 0)).Value
    foreach ($g in "$sid-512", "$sid-518", "$sid-519", 'S-1-5-32-544') { foreach ($grp in DirFind "(objectSid=$g)" 'distinguishedname') { $dn = ([string]$grp.Properties['distinguishedname'][0]).Replace('\', '\5c').Replace('*', '\2a').Replace('(', '\28').Replace(')', '\29')
      DirFind "(&(objectCategory=person)(objectClass=user)(|(memberOf:1.2.840.113556.1.4.1941:=$dn)(primaryGroupID=$($g.Split('-')[-1]))))" 'samaccountname' | ForEach-Object { [string]$_.Properties['samaccountname'][0] } } } }) | Sort-Object -Unique | Where-Object { $_ -in $dOn.Name }
}
$dShared = $dOn.Name | Where-Object { $_ -notin $known }; $dNoPw = @($dOn | Where-Object NoPassword).Name
$ev = "enabled accounts that belong to no person on the list: $(List $shared); accounts marked as needing no password: $(List $noexp); joined to a domain: $domain"
if ($dc) { $ev = "a domain controller has no local accounts; joined to a domain: True" }
if ($domain) { $ev += "; enabled domain accounts that belong to no person on the list: $(List $dShared); domain accounts marked as needing no password: $(List $dNoPw)" }
St 'PR.AA-01.1' $(if ($shared -or $noexp -or $dShared -or $dNoPw) { 'partly' } else { 'in_place' }) $ev ($loc + $dom)
$rdp = (Get-Reading 'Remote Desktop setting' { Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections }).fDenyTSConnections -eq 0
$nla = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp').UserAuthentication -eq 1
$ssh = (Get-Service sshd).Status -eq 'Running'; $winrm = (Get-Service WinRM).Status -eq 'Running' -and ($tcp.LocalPort -contains 5985 -or $tcp.LocalPort -contains 5986)
$base = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\Credential Providers'
$third = Get-ChildItem $base | ForEach-Object { $id = $_.PSChildName; $dll = (Get-ItemProperty "Registry::HKEY_CLASSES_ROOT\CLSID\$id\InprocServer32").'(default)'; if ($dll) { $f = [Environment]::ExpandEnvironmentVariables($dll); if (-not (Split-Path $f)) { $f = "$env:SystemRoot\System32\$f" }; $co = (Get-Item $f).VersionInfo.CompanyName; if ($co -and $co -notmatch 'Microsoft') { (Get-ItemProperty $_.PSPath).'(default)' } } } | Sort-Object -Unique
$st = if (-not $rdp -and -not $ssh -and -not $winrm) { 'in_place' } elseif ($third) { 'by_hand' } else { 'missing' }
St 'PR.AA-03.2' $st "Remote Desktop on: $rdp, network level authentication: $nla; SSH on: $ssh; PowerShell remoting on: $winrm; second-step program installed: $(List $third)$(if ($st -ne 'in_place') { '. Try a sign-in with the customer, because a gateway in front may ask for the second step' })" 'Remote Desktop setting','open ports'
$shut = @($all | Where-Object { -not $_.Enabled }).Name
$adm = @(if (-not $dc) { @(Get-Reading 'administrators' { Get-LocalGroupMember -SID S-1-5-32-544 }).Name | ForEach-Object { ($_ -split '\\')[-1] } })
$daily = @($adm | Where-Object { $_ -notin $shut }) + @($dAdm) | Where-Object { $_ -notmatch '-admin$' -and $_ -and $_ -notin 'Administrator','Domain Admins' } | Sort-Object -Unique
$laps = [bool](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\LAPS').BackupDirectory -or [bool](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Policies\LAPS').BackupDirectory
$ev = "everyday accounts with administrator rights: $(List $daily); $(if ($dc) { 'Windows LAPS does not apply: a domain controller has no local administrator' } else { "Windows LAPS sets a different administrator password on each machine: $laps" })"
if ($domain) { $ev += "; open accounts in the administrator groups of the domain: $(List $dAdm)" }
St 'PR.AA-05.4' $(if ($daily) { 'missing' } elseif (-not $laps -and -not $dc) { 'partly' } else { 'in_place' }) $ev ($loc + @(if (-not $dc) { 'administrators' }) + $dom + @(if ($domain) { 'domain administrators' }))
$left = @($people | Where-Object { $_.left -and [datetime]$_.left -le $today }).account
$open = @($users.Name) + @($dOn.Name) | Where-Object { $_ -and ($_ -in $left -or ($_ -replace '-admin$') -in $left) } | Sort-Object -Unique
$idle = @($dOn | Where-Object { ($_.Last -and $_.Last -lt $today.AddDays(-90)) -or (-not $_.Last -and $_.Created -lt $today.AddDays(-90)) }).Name
St 'PR.AA-05.5' $(if ($open) { 'missing' } else { 'by_hand' }) "open accounts of people who left: $(List $open)$(if ($domain) { "; open domain accounts with no sign-in for 90 days: $(List $idle)" }); ask who closes accounts, and how fast" ($loc + $dom)

# Updates. Dates are the end of extended support, from Microsoft's lifecycle pages.
$end = @{ '9600'='2023-10-10'; '14393'='2027-01-12'; '17763'='2029-01-09'; '20348'='2031-10-14'; '26100'='2034-11-14' }[$os.BuildNumber]
$old = $end -and ([datetime]$end -lt $today); $wait = $null; $names = @()
try { $s = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher(); $r = $s.Search("IsInstalled=0 and IsHidden=0 and Type='Software'"); $sec = @($r.Updates | Where-Object { $_.MsrcSeverity -or ($_.Categories | Where-Object { $_.Name -match 'Security' }) }); $wait = $sec.Count; $names = $sec | ForEach-Object { ($_.KBArticleIDs | ForEach-Object { "KB$_" }) } } catch { }
$last = (Get-HotFix | Where-Object InstalledOn | Sort-Object InstalledOn | Select-Object -Last 1).InstalledOn
$au = (Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'); $svc = (Get-Service wuauserv).StartType
$auto = $svc -ne 'Disabled' -and $au.NoAutoUpdate -ne 1
$st = if ($old -or $wait -gt 0) { 'missing' } elseif ($null -eq $wait) { 'by_hand' } elseif (-not $auto) { 'partly' } else { 'in_place' }
St 'PR.PS-02.1' $st "security updates waiting: $(if ($null -eq $wait) { 'the search failed' } else { "$wait $(List $names)" }); last update installed: $(if ($last) { $last.ToString('yyyy-MM-dd') } else { 'unknown' }); automatic updates on: $auto; support ends: $(if ($end) { $end } else { 'look up build ' + $os.BuildNumber })"

# Network
$prof = Get-Reading 'firewall' { Get-NetFirewallProfile -PolicyStore ActiveStore }; $off = $prof | Where-Object { $_.Enabled -ne 'True' -or $_.DefaultInboundAction -eq 'Allow' } | ForEach-Object Name
$ports = $tcp.LocalPort | Sort-Object -Unique
$anyIn = Get-Reading 'firewall rules' { Get-NetFirewallRule -PolicyStore ActiveStore -Direction Inbound -Action Allow -Enabled True }
$risky = foreach ($x in $anyIn) { $pf = $x | Get-NetFirewallPortFilter; if ($pf.Protocol -eq 'TCP') { $hit = @(22,135,139,445,1433,3306,3389,5432,5985,5986) | Where-Object { $_ -in $ports -and ($pf.LocalPort -contains "$_") }; if ($hit) { $af = $x | Get-NetFirewallAddressFilter; if ($af.RemoteAddress -contains 'Any') { $hit } } } }
$risky = $risky | Sort-Object -Unique
St 'PR.IR-01.1' $(if ($off) { 'missing' } elseif ($risky) { 'partly' } else { 'in_place' }) "firewall off, or open by default, for: $(List $off); administration, file and database ports open to every address: $(List $risky); ports in use: $(List $ports)" 'firewall','firewall rules','open ports'
$ip = Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -notmatch 'Loopback' } | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" }
St 'PR.IR-01.2' 'by_hand' "this server: $(List $ip). Scan from an office computer and compare the networks"

# Logs
$log = Get-Reading 'security log' { Get-WinEvent -ListLog Security }; $first = (Get-Reading 'security log' { Get-WinEvent -LogName Security -MaxEvents 1 -Oldest }).TimeCreated; $days = if ($first) { [math]::Round(($today - $first).TotalDays) } else { 'unknown' }
$fwd = [bool](Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\EventLog\EventForwarding\SubscriptionManager').PSObject.Properties.Where({ $_.Name -match '^\d+$' })
$agent = Get-Service | Where-Object { $_.Status -eq 'Running' -and $_.Name -match '^(Wazuh|OssecSvc|Splunk|nxlog|winlogbeat|elastic|AzureMonitor|HealthService$)|syslog' } | ForEach-Object Name
St 'PR.PS-04.1' $(if ($fwd -or $agent) { 'by_hand' } else { 'partly' }) "security log: $([math]::Round($log.MaximumSizeInBytes/1MB)) MB, mode $($log.LogMode), oldest message $days days old; sent to another machine: Windows forwarding $fwd, programs: $(List $agent)$(if ($fwd -or $agent) { '. Send a test message and find it at the other end' })" 'security log'
St 'PR.PS-04.4' $(if ($fwd -or $agent) { 'by_hand' } else { 'missing' }) "$(if ($fwd -or $agent) { 'stop the logs with the customer and time the alert' } else { 'the logs leave this server nowhere, so nothing can notice when they stop' })"

# Backups
$bk = $null; $tgt = @(); $sys = $false
if (Get-Command Get-WBSummary) { $bk = (Get-WBSummary).LastSuccessfulBackupTime; if ($bk -and $bk.Year -lt 2000) { $bk = $null }; $set = Get-WBBackupSet | Sort-Object BackupTime | Select-Object -Last 1; if ($set) { $tgt = "$($set.BackupTarget)"; $sys = "$($set.RecoverableItems)" -match 'SystemState|BareMetal' } }
$soft = Get-Service | Where-Object { $_.Name -match 'Veeam|Acronis|Altaro|Nakivo|BackupExec|Datto|Bacula|Cobian|obengine' } | ForEach-Object Name
$here = $tgt -and ($tgt -match '^[A-Z]:' -or $tgt -match 'localhost|127\.0\.0\.1' -or $tgt -match [regex]::Escape($env:COMPUTERNAME))
$st = if (-not $bk -and $soft) { 'by_hand' } elseif (-not $bk -or ($today - $bk).TotalDays -gt 7) { 'missing' } else { 'partly' }
St 'PR.DS-11.1' $st "Windows Server Backup, last good copy: $(if ($bk) { $bk.ToString('yyyy-MM-dd HH:mm') } else { 'none' }), kept on: $(List $tgt), on this same server: $([bool]$here); other backup programs: $(List $soft). The order asks for almost continuous copies of critical data"
$rt = Csv 'restore-tests.csv' | Select-Object -Last 1
St 'PR.DS-11.2' $(if ($rt -and [datetime]$rt.date -gt $today.AddYears(-1)) { 'in_place' } else { 'missing' }) "last recorded restore test: $(if ($rt) { "$($rt.date) $($rt.what)" } else { 'none' })"
St 'PR.DS-11.3' 'by_hand' 'ask to see the copy in the second location, with its date'
St 'PR.DS-11.4' $(if ($rt) { 'by_hand' } else { 'missing' }) "$(if ($rt) { 'compare the test with the continuity plan' } else { 'no recorded test to compare with the continuity plan' })"
St 'PR.DS-11.5' $(if ($sys) { 'in_place' } elseif ($soft) { 'by_hand' } else { 'missing' }) "Windows settings (system state) in the last Windows Server Backup copy: $([bool]$sys)"
[IO.File]::WriteAllLines([IO.Path]::GetFullPath($Out), $lines)   # plain UTF-8
