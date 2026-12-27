#!/bin/bash
# Gaps that need no measuring
for k in deploy sts; do kubectl get $k -o json | python3 -c "
import json,sys
for d in json.load(sys.stdin)['items']:
    s=d['spec']; c=s['template']['spec']['containers'][0]; n=d['metadata']['name']
    print(n, 'copies='+str(s['replicas']), 'readiness='+str('readinessProbe' in c), 'memory_limit='+str('memory' in c['resources'].get('limits',{})), 'image='+c['image'], 'password_in_plain_text='+str(any('PASSWORD' in e['name'] and 'value' in e for e in c.get('env',[]))), sep='\t')"; done
echo "disruption budgets: $(kubectl get pdb --no-headers 2>/dev/null | wc -l)"
echo "backup jobs: $(kubectl get cronjob --no-headers 2>/dev/null | wc -l)"
for p in $(kubectl get pvc -o name); do n=${p#*/}; used=$(kubectl get pods -o json | python3 -c "import json,sys; print(sum(1 for p in json.load(sys.stdin)['items'] if p['status']['phase']=='Running' for v in p['spec'].get('volumes',[]) if v.get('persistentVolumeClaim',{}).get('claimName')=='$n'))"); echo "disk $n $(kubectl get pvc $n -o jsonpath='{.status.phase} {.spec.resources.requests.storage}') used_by=$used"; done
for s in web old-shop; do echo "load balancer $s addresses=$(kubectl get endpoints $s -o jsonpath='{.subsets[*].addresses[*].ip}' 2>/dev/null | wc -w)"; done
