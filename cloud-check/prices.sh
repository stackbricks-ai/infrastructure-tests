#!/bin/bash
# AWS public price list, Frankfurt, on demand, USD
B=https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws
curl -sf $B/AmazonEC2/current/eu-central-1/index.csv | awk 'NR<=6{print > "/tmp/h1"; next} /"OnDemand"/ && (/"m7i\.large"/ || /"gp3"/)' > /tmp/ec2.csv
python3 - <<'P'
import csv, urllib.request, io
rows = list(csv.reader(open('/tmp/h1'))); head = rows[5]; print('EC2 list published', rows[2][1])
g = lambda r, k: r[head.index(k)]
for r in csv.reader(open('/tmp/ec2.csv')):
    if g(r,'Instance Type')=='m7i.large' and g(r,'Operating System')=='Linux' and g(r,'Tenancy')=='Shared' and g(r,'CapacityStatus')=='Used' and g(r,'Pre Installed S/W')=='NA' and g(r,'operation')=='RunInstances': print('m7i.large', g(r,'vCPU'), g(r,'Memory'), g(r,'PricePerUnit'), g(r,'Currency'), g(r,'Unit'), sep='\t')
    if g(r,'Product Family')=='Storage' and g(r,'Volume API Name')=='gp3': print('gp3', g(r,'PricePerUnit'), g(r,'Currency'), g(r,'Unit'), sep='\t')
for svc, want in (('AmazonEKS','perCluster'),('AWSELB','LoadBalancerUsage')):
    t = urllib.request.urlopen(f'https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/{svc}/current/eu-central-1/index.csv').read().decode(); R = list(csv.reader(io.StringIO(t))); h = R[5]
    for r in R[6:]:
        d = dict(zip(h, r))
        if d.get('TermType')=='OnDemand' and want in d.get('usageType',''): print(svc, d['usageType'], d.get('Product Family'), d['PriceDescription'], d['PricePerUnit'], d['Currency'], sep='\t')
P
