#!/bin/bash
# Tests of the corrections: second step, alert, restore from the second location
. "$(dirname "$0")/lib.sh"; T=$O/tests.tsv; : > $T; rec() { printf "%s\t%s\n" "$1" "$2" | tee -a $T; }
SHOP=$(ip4 shop)
SECRET=$(on shop "head -1 /home/ana/.google_authenticator")
rec "key without code" "$(on desk "ssh -i /root/ana -o StrictHostKeyChecking=no -o BatchMode=yes ana@$SHOP echo open 2>&1 | tail -1")"
on desk "cat > /root/code.exp <<'X'
set timeout 15
spawn ssh -i /root/ana -o StrictHostKeyChecking=no ana@[lindex \$argv 0] echo signed-in-as \\\$(whoami)
expect -re {code:} { send \"[lindex \$argv 1]\r\" }
expect eof
X
true"
rec "key with a wrong code" "$(on desk "timeout 30 expect /root/code.exp $SHOP 000000 | grep -c signed-in-as.ana" ) sign-ins"
rec "key with the right code" "$(on desk "timeout 30 expect /root/code.exp $SHOP \$(oathtool --totp -b $SECRET) | tr -d '\r' | grep '^signed-in-as' | tail -1")"
rec "account of a person who left" "$(on desk "ssh -i /root/maria -o StrictHostKeyChecking=no -o BatchMode=yes maria@$SHOP echo open 2>&1 | tail -1")"
on desk "cat > /root/admin.exp <<'X'
set timeout 15
spawn ssh -i /root/ana -o StrictHostKeyChecking=no ana-admin@[lindex \$argv 0] {read p; echo \$p | sudo -S -p {} id -un | sed s/^/works-as-/}
expect -re {code:} { send \"[lindex \$argv 1]\r\" }
sleep 2; send \"[lindex \$argv 2]\r\"
expect eof
X
true"
ASEC=$(on shop "head -1 /home/ana-admin/.google_authenticator")
rec "administrator account with key, code and password" "$(on desk "timeout 40 expect /root/admin.exp $SHOP \$(oathtool --totp -b $ASEC) \$(cat /root/pw-shop) | tr -d '\r' | grep -oE 'works-as-[a-z-]+' | tail -1")"
rec "everyday account asks for administrator rights" "$(on shop "runuser -u ana -- sudo -n -l 2>&1 | tail -1; id -nG ana")"
rec "the shop still works" "web page $(on desk "curl -s -o /dev/null -w '%{http_code}' http://$SHOP/"), orders $(on shop "psql -At postgresql://shop:demo-only@127.0.0.1/shop -c 'select count(*) from orders'")"
rec "from the shop server to the backups" "$(for m in vault remote; do on shop "timeout 4 bash -c 'echo > /dev/tcp/$(ip4 $m)/22' 2>/dev/null && echo $m open || echo $m closed"; done | xargs)"
rec "from the office to the servers" "$(for m in shop files; do echo "$m: $(on desk "nmap -Pn -n -T4 -p 1-10000 $(ip4 $m)" | grep open | cut -d/ -f1 | xargs)"; done | xargs)"
# Only alerts written after the stop count. First wait until alerts from the restart are over.
sleep 45; N=$(on vault "awk -v s=$(( $(date +%s)-40 )) '\$1>=s' /var/log/log-alerts 2>/dev/null | wc -l"); rec "alerts while the logs arrive" "$N"
on shop "systemctl stop rsyslog syslog.socket"; S=$(date +%s); R='NO ALERT'
for i in $(seq 1 300); do W=$(on vault "awk -v s=$S '\$1>=s && /from shop\$/{print \$1; exit}' /var/log/log-alerts 2>/dev/null"); [ -n "$W" ] && { R="$((W-S)) seconds"; break; }; sleep 1; done
rec "alert after the logs stopped" "$R"; on vault "ls -l /var/log/remote; cat /var/log/log-alerts"; on shop "systemctl start rsyslog"
A=$(on shop "cd /tmp; sudo -u postgres psql -At -d shop -c \"select count(*), sum(total) from orders\"")
# Restore with the shop's own copy and the first backup location out of use: only the second location and the owner's key
lxc launch ubuntu:24.04 restore -n servers; ready restore; on restore "apt-get -qq update; DEBIAN_FRONTEND=noninteractive apt-get -qq install -y postgresql age >/dev/null 2>&1"
lxc stop vault; S2=$(date +%s.%N); F=$(on remote "ls -t /srv/copy | grep data | head -1"); lxc file pull -q remote/srv/copy/$F /tmp/$F
lxc file push -q /tmp/$F restore/tmp/$F; lxc file push -q /tmp/offline.key restore/tmp/age.key
B=$(on restore "cd /tmp; age -d -i /tmp/age.key /tmp/$F > /tmp/data.dump; rm /tmp/age.key; chmod 644 data.dump; sudo -u postgres psql -qc 'create role shop' -c 'create database shop'; sudo -u postgres pg_restore -d shop --exit-on-error /tmp/data.dump && sudo -u postgres psql -At -d shop -c \"select count(*), sum(total) from orders\"")
rec "restore from the second location, backup server switched off, database program already installed" "$(echo "$(date +%s.%N)-$S2" | bc | xargs printf %.0f) seconds, shop $A, restored $B, $([ "$A" = "$B" ] && echo identical || echo DIFFERENT)"
[ -n "$B" ] && [ "$A" = "$B" ] && echo "$(date +%F),shop database,restored from the second location,identical,ana" >> $C/restore-tests.csv
lxc start vault; ready vault; lxc delete -f restore
