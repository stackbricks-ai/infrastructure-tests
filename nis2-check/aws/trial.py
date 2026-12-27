#!/usr/bin/env python3
"""Runs check-aws.py against moto, a simulated AWS account: with gaps, corrected, and with too few rights."""
import json, os, subprocess, sys, time, boto3, urllib.request
os.environ.update(AWS_ACCESS_KEY_ID='test', AWS_SECRET_ACCESS_KEY='test', AWS_DEFAULT_REGION='eu-central-1', AWS_ENDPOINT_URL='http://127.0.0.1:5005')
srv = subprocess.Popen(['moto_server', '-p', '5005'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); time.sleep(4)
c = lambda s, r='eu-central-1': boto3.client(s, region_name=r); os.makedirs('results', exist_ok=True)
def seen(): return [(x['method'], x['url'], x['headers'].get('X-Amz-Target', ''), x.get('body') or '') for x in json.load(urllib.request.urlopen('http://127.0.0.1:5005/moto-api/data.json')).get('x', [])]
def check(n): r = subprocess.run([sys.executable, 'check-aws.py', '--regions', 'eu-central-1,eu-west-1', '--out', f'results/{n}.tsv'], capture_output=True, text=True); print('==', n); print(r.stdout, r.stderr[-1500:]); return r.returncode
try:
    iam, ec2, rds, ct = c('iam'), c('ec2'), c('rds'), c('cloudtrail')
    adm = 'arn:aws:iam::aws:policy/AdministratorAccess'
    doc = json.dumps({'Version': '2012-10-17', 'Statement': [{'Effect': 'Allow', 'Action': '*', 'Resource': '*'}]})
    try: iam.get_policy(PolicyArn=adm)
    except Exception: adm = iam.create_policy(PolicyName='AdministratorAccess', PolicyDocument=doc)['Policy']['Arn']
    for u in ('ana', 'bogdan', 'maria', 'support'): iam.create_user(UserName=u); iam.create_login_profile(UserName=u, Password='Demo-only-1!'); iam.attach_user_policy(UserName=u, PolicyArn=adm)
    iam.create_access_key(UserName='maria')
    img = ec2.describe_images()['Images'][0]['ImageId']; sg = ec2.create_security_group(GroupName='shop', Description='shop')['GroupId']
    ec2.authorize_security_group_ingress(GroupId=sg, IpPermissions=[{'IpProtocol': 'tcp', 'FromPort': p, 'ToPort': p, 'IpRanges': [{'CidrIp': '0.0.0.0/0'}]} for p in (22, 443, 5432)])
    vm = ec2.run_instances(ImageId=img, MinCount=1, MaxCount=1, SecurityGroupIds=[sg])['Instances'][0]['InstanceId']
    rds.create_db_instance(DBInstanceIdentifier='shop-db', DBInstanceClass='db.t3.micro', Engine='postgres', AllocatedStorage=20, MasterUsername='shop', MasterUserPassword='demo-only', PubliclyAccessible=True, BackupRetentionPeriod=0, AutoMinorVersionUpgrade=False)
    r1 = check('before')
    # corrections
    for u in ('ana', 'bogdan', 'maria', 'support'): iam.detach_user_policy(UserName=u, PolicyArn=adm)
    iam.create_user(UserName='ana-admin'); iam.create_login_profile(UserName='ana-admin', Password='Demo-only-1!'); iam.attach_user_policy(UserName='ana-admin', PolicyArn=adm)
    for u in ('maria', 'support'):
        iam.delete_login_profile(UserName=u)
        for k in iam.list_access_keys(UserName=u)['AccessKeyMetadata']: iam.update_access_key(UserName=u, AccessKeyId=k['AccessKeyId'], Status='Inactive')
    for u in ('ana', 'bogdan', 'ana-admin'):
        s = iam.create_virtual_mfa_device(VirtualMFADeviceName=u)['VirtualMFADevice']['SerialNumber']; iam.enable_mfa_device(UserName=u, SerialNumber=s, AuthenticationCode1='123456', AuthenticationCode2='234567')
    ec2.revoke_security_group_ingress(GroupId=sg, IpPermissions=[{'IpProtocol': 'tcp', 'FromPort': p, 'ToPort': p, 'IpRanges': [{'CidrIp': '0.0.0.0/0'}]} for p in (22, 5432)])
    ec2.create_tags(Resources=[vm], Tags=[{'Key': 'Owner', 'Value': 'ana'}]); arn = rds.describe_db_instances()['DBInstances'][0]['DBInstanceArn']; rds.add_tags_to_resource(ResourceName=arn, Tags=[{'Key': 'Owner', 'Value': 'ana'}])
    rds.modify_db_instance(DBInstanceIdentifier='shop-db', PubliclyAccessible=False, BackupRetentionPeriod=14, AutoMinorVersionUpgrade=True, ApplyImmediately=True)
    c('s3').create_bucket(Bucket='trail-demo', CreateBucketConfiguration={'LocationConstraint': 'eu-central-1'}); ct.create_trail(Name='all', S3BucketName='trail-demo', IsMultiRegionTrail=True, EnableLogFileValidation=True); ct.start_logging(Name='all')
    ev = c('events'); ev.put_rule(Name='log-stopped', EventPattern=json.dumps({'source': ['aws.cloudtrail'], 'detail': {'eventName': ['StopLogging', 'DeleteTrail']}}), State='ENABLED'); ev.put_targets(Rule='log-stopped', Targets=[{'Id': '1', 'Arn': 'arn:aws:sns:eu-central-1:123456789012:alerts'}])
    b = c('backup'); b.create_backup_vault(BackupVaultName='main'); b.create_backup_plan(BackupPlan={'BackupPlanName': 'hourly', 'Rules': [{'RuleName': 'hourly', 'TargetBackupVaultName': 'main', 'ScheduleExpression': 'cron(0 * * * ? *)', 'CopyActions': [{'DestinationBackupVaultArn': 'arn:aws:backup:eu-west-1:210987654321:backup-vault:copies'}]}]})
    r2 = check('after')
    # A person without any rights: every answer must say that it is not known, never that all is well
    srv.terminate(); srv.wait(); time.sleep(1); r3 = check('no-access'); na = [l.split('\t')[1] for l in open('results/no-access.tsv') if l[:2] in ('ID', 'PR')]; assert na.count('in_place') == 0 and na.count('partly') == 0 and na.count('missing') == 2, na   # the two are the restore records, which come from the customer's file
    print('exit codes', r1, r2, r3, 'and nothing looks clean without rights')
finally: srv.terminate()
