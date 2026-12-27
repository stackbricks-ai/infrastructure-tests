#!/usr/bin/env python3
"""NIS2 technical check for one AWS account. Reads only: every call is a list, get or describe call.
Give it AWS's own SecurityAudit policy. If that is not enough, the last line lists the calls that were refused,
and every control that needed them says so instead of looking clean. Runs in AWS CloudShell.
  python3 check-aws.py --company ./company --regions eu-central-1,eu-west-1 --out result.tsv
Status: in_place, partly, missing, or by_hand when the account alone cannot show the answer."""
import argparse, csv, datetime as dt, os, boto3
from botocore.exceptions import BotoCoreError, ClientError
ap = argparse.ArgumentParser(); ap.add_argument('--company', default='company'); ap.add_argument('--regions', default=''); ap.add_argument('--out', default='result.tsv')
a = ap.parse_args(); now = dt.datetime.now(dt.timezone.utc); rows = []; refused = []

def st(code, status, evidence):
    if isinstance(status, tuple): evidence = status[1] + evidence; status = status[0]
    rows.append((code, status, evidence)); print(code, status, evidence, sep='\t')
def lst(x, n=8): x = list(dict.fromkeys(x)); return 'none seen' if not x else ' '.join(x[:n]) + (f' and {len(x)-n} more' if len(x) > n else '')
def rd(f):
    p = os.path.join(a.company, f); return list(csv.DictReader(open(p))) if os.path.exists(p) else []
def get(svc, op, key, region=None, **kw):
    """All pages of one read call. A refused call is recorded, so that a missing right never looks like a clean result."""
    assert op.split('_')[0] in ('list', 'get', 'describe'), op
    try:
        c = boto3.client(svc, region_name=region or 'us-east-1')
        if c.can_paginate(op): return [x for p in c.get_paginator(op).paginate(**kw) for x in p.get(key, [])]
        r = getattr(c, op)(**kw); return r if key is None else r.get(key, [])
    except ClientError as e:
        if any(s in e.response['Error']['Code'] for s in ('NoSuch', 'NotFound')): return {} if key is None else []
        refused.append(f'{svc}:{op}'); return {} if key is None else []
    except (BotoCoreError, NotImplementedError): refused.append(f'{svc}:{op}'); return {} if key is None else []
def judged(calls, bad, status_bad, status_ok='in_place', absent=False):
    """bad: something wrong was seen, or with absent=True something needed was not found.
    A refused call makes "not found" and "nothing wrong" worthless, so the answer becomes by_hand."""
    no = [r for r in calls if r in refused]
    if no and (absent or not bad): return 'by_hand', 'NOT READ, refused: ' + ' '.join(no) + '. '
    return (status_bad if bad else status_ok), ('Partly read, refused: ' + ' '.join(no) + '. ' if no else '')

R = [r for r in a.regions.split(',') if r] or [r['RegionName'] for r in get('ec2', 'describe_regions', 'Regions')]
ec2 = {r: [i for v in get('ec2', 'describe_instances', 'Reservations', r) for i in v['Instances'] if i['State']['Name'] != 'terminated'] for r in R}
rds = {r: get('rds', 'describe_db_instances', 'DBInstances', r) for r in R}
tag = lambda x, k: next((t['Value'] for t in x if t['Key'].lower() == k), '')
people = rd('people.csv'); names = {p['account'] for p in people}; left = {p['account'] for p in people if p['left'] and p['left'] <= now.date().isoformat()}

# Inventory
noown = [i['InstanceId'] for r in R for i in ec2[r] if not tag(i.get('Tags', []), 'owner')] + [d['DBInstanceIdentifier'] for r in R for d in rds[r] if not tag(d.get('TagList', []), 'owner')]
total = sum(len(v) for v in ec2.values()) + sum(len(v) for v in rds.values())
st('ID.AM-01.1', judged(['ec2:describe_instances', 'rds:describe_db_instances'], noown, 'partly'), f'{total} servers and databases in {len(R)} regions; without an owner tag: {lst(noown)}')
ssm = {i['InstanceId'] for r in R for i in get('ssm', 'describe_instance_information', 'InstanceInformationList', r)}
unseen = [i['InstanceId'] for r in R for i in ec2[r] if i['InstanceId'] not in ssm]
st('ID.AM-02.1', judged(['ec2:describe_instances', 'ssm:describe_instance_information'], unseen, 'partly', 'by_hand', True), f'servers that Systems Manager cannot see, so their software is unknown: {lst(unseen)}. Compare the software of the others with the list')

# Sign-in
users = [u['UserName'] for u in get('iam', 'list_users', 'Users')]; root = get('iam', 'get_account_summary', None).get('SummaryMap', {})
pw = [u for u in users if get('iam', 'get_login_profile', None, UserName=u)]
nomfa = [u for u in pw if not get('iam', 'list_mfa_devices', 'MFADevices', UserName=u)]
oldkeys = [u for u in users for k in get('iam', 'list_access_keys', 'AccessKeyMetadata', UserName=u) if k['Status'] == 'Active' and (now - k['CreateDate']).days > 90]
shared = [u for u in pw if u.removesuffix('-admin') not in names]; rootkey = root.get('AccountAccessKeysPresent', 0)
st('PR.AA-01.1', judged(['iam:list_users', 'iam:get_login_profile', 'iam:get_account_summary'], shared or rootkey or oldkeys, 'partly'), f'accounts with a password that belong to no person on the list: {lst(shared)}; root access keys: {rootkey}; access keys older than 90 days: {lst(oldkeys)}')
rootmfa = root.get('AccountMFAEnabled', 0) or root.get('AccountPasswordPresent', 1) == 0
st('PR.AA-03.2', judged(['iam:list_users', 'iam:get_login_profile', 'iam:list_mfa_devices', 'iam:get_account_summary'], nomfa or not rootmfa, 'missing', absent=True), f'accounts with a password and no second step: {lst(nomfa)}; second step on root, or no root password: {"yes" if rootmfa else "no"}. If people sign in through IAM Identity Center, check its settings by hand')
def admin(u):
    p = get('iam', 'list_attached_user_policies', 'AttachedPolicies', UserName=u)
    for g in get('iam', 'list_groups_for_user', 'Groups', UserName=u): p = p + get('iam', 'list_attached_group_policies', 'AttachedPolicies', GroupName=g['GroupName'])
    return any(x['PolicyName'] == 'AdministratorAccess' for x in p)
daily = [u for u in users if not u.endswith('-admin') and admin(u)]
st('PR.AA-05.4', judged(['iam:list_users', 'iam:list_attached_user_policies', 'iam:list_groups_for_user', 'iam:list_attached_group_policies'], daily, 'missing'), f'everyday accounts with AdministratorAccess: {lst(daily)}. Custom policies need a look by hand')
openl = [u for u in users if u.removesuffix('-admin') in left and (u in pw or any(k['Status'] == 'Active' for k in get('iam', 'list_access_keys', 'AccessKeyMetadata', UserName=u)))]
st('PR.AA-05.5', judged(['iam:list_users'], openl, 'missing', 'by_hand'), f'open accounts of people who left: {lst(openl)}. Ask who closes accounts, and how fast')

# Updates
ps = {p['InstanceId']: p for r in R for i in [[x['InstanceId'] for x in ec2[r]]] if i for p in get('ssm', 'describe_instance_patch_states', 'InstancePatchStates', r, InstanceIds=i[:50])}
late = [f"{k}({p.get('MissingCount', 0)})" for k, p in ps.items() if p.get('MissingCount', 0) or p.get('FailedCount', 0)]
unk = [i['InstanceId'] for r in R for i in ec2[r] if i['InstanceId'] not in ps]; dbno = [d['DBInstanceIdentifier'] for r in R for d in rds[r] if not d.get('AutoMinorVersionUpgrade')]
st('PR.PS-02.1', judged(['ec2:describe_instances', 'rds:describe_db_instances', 'ssm:describe_instance_patch_states'], late or dbno, 'missing' if late else 'partly', 'by_hand' if unk else 'in_place'), f'servers with updates missing: {lst(late)}; no patch report from: {lst(unk)}; databases without automatic minor updates: {lst(dbno)}')

# Network
def world(p): return any(x.get('CidrIp') == '0.0.0.0/0' for x in p.get('IpRanges', [])) or any(x.get('CidrIpv6') == '::/0' for x in p.get('Ipv6Ranges', []))
def ok(p): return p['IpProtocol'] == 'tcp' and p.get('FromPort') == p.get('ToPort') and p.get('FromPort') in (80, 443)
used = {g['GroupId'] for r in R for n in get('ec2', 'describe_network_interfaces', 'NetworkInterfaces', r) for g in n.get('Groups', [])}
wide = [f"{g['GroupId']}:{'all' if p['IpProtocol'] == '-1' else p.get('FromPort')}" for r in R for g in get('ec2', 'describe_security_groups', 'SecurityGroups', r) if g['GroupId'] in used for p in g['IpPermissions'] if world(p) and not ok(p)]
st('PR.IR-01.1', judged(['ec2:describe_security_groups', 'ec2:describe_network_interfaces'], wide, 'missing'), f'ports open to the whole internet, besides 80 and 443: {lst(wide)}')
pub = [d['DBInstanceIdentifier'] for r in R for d in rds[r] if d.get('PubliclyAccessible')]
dv = [i['InstanceId'] for r in R for v in [[x['VpcId'] for x in get('ec2', 'describe_vpcs', 'Vpcs', r) if x.get('IsDefault')]] for i in ec2[r] if i.get('VpcId') in v]
st('PR.IR-01.2', judged(['rds:describe_db_instances', 'ec2:describe_instances', 'ec2:describe_vpcs'], pub or dv, 'missing' if pub else 'partly', 'by_hand'), f'databases with a public address: {lst(pub)}; servers in the default network: {lst(dv)}. Compare the networks with the drawing')

# Logs
tr = [t for t in get('cloudtrail', 'describe_trails', 'trailList', R[0]) if t.get('IsMultiRegionTrail')]
on = [t for t in tr if get('cloudtrail', 'get_trail_status', None, t['HomeRegion'], Name=t['TrailARN']).get('IsLogging')]; acct = get('sts', 'get_caller_identity', None).get('Account', '')
away = [t['Name'] for t in on if f':{acct}:' not in t['TrailARN']]
st('PR.PS-04.1', judged(['cloudtrail:describe_trails', 'cloudtrail:get_trail_status'], not on, 'missing', 'by_hand', True), f'account log for all regions: {lst([t["Name"] for t in on])}; protected against changes: {lst([t["Name"] for t in on if t.get("LogFileValidationEnabled")])}; owned by another account: {lst(away)}. Check how long the bucket keeps it')
rules = [x['Name'] for r in R for x in get('events', 'list_rules', 'Rules', r) if x.get('State') == 'ENABLED' and 'StopLogging' in x.get('EventPattern', '') and get('events', 'list_targets_by_rule', 'Targets', r, Rule=x['Name'])]
st('PR.PS-04.4', judged(['events:list_rules', 'events:list_targets_by_rule'], not rules, 'missing', 'by_hand', True), f'rules that report when the account log is stopped: {lst(rules)}. Test one with the customer')

# Backups
none = [d['DBInstanceIdentifier'] for r in R for d in rds[r] if not d.get('BackupRetentionPeriod')]; plans = {r: get('backup', 'list_backup_plans', 'BackupPlansList', r) for r in R}
st('PR.DS-11.1', judged(['rds:describe_db_instances'], none, 'missing', 'by_hand'), f'databases without automatic copies: {lst(none)}; AWS Backup plans: {lst([p["BackupPlanName"] for v in plans.values() for p in v])}. Compare how often copies are made with how much data the company can lose')
rt = rd('restore-tests.csv'); fresh = rt and rt[-1]['date'] >= (now.date() - dt.timedelta(365)).isoformat()
st('PR.DS-11.2', 'in_place' if fresh else 'missing', f"last recorded restore test: {rt[-1]['date'] + ' ' + rt[-1]['what'] if rt else 'none'}")
cp = [x['RuleName'] for r in R for p in plans[r] for x in get('backup', 'get_backup_plan', None, r, BackupPlanId=p['BackupPlanId']).get('BackupPlan', {}).get('Rules', []) if any(f':{r}:' not in c['DestinationBackupVaultArn'] or (acct and f':{acct}:' not in c['DestinationBackupVaultArn']) for c in x.get('CopyActions', []))]
st('PR.DS-11.3', judged(['backup:list_backup_plans', 'backup:get_backup_plan', 'sts:get_caller_identity'], not cp, 'missing', 'by_hand', True), f'plans that copy to another region or account: {lst(cp)}. Look at the date of the newest copy there')
st('PR.DS-11.4', 'by_hand' if rt else 'missing', 'compare the test with the continuity plan' if rt else 'no recorded test to compare with the continuity plan')
st('PR.DS-11.5', 'by_hand', 'ask how the account would be rebuilt: code, templates or notes, and where they are kept')
if refused: print('refused or failed calls:', lst(refused, 40))
with open(a.out, 'w') as f: f.writelines('\t'.join(r) + '\n' for r in rows); f.write('refused\t-\t' + lst(refused, 40) + '\n')
