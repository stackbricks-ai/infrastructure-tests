#!/usr/bin/env python3
"""Builds the simulated Microsoft Graph answers with Microsoft's own Python library (pip install msgraph-sdk), so that the
field names and types are Microsoft's. Also checks that every address in check-m365.ps1, and every selected field, exists in it."""
import datetime as dt, glob, importlib, json, os, re, msgraph.generated as g
from kiota_serialization_json.json_serialization_writer import JsonSerializationWriter
root = list(g.__path__)[0]; now = dt.datetime.now(dt.timezone.utc); old = now - dt.timedelta(days=200)
snake = lambda c: re.sub(r'(?<!^)(?=[A-Z])', '_', c).lower()
def model(cls):
    for f in glob.glob(root + '/models/*.py'):
        if re.search(rf'^class {cls}\(', open(f).read(), re.M): return getattr(importlib.import_module('msgraph.generated.models.' + os.path.basename(f)[:-3]), cls)
    raise SystemExit('no model ' + cls)
def mk(cls, **kw):
    x = model(cls)()
    for k, v in kw.items(): assert hasattr(x, k), (cls, k); setattr(x, k, v)
    return x
def js(x): w = JsonSerializationWriter(); x.serialize(w); d = json.loads(json.dumps(w.value if w.value is not None else w.writer, default=str)); d.pop('@odata.type', None); return d
def ro(cls, d, **kw):
    """Adds fields that the library reads but never writes, after checking their names."""
    names = model(cls)().get_field_deserializers(); assert not set(kw) - set(names), (cls, kw); return {**d, **kw}
E_ = lambda cls, v: next(m for m in model(cls) if m.value == v)
def world(fixed):
    def user(n, on=True, kind='Member', last=now): return {**js(mk('User', user_principal_name=n + '@shop.example', account_enabled=on, user_type=kind)), 'signInActivity': js(mk('SignInActivity', last_sign_in_date_time=last))}
    U = [user('ana'), user('bogdan'), user('maria', not fixed, last=old), user('office', not fixed)] + ([user('ana-admin')] if fixed else []) + [user('guest_partner', kind='Guest')]
    D = [mk('Device', display_name='LAPTOP-ANA', operating_system='Windows', account_enabled=True, approximate_last_sign_in_date_time=now)] + ([] if fixed else [mk('Device', display_name='OLD-PC', operating_system='Windows', account_enabled=True, approximate_last_sign_in_date_time=old)])
    app = lambda n, o='11111111-1111-1111-1111-111111111111': ro('ServicePrincipal', js(mk('ServicePrincipal', display_name=n, account_enabled=True, tags=['WindowsAzureActiveDirectoryIntegratedApp'])), appOwnerOrganizationId=o)
    P = [app('Office 365 Exchange Online', 'f8cdef31-a31e-4b4a-93e4-5f571e91255a')] + ([app('Keepit Backup')] if fixed else [app('Free PDF Tool')])
    C = [mk('ConditionalAccessPolicy', display_name='second-step-everyone', state=E_('ConditionalAccessPolicyState', 'enabled'), conditions=mk('ConditionalAccessConditionSet', users=mk('ConditionalAccessUsers', include_users=['All']), applications=mk('ConditionalAccessApplications', include_applications=['All'])), grant_controls=mk('ConditionalAccessGrantControls', operator='OR', built_in_controls=[E_('ConditionalAccessGrantControl', 'mfa')]))] if fixed else \
        [mk('ConditionalAccessPolicy', display_name='trial-only', state=E_('ConditionalAccessPolicyState', 'enabledForReportingButNotEnforced'), conditions=mk('ConditionalAccessConditionSet', users=mk('ConditionalAccessUsers', include_users=['All']), applications=mk('ConditionalAccessApplications', include_applications=['All'])), grant_controls=mk('ConditionalAccessGrantControls', operator='OR', built_in_controls=[E_('ConditionalAccessGrantControl', 'mfa')]))]
    G = '62e90394-69f5-4237-9190-012177145e10'; role = lambda n: ro('UnifiedRoleAssignment', js(mk('UnifiedRoleAssignment', role_definition_id=G)), principal= {'@odata.type': '#microsoft.graph.user', 'userPrincipalName': n + '@shop.example'})
    reg = lambda n, ok: mk('UserRegistrationDetails', user_principal_name=n + '@shop.example', is_mfa_registered=ok, is_admin=False, user_type=E_('SignInUserType', 'member'))
    st = E_('AuthenticationMethodState', 'disabled' if fixed else 'enabled')
    return {'users': U, 'devices': [js(x) for x in D], 'servicePrincipals': P, 'subscribedSkus': [js(mk('SubscribedSku', sku_part_number='O365_BUSINESS_PREMIUM', capability_status='Enabled', consumed_units=4))],
        'policies/identitySecurityDefaultsEnforcementPolicy': js(mk('IdentitySecurityDefaultsEnforcementPolicy', is_enabled=False)), 'identity/conditionalAccess/policies': [js(x) for x in C],
        'policies/authenticationMethodsPolicy': js(mk('AuthenticationMethodsPolicy', authentication_method_configurations=[mk('SmsAuthenticationMethodConfiguration', id='Sms', state=st)])),
        'reports/authenticationMethods/userRegistrationDetails': [js(reg('ana', True)), js(reg('bogdan', fixed))] + ([js(reg('ana-admin', True))] if fixed else [js(reg('maria', False)), js(reg('office', False))]),
        'roleManagement/directory/roleAssignments': [role('ana-admin')] if fixed else [role('ana'), role('maria')],
        'deviceManagement/managedDevices': [ro('ManagedDevice', js(mk('ManagedDevice', compliance_state=E_('ComplianceState', 'compliant' if fixed else 'noncompliant'))), deviceName='LAPTOP-ANA', operatingSystem='Windows', osVersion='10.0.26100.1')],
        'auditLogs/directoryAudits': [js(mk('DirectoryAudit', activity_display_name='Add user', activity_date_time=now - dt.timedelta(days=29)))] if fixed else [],
        'solutions/backupRestore': js(mk('BackupRestoreRoot', service_status=mk('ServiceStatus', status=E_('BackupServiceStatus', 'disabled'))))}
os.makedirs('answers', exist_ok=True)
for n in ('before', 'after'): json.dump(world(n == 'after'), open(f'answers/{n}.json', 'w'), indent=1)
# addresses and fields
templates = set()
for f in glob.glob(root + '/**/*request_builder.py', recursive=True):
    for t in re.findall(r'"\{\+baseurl\}/([^"{]*)', open(f).read()): templates.add(t.rstrip('/'))
src = open('check-m365.ps1').read(); n = 0
M = {'users': 'User', 'devices': 'Device', 'servicePrincipals': 'ServicePrincipal', 'deviceManagement/managedDevices': 'ManagedDevice'}
for p in re.findall(r"Get-Graph '[^']+' ['\"]([^'\"]+)['\"]", src):
    path, _, q = p.partition('?'); assert path in templates, path; n += 1
    for f in (re.search(r'\$select=([^&]+)', q) or [0, ''])[1].split(',') if '$select' in q else []: assert f in model(M[path])().get_field_deserializers(), (path, f)
print(n, 'addresses found in the library, answers written')
