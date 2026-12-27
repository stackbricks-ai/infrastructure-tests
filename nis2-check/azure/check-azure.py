#!/usr/bin/env python3
"""NIS2 technical check for one Azure subscription. Every call is an HTTP GET. The Reader role is meant to be enough.
Runs in Azure Cloud Shell, or anywhere with the Azure CLI signed in (az login).
  python3 check-azure.py --subscription <id> --company ./company --out result.tsv
Status: in_place, partly, missing, or by_hand when the subscription alone cannot show the answer.
Accounts, second steps and people who left are in Microsoft Entra ID, so run check-m365.ps1 for them."""
import argparse, csv, datetime as dt, json, os, re, subprocess, urllib.error, urllib.parse, urllib.request
ap = argparse.ArgumentParser(); ap.add_argument('--subscription', required=True); ap.add_argument('--company', default='company'); ap.add_argument('--out', default='result.tsv')
a = ap.parse_args(); now = dt.datetime.now(dt.timezone.utc); rows = []; refused = []; SUB = f'/subscriptions/{a.subscription}'
BASE = os.environ.get('AZURE_TEST_ENDPOINT', 'https://management.azure.com')   # the other address is for our own tests, and gets no real token
token = 'test' if 'AZURE_TEST_ENDPOINT' in os.environ else subprocess.run(['az', 'account', 'get-access-token', '--resource', 'https://management.azure.com/', '--query', 'accessToken', '-o', 'tsv'], capture_output=True, text=True, check=True).stdout.strip()

def st(code, status, evidence):
    if isinstance(status, tuple): evidence = status[1] + evidence; status = status[0]
    rows.append((code, status, evidence)); print(code, status, evidence, sep='\t')
def lst(x, n=8): x = list(dict.fromkeys(x)); return 'none seen' if not x else ' '.join(x[:n]) + (f' and {len(x)-n} more' if len(x) > n else '')
def rd(f):
    p = os.path.join(a.company, f); return list(csv.DictReader(open(p))) if os.path.exists(p) else []
def get(name, path, version, one=False):
    """All pages of one GET call. A refused or failed call is recorded under its name."""
    url = f'{BASE}{path}?api-version={version}'; out = []
    try:
        while url:
            if not url.startswith(BASE + '/'): raise ValueError('next page is on another address')
            with urllib.request.urlopen(urllib.request.Request(url, headers={'Authorization': f'Bearer {token}'}), timeout=60) as r: d = json.load(r)
            if one: return d
            out += d.get('value', []); url = d.get('nextLink')
        return out
    except (urllib.error.URLError, ValueError, OSError) as e:
        refused.append(name); print('failed:', name, getattr(e, 'code', e)); return {} if one else out
def judged(needs, bad, status_bad, status_ok='in_place', absent=False):
    """bad: something wrong was seen, or with absent=True something needed was not found."""
    no = [r for r in needs if r in refused]
    if no and (absent or not bad): return 'by_hand', 'NOT READ: ' + ', '.join(no) + '. '
    return (status_bad if bad else status_ok), ('Partly read, failed: ' + ', '.join(no) + '. ' if no else '')
P = lambda x: x.get('properties') or {}
rg = lambda i: i.split('/')[4]; short = lambda i: i.rstrip('/').split('/')[-1]; low = lambda s: (s or '').lower()

vms = get('virtual machines', f'{SUB}/providers/Microsoft.Compute/virtualMachines', '2026-04-01')
sql = get('SQL servers', f'{SUB}/providers/Microsoft.Sql/servers', '2025-01-01')
pg = get('PostgreSQL servers', f'{SUB}/providers/Microsoft.DBforPostgreSQL/flexibleServers', '2026-10-01'); my = get('MySQL servers', f'{SUB}/providers/Microsoft.DBforMySQL/flexibleServers', '2024-12-30')
sto = get('storage accounts', f'{SUB}/providers/Microsoft.Storage/storageAccounts', '2026-09-01')
VM, DB, STO = ['virtual machines'], ['SQL servers', 'PostgreSQL servers', 'MySQL servers'], ['storage accounts']; dbs = sql + pg + my

# Inventory
noown = [x['name'] for x in vms + dbs + sto if 'owner' not in {k.lower() for k in (x.get('tags') or {})}]
st('ID.AM-01.1', judged(VM + DB + STO, noown, 'partly'), f'{len(vms)} servers, {len(dbs)} database servers and {len(sto)} storage accounts; without an owner tag: {lst(noown)}')
st('ID.AM-02.1', 'by_hand', f'check the software on each server with the server scripts: {lst([v["name"] for v in vms])}')

# Sign-in
pwvm = [v['name'] for v in vms if (((P(v).get('osProfile') or {}).get('linuxConfiguration')) or {}).get('disablePasswordAuthentication') is False]
keys = [s['name'] for s in sto if P(s).get('allowSharedKeyAccess') is not False]
st('PR.AA-01.1', judged(VM + STO, pwvm or keys, 'partly', 'by_hand'), f'Linux servers that accept a password: {lst(pwvm)}; storage accounts that accept a shared key: {lst(keys)}. The accounts of people are in Entra ID')
st('PR.AA-03.2', 'by_hand', 'the second step is set in Entra ID, so take the answer from the Microsoft 365 check')
ROLES = {'8e3af657-a8ff-443c-a75c-2fe8c4bcb635': 'Owner', 'b24988ac-6180-42a0-ab88-20f7382dd24c': 'Contributor', '18d7d88d-d35e-4fb5-a5c3-7773c20a72d9': 'User Access Administrator'}
ra = [(ROLES[short(P(r)['roleDefinitionId'])], P(r).get('principalType'), P(r)['principalId']) for r in get('role assignments', f'{SUB}/providers/Microsoft.Authorization/roleAssignments', '2022-04-01') if short(P(r).get('roleDefinitionId', '')) in ROLES and low(P(r).get('scope')).rstrip('/') in (low(SUB), '')]
direct = [f'{r}:{i}' for r, t, i in ra if t == 'User']
st('PR.AA-05.4', judged(['role assignments'], direct, 'partly', 'by_hand'), f'people with a permanent administrator role on the whole subscription: {lst(direct)}; groups and programs: {lst([f"{r}:{t}" for r, t, i in ra if t != "User"])}. Look up the names in Entra ID and compare them with the everyday accounts')
st('PR.AA-05.5', 'by_hand', 'compare the names above with the list of people who left. Closing the account in Entra ID also closes this access')

# Updates
late, unk, old = [], [], []
for v in vms:
    i = (P(v).get('storageProfile') or {}).get('imageReference') or {}; s = low(f"{i.get('offer')} {i.get('sku')}")
    if re.search(r'(^|\D)(2008|2012|2016)(\D|$)', s) and 'windowsserver' in s: old.append(f"{v['name']}({i.get('sku')})")
    if re.search(r'(14|16|18|20)[._]04', s): old.append(f"{v['name']}({i.get('sku')})")
    n = get('update state of ' + v['name'], f"{v['id']}/instanceView", '2026-04-01', True); q = (n.get('patchStatus') or {}).get('availablePatchSummary') or {}
    if q.get('criticalAndSecurityPatchCount') is None: unk.append(v['name'])
    elif q['criticalAndSecurityPatchCount'] > 0: late.append(f"{v['name']}({q['criticalAndSecurityPatchCount']})")
st('PR.PS-02.1', judged(VM, late or old, 'missing', 'by_hand' if unk else 'in_place'), f'critical and security updates waiting: {lst(late)}; built from a system near or past its end of support: {lst(old)}; no update report from: {lst(unk)}. A server may have been upgraded since it was built, so check it')

# Network
def ports(r): return [x for x in [r.get('destinationPortRange')] + (r.get('destinationPortRanges') or []) if x]
def world(r): return any(low(x) in ('*', 'internet', 'any', '0.0.0.0/0', '::/0') for x in [r.get('sourceAddressPrefix')] + (r.get('sourceAddressPrefixes') or []) if x)
nsg = get('network security groups', f'{SUB}/providers/Microsoft.Network/networkSecurityGroups', '2026-07-01')
wide = [f"{g['name']}:{'all' if p == '*' else p}" for g in nsg if P(g).get('networkInterfaces') or P(g).get('subnets') for r in map(P, P(g).get('securityRules') or []) if r.get('direction') == 'Inbound' and r.get('access') == 'Allow' and world(r) for p in ports(r) if p not in ('80', '443')]
dbopen = []
for s in sql:
    for f in get('SQL firewall of ' + s['name'], f"{s['id']}/firewallRules", '2025-01-01'):
        if P(f).get('startIpAddress') == '0.0.0.0': dbopen.append(f"{s['name']}:{'any Azure customer' if P(f).get('endIpAddress') == '0.0.0.0' else 'up to ' + P(f).get('endIpAddress', '')}")
stopen = [s['name'] for s in sto if low(P(s).get('publicNetworkAccess')) != 'disabled' and (P(s).get('networkAcls') or {}).get('defaultAction') != 'Deny']
st('PR.IR-01.1', judged(['network security groups'] + STO + ['SQL servers'] + [r for r in refused if r.startswith('SQL firewall')], wide or dbopen or stopen, 'missing' if wide or dbopen else 'partly'), f'ports open to the whole internet, besides 80 and 443: {lst(wide)}; databases open too widely: {lst(dbopen)}; storage open to every network: {lst(stopen)}')
pub = [d['name'] for d in sql if low(P(d).get('publicNetworkAccess')) != 'disabled'] + [d['name'] for d in pg + my if low((P(d).get('network') or {}).get('publicNetworkAccess')) == 'enabled']
nic = get('network interfaces', f'{SUB}/providers/Microsoft.Network/networkInterfaces', '2026-07-01')
pubvm = [short(P(n)['virtualMachine']['id']) for n in nic if P(n).get('virtualMachine') and any(P(c).get('publicIPAddress') for c in P(n).get('ipConfigurations') or [])]
st('PR.IR-01.2', judged(DB + ['network interfaces'], pub or pubvm, 'partly', 'by_hand'), f'databases with a public address: {lst(pub)}; servers with a public address: {lst(pubvm)}. Compare the networks with the drawing')

# Logs
ds = get('activity log export', f'{SUB}/providers/Microsoft.Insights/diagnosticSettings', '2021-05-01-preview'); dest = []
for d in ds:
    cats = {low(l.get('category')) for l in P(d).get('logs') or [] if l.get('enabled')}
    every = any(low(l.get('categoryGroup')) == 'alllogs' and l.get('enabled') for l in P(d).get('logs') or [])
    if every or {'administrative', 'security'} <= cats: dest += [k for k in ('workspaceId', 'storageAccountId', 'eventHubAuthorizationRuleId', 'marketplacePartnerId') if P(d).get(k)]
ws = {low(w['id']): P(w).get('retentionInDays') for w in get('log workspaces', f'{SUB}/providers/Microsoft.OperationalInsights/workspaces', '2026-03-01')}
keep = [f"{short(P(d)['workspaceId'])}:{ws.get(low(P(d)['workspaceId']), '?')} days" for d in ds if P(d).get('workspaceId')]
st('PR.PS-04.1', judged(['activity log export'], not dest, 'missing', 'by_hand', True), f'activity log with administrative and security events exported to: {lst(dest)}; kept in: {lst(keep)}. Azure itself keeps it for 90 days. Send a test message from each server too')
def leaves(c): return [x for y in c.get('allOf') or [] for x in ([y] + (y.get('anyOf') or []))]
al = [x['name'] for x in get('activity log alerts', f'{SUB}/providers/Microsoft.Insights/activityLogAlerts', '2020-10-01') if P(x).get('enabled') is not False and ((P(x).get('actions') or {}).get('actionGroups')) and any(low(l.get('equals')) == 'microsoft.insights/diagnosticsettings/delete' for l in leaves(P(x).get('condition') or {}))]
st('PR.PS-04.4', judged(['activity log alerts'], not al, 'missing', 'by_hand', True), f'alerts when the log export is deleted: {lst(al)}. Test one with the customer')

# Backups
vaults = get('backup vaults', f'{SUB}/providers/Microsoft.RecoveryServices/vaults', '2026-11-01'); saved = {}
for v in vaults:
    for i in get('backups in ' + v['name'], f"{v['id']}/backupProtectedItems", '2026-10-01'):
        if P(i).get('sourceResourceId') or P(i).get('virtualMachineId'): saved[low(P(i).get('sourceResourceId') or P(i).get('virtualMachineId'))] = P(i)
BK = ['backup vaults'] + [r for r in refused if r.startswith('backups in ')]
nob = [v['name'] for v in vms if low(v['id']) not in saved]
def age(p):
    try: return (now - dt.datetime.fromisoformat(re.sub(r'\.\d+', '', p['lastBackupTime']).replace('Z', '+00:00'))).total_seconds() / 3600
    except (KeyError, ValueError, TypeError): return 1e9
stale = [short(k) for k, p in saved.items() if age(p) > 26 or low(p.get('lastBackupStatus')) not in ('completed', 'healthy')]
days = [f"{d['name']}:{(P(d).get('backup') or {}).get('backupRetentionDays')} days" for d in pg + my]
st('PR.DS-11.1', judged(VM + BK, nob or stale, 'missing', 'by_hand'), f'servers without a backup: {lst(nob)}; last backup failed or older than 26 hours: {lst(stale)}; database copies kept: {lst(days)}. Compare how often copies are made with how much data the company can lose')
rt = rd('restore-tests.csv'); fresh = rt and rt[-1]['date'] >= (now.date() - dt.timedelta(365)).isoformat()
st('PR.DS-11.2', 'in_place' if fresh else 'missing', f"last recorded restore test: {rt[-1]['date'] + ' ' + rt[-1]['what'] if rt else 'none'}")
red = {v['name']: (P(v).get('redundancySettings') or {}).get('standardTierStorageRedundancy') for v in vaults}
geo = [n for n, r in red.items() if low(r).startswith('geo')] + [d['name'] for d in pg + my if low((P(d).get('backup') or {}).get('geoRedundantBackup')) == 'enabled']
lock = [v['name'] for v in vaults if low(((P(v).get('securitySettings') or {}).get('immutabilitySettings') or {}).get('state')) in ('locked', 'unlocked')]
st('PR.DS-11.3', judged(['backup vaults', 'PostgreSQL servers', 'MySQL servers'], not geo, 'missing', 'by_hand', True), f'copies also kept in a second region: {lst(geo)}; vaults that refuse early deletion: {lst(lock)}. All of this is still with one provider and one account, so ask about a separate copy')
st('PR.DS-11.4', 'by_hand' if rt else 'missing', 'compare the test with the continuity plan' if rt else 'no recorded test to compare with the continuity plan')
st('PR.DS-11.5', 'by_hand', 'ask how the subscription would be rebuilt: code, templates or notes, and where they are kept')
if refused: print('failed calls:', lst(refused, 40))
with open(a.out, 'w') as f: f.writelines('\t'.join(r) + '\n' for r in rows); f.write('failed\t-\t' + lst(refused, 40) + '\n')
