# Runs check-m365.ps1 against the simulated answers in answers/, which make-answers.py builds with Microsoft's own library.
# It proves the logic, the addresses and the field names. It proves nothing about a real organisation.
$ErrorActionPreference = 'Stop'; Set-Location $PSScriptRoot; New-Item -ItemType Directory -Force results | Out-Null
$global:mode = ''; $global:data = $null; $global:calls = New-Object System.Collections.Generic.List[string]
function Get-MgContext { [pscustomobject]@{ Scopes = @('User.Read.All') } }
function Invoke-MgGraphRequest { param($Method, $Uri, $OutputType)
  $global:calls.Add("$Method $Uri"); if ($Method -ne 'GET') { throw "only GET is allowed, not $Method" }
  $path = ($Uri -replace '^https://graph\.microsoft\.com/v1\.0/', '') -replace '\?.*$', ''
  if ($global:mode -eq 'no-access') { throw 'Forbidden (403)' }
  $d = $global:data.$path; if ($null -eq $d) { throw "Not found (404): $path" }
  if ($d -isnot [array]) { return $d }
  if ($d.Count -gt 2 -and $Uri -notmatch 'skiptoken') { return [pscustomobject]@{ value = $d[0..1]; '@odata.nextLink' = "https://graph.microsoft.com/v1.0/${path}?`$skiptoken=2" } }   # two pages
  [pscustomobject]@{ value = $(if ($Uri -match 'skiptoken') { $d[2..($d.Count-1)] } else { $d }) } }
foreach ($m in 'before', 'after', 'no-access') {
  $global:mode = $m; $global:data = Get-Content "answers/$(if ($m -eq 'after') { 'after' } else { 'before' }).json" -Raw | ConvertFrom-Json -NoEnumerate
  $apps = if ($m -eq 'after') { "process,use,owner`nKeepit Backup,backup,ana" } else { 'process,use,owner' }; New-Item -ItemType Directory -Force company_run | Out-Null; Copy-Item company/* company_run/ -Force; $apps | Set-Content company_run/software.csv
  "== $m"; & ./check-m365.ps1 -Company ./company_run -Out "$PSScriptRoot/results/$m.tsv" }
Remove-Item company_run -Recurse
$na = Get-Content results/no-access.tsv | Where-Object { $_ -match '^(ID|PR)' } | ForEach-Object { $_.Split("`t")[1] }
$other = @($global:calls | Where-Object { $_ -notmatch '^GET ' }).Count
$line = "PowerShell $($PSVersionTable.PSVersion); $($global:calls.Count) calls, other than GET: $other; answers without rights that still look clean: $(@($na | Where-Object { $_ -in 'in_place', 'partly' }).Count)"; $line; $line | Set-Content results/summary.txt
if ($other -or ($na -contains 'in_place') -or ($na -contains 'partly') -or @($na | Where-Object { $_ -eq 'missing' }).Count -ne 2) { throw 'the trial failed' }
