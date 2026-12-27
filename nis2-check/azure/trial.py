#!/usr/bin/env python3
"""Runs check-azure.py against answers built with Microsoft's own Python libraries: with gaps, corrected, and without rights.
This proves the addresses, versions and field names against those libraries. It does not prove anything about a real subscription.
Needs: pip install azure-mgmt-compute azure-mgmt-network azure-mgmt-storage azure-mgmt-sql azure-mgmt-monitor azure-mgmt-recoveryservices
       azure-mgmt-recoveryservicesbackup azure-mgmt-authorization azure-mgmt-postgresqlflexibleservers azure-mgmt-loganalytics azure-mgmt-mysqlflexibleservers"""
import datetime as dt, glob, http.server, json, os, re, subprocess, sys, threading, azure.mgmt.compute as _c
from azure.mgmt.compute import models as C
from azure.mgmt.network import models as N
from azure.mgmt.storage import models as S
from azure.mgmt.sql import models as Q
from azure.mgmt.postgresqlflexibleservers import models as G
from azure.mgmt.monitor import models as M
from azure.mgmt.recoveryservices import models as V
from azure.mgmt.recoveryservicesbackup import models as B
from azure.mgmt.authorization.v2022_04_01 import models as A
from azure.mgmt.loganalytics import models as L
SUBID = '00000000-0000-0000-0000-000000000001'; SUB = '/subscriptions/' + SUBID; RG = SUB + '/resourceGroups/shop/providers/'; now = dt.datetime.now(dt.timezone.utc)
def js(x):
    if hasattr(x, 'as_dict') and hasattr(x, '_attribute_map'): return x.serialize(keep_readonly=True)
    return json.loads(json.dumps(x.as_dict(), default=str)) if hasattr(x, 'as_dict') else x
def res(kind, name, props=None, **kw): return {'id': f'{RG}{kind}/{name}', 'name': name, **({'properties': js(props)} if props is not None else {}), **kw}
def world(fixed):
    own = {'tags': {'Owner': 'ana'}} if fixed else {}; vid = RG + 'Microsoft.Compute/virtualMachines/shop-vm'
    vm = res('Microsoft.Compute/virtualMachines', 'shop-vm', C.VirtualMachineProperties(os_profile=C.OSProfile(linux_configuration=C.LinuxConfiguration(disable_password_authentication=fixed)), storage_profile=C.StorageProfile(image_reference=C.ImageReference(publisher='Canonical', offer='ubuntu-24_04-lts' if fixed else '0001-com-ubuntu-server-focal', sku='server' if fixed else '20_04-lts'))), **own)
    view = js(C.VirtualMachineInstanceView(patch_status=C.VirtualMachinePatchStatus(available_patch_summary=C.AvailablePatchSummary({'status': 'Succeeded', 'criticalAndSecurityPatchCount': 0 if fixed else 12}))))
    rule = lambda n, p, src: N.SecurityRule(name=n, properties=N.SecurityRulePropertiesFormat(protocol='Tcp', access='Allow', direction='Inbound', priority=100, destination_port_range=p, source_address_prefix=src))
    nsg = res('Microsoft.Network/networkSecurityGroups', 'shop-nsg', N.NetworkSecurityGroupPropertiesFormat({'subnets': [{'id': 'x'}], 'securityRules': [js(rule('web', '443', 'Internet'))] + ([js(rule('ssh', '22', '10.0.0.0/24'))] if fixed else [js(rule('ssh', '22', '*')), js(rule('db', '5432', '0.0.0.0/0'))])}))
    nic = res('Microsoft.Network/networkInterfaces', 'shop-nic', N.NetworkInterfacePropertiesFormat({'virtualMachine': {'id': vid}, 'ipConfigurations': [js(N.NetworkInterfaceIPConfiguration(name='a', properties=N.NetworkInterfaceIPConfigurationPropertiesFormat(**({} if fixed else {'public_ip_address': N.PublicIPAddress(id='p')}))))]}))
    sto = res('Microsoft.Storage/storageAccounts', 'shopfiles', S.StorageAccountProperties({'allowSharedKeyAccess': not fixed, 'publicNetworkAccess': 'Disabled' if fixed else 'Enabled', 'networkAcls': {'defaultAction': 'Deny' if fixed else 'Allow'}}), **own)
    sql = res('Microsoft.Sql/servers', 'shop-sql', Q.ServerProperties(public_network_access='Disabled' if fixed else 'Enabled'), **own)
    fw = [] if fixed else [res('Microsoft.Sql/servers/shop-sql/firewallRules', 'AllowAllWindowsAzureIps', Q.ServerFirewallRuleProperties(start_ip_address='0.0.0.0', end_ip_address='0.0.0.0'))]
    pg = res('Microsoft.DBforPostgreSQL/flexibleServers', 'shop-pg', G.ServerProperties(network=G.Network({'publicNetworkAccess': 'Disabled' if fixed else 'Enabled'}), backup=G.Backup(backup_retention_days=14 if fixed else 7, geo_redundant_backup='Enabled' if fixed else 'Disabled')), **own)
    role = lambda i, t, d: {'id': i, 'name': i, 'properties': {'roleDefinitionId': f'{SUB}/providers/Microsoft.Authorization/roleDefinitions/{d}', 'principalId': i, 'principalType': t, 'scope': SUB}}
    ras = [role('group-1', 'Group', '8e3af657-a8ff-443c-a75c-2fe8c4bcb635')] + ([] if fixed else [role('user-ana', 'User', '8e3af657-a8ff-443c-a75c-2fe8c4bcb635'), role('user-maria', 'User', 'b24988ac-6180-42a0-ab88-20f7382dd24c')])
    wid = RG + 'Microsoft.OperationalInsights/workspaces/logs'
    diag = [{'id': 'd', 'name': 'export', 'properties': {'workspaceId': wid, 'logs': [{'category': 'Administrative', 'enabled': True}, {'category': 'Security', 'enabled': True}]}}] if fixed else []
    alert = [res('Microsoft.Insights/activityLogAlerts', 'export-deleted', None, properties={'enabled': True, 'scopes': [SUB], 'condition': {'allOf': [{'field': 'category', 'equals': 'Administrative'}, {'field': 'operationName', 'equals': 'Microsoft.Insights/diagnosticSettings/delete'}]}, 'actions': {'actionGroups': [{'actionGroupId': 'g'}]}})] if fixed else []
    vault = [res('Microsoft.RecoveryServices/vaults', 'copies', V.VaultProperties(redundancy_settings=V.VaultPropertiesRedundancySettings({'standardTierStorageRedundancy': 'GeoRedundant'}), security_settings=V.SecuritySettings(immutability_settings=V.ImmutabilitySettings(state='Locked'))))] if fixed else []
    item = [{'id': 'i', 'name': 'i', 'properties': js(B.AzureIaaSComputeVMProtectedItem({'protectedItemType': 'Microsoft.Compute/virtualMachines', 'sourceResourceId': vid, 'virtualMachineId': vid, 'lastBackupStatus': 'Completed', 'lastBackupTime': (now - dt.timedelta(hours=5)).strftime('%Y-%m-%dT%H:%M:%S.1234567Z')}))}]
    W = {'Microsoft.Compute/virtualMachines': [vm, dict(vm, id=vid + '2', name='second-vm')] if not fixed else [vm], 'Microsoft.Sql/servers': [sql], 'Microsoft.DBforPostgreSQL/flexibleServers': [pg], 'Microsoft.DBforMySQL/flexibleServers': [], 'Microsoft.Storage/storageAccounts': [sto],
         'Microsoft.Network/networkSecurityGroups': [nsg], 'Microsoft.Network/networkInterfaces': [nic], 'Microsoft.Authorization/roleAssignments': ras, 'Microsoft.Insights/diagnosticSettings': diag, 'Microsoft.Insights/activityLogAlerts': alert,
         'Microsoft.OperationalInsights/workspaces': [res('Microsoft.OperationalInsights/workspaces', 'logs', L.WorkspaceProperties(retention_in_days=365))], 'Microsoft.RecoveryServices/vaults': vault}
    out = {f'{SUB}/providers/{k}': v for k, v in W.items()}; out[f'{RG}Microsoft.Sql/servers/shop-sql/firewallRules'] = fw; out[f'{RG}Microsoft.RecoveryServices/vaults/copies/backupProtectedItems'] = item
    out[vid + '/instanceView'] = view; out[vid + '2/instanceView'] = {}; return out
# Every address and version must exist in Microsoft's libraries
known = set(); root = os.path.dirname(os.path.dirname(_c.__file__))
for f in glob.glob(root + '/**/*operations*.py', recursive=True):
    s = open(f).read(); vs = set(re.findall(r'"(20\d\d-\d\d-\d\d(?:-preview)?)"', s))
    for u in re.findall(r'"(/(?:subscriptions|\{resourceUri\}|\{scope\})[^"\n]*)"', s.replace('"\n        "', '').replace('"  # pylint: disable=line-too-long\n', '"\n')):
        known |= {(re.sub(r'\{[^}]+\}', '*', u).lower(), v) for v in vs}
def exists(path, v):
    p = path.lower(); return any(v == kv and re.fullmatch(re.escape(k).replace(r'\*', '.+' if k.startswith('/*') else '[^/]+'), p) for k, kv in known)
state = {}; seen = []
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *x): pass
    def handle_one(self):
        path, _, q = self.path.partition('?'); v = re.search(r'api-version=([^&]+)', q).group(1); seen.append((self.command, path, v)); page = 'page=2' in q
        if state['mode'] == 'no-access': return self.send(403, {'error': {'code': 'AuthorizationFailed'}})
        d = state['data'].get(path)
        if d is None: return self.send(404, {'error': {'code': 'NotFound'}})
        if isinstance(d, dict): return self.send(200, d)
        if len(d) > 1 and not page: return self.send(200, {'value': d[:1], 'nextLink': f'http://127.0.0.1:5006{path}?api-version={v}&page=2'})
        self.send(200, {'value': d[1:] if page else d})
    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_one
    def send(self, c, d): b = json.dumps(d).encode(); self.send_response(c); self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b)
srv = http.server.ThreadingHTTPServer(('127.0.0.1', 5006), H); threading.Thread(target=srv.serve_forever, daemon=True).start(); os.makedirs('results', exist_ok=True)
for mode in ('before', 'after', 'no-access'):
    state.update(mode=mode, data=world(mode == 'after')); r = subprocess.run([sys.executable, 'check-azure.py', '--subscription', SUBID, '--out', f'results/{mode}.tsv'], capture_output=True, text=True, env=dict(os.environ, AZURE_TEST_ENDPOINT='http://127.0.0.1:5006'))
    print('==', mode); print(r.stdout, r.stderr[-1500:]); assert r.returncode == 0
known.add((re.sub(r'\{[^}]+\}', '*', '/subscriptions/{x}/providers/microsoft.insights/diagnosticsettings'), '2021-05-01-preview'))   # in azure-mgmt-monitor 6.0.2, left out of 7.0.0
bad = [x for x in seen if x[0] != 'GET']; miss = sorted({(p, v) for _, p, v in seen if not exists(p, v)})
na = [l.split('\t')[1] for l in open('results/no-access.tsv') if l[:2] in ('ID', 'PR')]
print(f'{len(seen)} calls, other than GET: {len(bad)}; addresses or versions not in the libraries: {miss or "none"}'); assert not bad and not miss and 'in_place' not in na and 'partly' not in na and na.count('missing') == 2, na
