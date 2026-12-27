# NIS2 technical check for one Microsoft 365 organisation (Entra ID, Intune, backup). Every call is a GET to Microsoft Graph.
# First sign in with read rights only. An administrator of the customer must agree to them:
#   Install-Module Microsoft.Graph.Authentication
#   Connect-MgGraph -ContextScope Process -Scopes User.Read.All,Device.Read.All,Application.Read.All,Policy.Read.All,RoleManagement.Read.Directory,AuditLog.Read.All,LicenseAssignment.Read.All,DeviceManagementManagedDevices.Read.All,BackupRestore-Control.Read.All
#   .\check-m365.ps1 -Company .\company -Out .\result.tsv ; Disconnect-MgGraph
# A call that fails is named in the result, and its control becomes by_hand. It never looks clean.
param([string]$Company = "$PSScriptRoot/company", [string]$Out = "$PSScriptRoot/result.tsv")
$ErrorActionPreference = 'Stop'; $base = 'https://graph.microsoft.com/'; $today = Get-Date; $failed = @{}; $lines = New-Object System.Collections.Generic.List[string]
$ctx = Get-MgContext; if (-not $ctx) { Write-Error 'Sign in first, as described at the top of this file.'; exit 1 }
$write = @($ctx.Scopes | Where-Object { $_ -match 'Write|FullControl|AccessAsUser' }); if ($write.Count) { Write-Warning "This sign-in can also change things: $($write -join ' '). Ask for read rights only." }
function Get-Graph($name, $path, [switch]$One, [switch]$First) {   # all pages of one GET call
  $url = "${base}v1.0/$path"; $all = @()
  try {
    while ($url) {
      if (-not $url.StartsWith($base)) { throw 'next page is on another address' }
      $r = Invoke-MgGraphRequest -Method GET -Uri $url -OutputType PSObject
      if ($One) { return $r }
      $all += @($r.value); $url = if ($First) { $null } else { $r.'@odata.nextLink' }
    }
  } catch { $failed[$name] = "$($_.Exception.Message)".Split("`n")[0].Trim() }
  if ($One) { return $null }; return , $all
}
function List($x, $n = 8) { $x = @($x | Where-Object { $_ } | Select-Object -Unique); if (-not $x.Count) { 'none seen' } elseif ($x.Count -gt $n) { "$($x[0..($n-1)] -join ' ') and $($x.Count - $n) more" } else { $x -join ' ' } }
function St($code, $status, $evidence, $needs = @()) {
  $no = @($needs | Where-Object { $failed.ContainsKey($_) }); if ($no.Count) { $status = 'by_hand'; $evidence = "NOT READ: $($no -join ', '). What we did see: $evidence" }
  $l = "$code`t$status`t$evidence"; $lines.Add($l); Write-Output $l }
function Csv($f) { $p = Join-Path $Company $f; if (Test-Path $p) { @(Import-Csv $p) } else { @() } }
function Local($upn) { "$upn".Split('@')[0].ToLower() }
$people = Csv 'people.csv'; $known = @($people.account | ForEach-Object { $_.ToLower(); "$($_.ToLower())-admin" }); $left = @($people | Where-Object { $_.left -and [datetime]$_.left -le $today }).account

$users = Get-Graph 'accounts' 'users?$select=id,userPrincipalName,accountEnabled,userType,assignedLicenses&$top=999'
$on = @($users | Where-Object { $_.accountEnabled }); $staff = @($on | Where-Object { $_.userType -ne 'Guest' }); $guests = @($on | Where-Object { $_.userType -eq 'Guest' })

# Inventory
$dev = Get-Graph 'devices' 'devices?$select=displayName,operatingSystem,operatingSystemVersion,approximateLastSignInDateTime,accountEnabled&$top=999'
$dev = @($dev | Where-Object { $_.accountEnabled }); $unl = $dev.displayName | Where-Object { $_ -notin @((Csv 'machines.csv').name) }
$quiet = $dev | Where-Object { $_.approximateLastSignInDateTime -and [datetime]$_.approximateLastSignInDateTime -lt $today.AddDays(-90) } | ForEach-Object displayName
St 'ID.AM-01.1' $(if ($unl) { 'partly' } else { 'in_place' }) "$($dev.Count) devices in Entra ID; not on the equipment list: $(List $unl); not used for 90 days: $(List $quiet)" 'devices'
$ms = 'f8cdef31-a31e-4b4a-93e4-5f571e91255a', '72f988bf-86f1-41af-91ab-2d7cd011db47'   # Microsoft's own organisations
$apps = Get-Graph 'connected programs' 'servicePrincipals?$select=displayName,appOwnerOrganizationId,accountEnabled,tags&$top=999'
$apps = @($apps | Where-Object { $_.accountEnabled -and $_.appOwnerOrganizationId -notin $ms -and $_.tags -contains 'WindowsAzureActiveDirectoryIntegratedApp' }).displayName
$new = $apps | Where-Object { $_ -notin @((Csv 'software.csv').process) }
$sku = Get-Graph 'licences' 'subscribedSkus'; $sku = @($sku | Where-Object { $_.capabilityStatus -eq 'Enabled' -and $_.consumedUnits -gt 0 }).skuPartNumber
St 'ID.AM-02.1' $(if ($new) { 'partly' } else { 'in_place' }) "licences in use: $(List $sku); programs of other companies with access: $(List $apps); not on the software list: $(List $new)" 'connected programs', 'licences'

# Sign-in
$strange = $staff.userPrincipalName | Where-Object { (Local $_) -notin $known }
St 'PR.AA-01.1' $(if ($strange) { 'partly' } else { 'in_place' }) "open accounts that belong to no person on the list: $(List $strange); guests: $($guests.Count). Shared mailboxes also show here, and their sign-in should be off" 'accounts'
$sd = Get-Graph 'security defaults' 'policies/identitySecurityDefaultsEnforcementPolicy' -One
$ca = Get-Graph 'conditional access' 'identity/conditionalAccess/policies'
$all = @($ca | Where-Object { $_.state -eq 'enabled' -and $_.conditions.users.includeUsers -contains 'All' -and $_.conditions.applications.includeApplications -contains 'All' -and ($_.grantControls.builtInControls -contains 'mfa' -or $_.grantControls.authenticationStrength) -and ($_.grantControls.operator -ne 'OR' -or (@($_.grantControls.builtInControls).Count + [int][bool]$_.grantControls.authenticationStrength) -le 1) })
$skip = @($all | ForEach-Object { @($_.conditions.users.excludeUsers) + @($_.conditions.users.excludeGroups) + @($_.conditions.users.excludeRoles) } | Where-Object { $_ })
$am = Get-Graph 'sign-in methods' 'policies/authenticationMethodsPolicy' -One; $weak = $am.authenticationMethodConfigurations | Where-Object { $_.state -eq 'enabled' -and $_.id -in 'Sms', 'Voice' } | ForEach-Object id
$reg = Get-Graph 'second-step report' 'reports/authenticationMethods/userRegistrationDetails'; $open = @($on.userPrincipalName)
$nomfa = $reg | Where-Object { -not $_.isMfaRegistered -and $_.userType -ne 'guest' -and $_.userPrincipalName -in $open } | ForEach-Object userPrincipalName
$forced = $sd.isEnabled -or $all.Count
St 'PR.AA-03.2' $(if (-not $forced) { 'missing' } elseif ($nomfa -or $skip.Count -or $weak) { 'partly' } else { 'in_place' }) "second step for everyone: $(if ($sd.isEnabled) { 'security defaults' } elseif ($all.Count) { "policy $(List $all.displayName)" } else { 'not required' }); exceptions in that policy: $($skip.Count); people without a second step set up: $(List $nomfa); weak methods allowed: $(List $weak)" 'accounts', 'security defaults', 'conditional access', 'sign-in methods', 'second-step report'
$roles = [ordered]@{ '62e90394-69f5-4237-9190-012177145e10' = 'Global'; 'e8611ab8-c189-46e8-94e1-60213ab1f814' = 'PrivilegedRole'; '7be44c8a-adaf-4e2a-84d6-ab2649e08a13' = 'PrivilegedAuthentication'; '194ae4cb-b126-40b2-bd5b-6091b380977d' = 'Security'; 'b1be1c3e-b65d-4f19-8427-f6fa0d97feb9' = 'ConditionalAccess'; '29232cdf-9323-42fd-ade2-1d097af3e4de' = 'Exchange'; 'f28a1f50-f6e7-4571-818b-6a12f2af6b6c' = 'SharePoint'; 'fe930be7-5e62-47db-91af-98c3a49a38b1' = 'User'; '9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3' = 'Application'; '158c047a-c907-4556-b7ef-446551a6b5f7' = 'CloudApplication' }
$ra = Get-Graph 'administrators' 'roleManagement/directory/roleAssignments?$expand=principal'
$adm = @($ra | Where-Object { $roles.Contains("$($_.roleDefinitionId)") -and $_.principal.userPrincipalName })
$daily = $adm | Where-Object { (Local $_.principal.userPrincipalName) -notmatch '-admin$' } | ForEach-Object { "$($_.principal.userPrincipalName):$($roles["$($_.roleDefinitionId)"])" }
$grp = @($ra | Where-Object { $roles.Contains("$($_.roleDefinitionId)") -and -not $_.principal.userPrincipalName }); $ga = @($adm | Where-Object { $roles["$($_.roleDefinitionId)"] -eq 'Global' })
St 'PR.AA-05.4' $(if ($daily) { 'missing' } elseif ($grp.Count -or $ga.Count -gt 4) { 'partly' } else { 'in_place' }) "everyday accounts with an administrator role: $(List $daily); global administrators: $($ga.Count); roles given to groups or programs: $($grp.Count), look at their members" 'administrators'
$gone = $on.userPrincipalName | Where-Object { (Local $_) -in $left -or ((Local $_) -replace '-admin$') -in $left }
$si = Get-Graph 'last sign-ins' 'users?$select=userPrincipalName,accountEnabled,signInActivity&$top=500'
$idle = $si | Where-Object { $_.accountEnabled -and $_.signInActivity.lastSignInDateTime -and [datetime]$_.signInActivity.lastSignInDateTime -lt $today.AddDays(-90) } | ForEach-Object userPrincipalName
St 'PR.AA-05.5' $(if ($gone) { 'missing' } else { 'by_hand' }) "open accounts of people who left: $(List $gone); not used for 90 days: $(if ($failed.ContainsKey('last sign-ins')) { 'could not be read, it may need an Entra ID P1 licence' } else { List $idle }). Ask who closes accounts, and how fast" 'accounts'

# Updates and network
$md = Get-Graph 'managed computers' 'deviceManagement/managedDevices?$select=deviceName,operatingSystem,osVersion,complianceState'
$bad = $md | Where-Object { $_.complianceState -eq 'noncompliant' } | ForEach-Object { "$($_.deviceName)($($_.osVersion))" }
St 'PR.PS-02.1' $(if ($bad) { 'partly' } else { 'by_hand' }) "Microsoft updates its own service. Computers managed by Intune: $(@($md).Count); against the company's own rules: $(List $bad). Check the versions of the others by hand" 'managed computers'
St 'PR.IR-01.1' 'by_hand' 'Microsoft runs this network. Check the office firewall and the servers with their own scripts'
St 'PR.IR-01.2' 'by_hand' 'Microsoft runs this network. Check the office network'

# Logs
$d = $today.ToUniversalTime().AddDays(-28).ToString('yyyy-MM-ddTHH:mm:ssZ'); $oldlog = Get-Graph 'account log' "auditLogs/directoryAudits?`$filter=activityDateTime le $d&`$top=1" -First
St 'PR.PS-04.1' 'by_hand' "account log still has entries older than 28 days: $([bool]@($oldlog | Where-Object { $_ }).Count). Microsoft keeps it for 7 days without a paid Entra ID licence and 30 days with one, so ask where it is exported. In Exchange Online PowerShell, run Get-AdminAuditLogConfig and check that UnifiedAuditLogIngestionEnabled is True" 'account log'
St 'PR.PS-04.4' 'by_hand' 'ask who gets an alert when the export stops, and test it with the customer'

# Backups
$bk = Get-Graph 'Microsoft 365 Backup' 'solutions/backupRestore' -One; $state = $bk.serviceStatus.status
$other = $apps | Where-Object { $_ -match 'Veeam|Acronis|AvePoint|Dropsuite|Datto|Keepit|Afi|SkyKick|Spanning|Barracuda|Synology|Backup' }
St 'PR.DS-11.1' $(if ($state -eq 'enabled' -or $other) { 'by_hand' } else { 'missing' }) "Microsoft 365 Backup: $(if ($state) { $state } else { 'no answer' }); other backup programs with access: $(List $other). Ask what is copied and how often. The recycle bin and old versions are not a separate copy" 'Microsoft 365 Backup', 'connected programs'
$rt = Csv 'restore-tests.csv' | Select-Object -Last 1
St 'PR.DS-11.2' $(if ($rt -and [datetime]$rt.date -gt $today.AddYears(-1)) { 'in_place' } else { 'missing' }) "last recorded restore test: $(if ($rt) { "$($rt.date) $($rt.what)" } else { 'none' })"
St 'PR.DS-11.3' 'by_hand' 'ask to see the copy outside Microsoft 365, with its date'
St 'PR.DS-11.4' $(if ($rt) { 'by_hand' } else { 'missing' }) "$(if ($rt) { 'compare the test with the continuity plan' } else { 'no recorded test to compare with the continuity plan' })"
St 'PR.DS-11.5' 'by_hand' 'ask whether the settings, policies and roles are written down or exported anywhere'
foreach ($k in $failed.Keys) { $l = "failed call`t-`t${k}: $($failed[$k])"; $lines.Add($l); Write-Output $l }
[IO.File]::WriteAllLines([IO.Path]::GetFullPath($Out), $lines)
