#!/bin/bash
# Checks 16 controls and writes one line each: control, status, evidence. It changes no settings. It refreshes the list of available updates and makes one agreed sign-in attempt with a person's key.
. "$(dirname "$0")/lib.sh"; OUT=$O/$1.tsv; : > $OUT
st() { printf "%s\t%s\t%s\n" "$1" "$2" "$3" | tee -a $OUT; }
SRV=$(lxc list -c n -f csv status=running | grep -v '^desk$'); HAVE=$(lxc list -c n -f csv status=running)
SHOP=$(ip4 shop)
# Inventory
SEEN=$(for m in $HAVE; do ping -c1 -W1 $(ip4 $m) >/dev/null && echo $m; done); MISS=$(comm -23 <(echo "$SEEN" | sort) <(tail -n +2 $C/machines.csv | cut -d, -f1 | sort) | xargs)
st ID.AM-01.1 $([ -z "$MISS" ] && echo in_place || echo partly) "$(echo $SEEN | wc -w) machines answer on the network, not on the list: ${MISS:-none}"
LIS=$(on shop "ss -tlnpH | grep -oE '\"[a-z-]+\"' | tr -d '\"' | sort -u" | grep -v systemd); [ "$(echo "$LIS" | grep -c postgres)" -gt 0 ] && true
M2=$(comm -23 <(echo "$LIS" | sort) <(tail -n +2 $C/software.csv | cut -d, -f1 | sort) | xargs)
st ID.AM-02.1 $([ -z "$M2" ] && echo in_place || echo partly) "programs that accept connections on shop: $(echo $LIS), not on the list: ${M2:-none}"
# Sign-in
ACC=$(for m in $SRV; do on $m "getent passwd | awk -F: '\$3>=1000&&\$3<60000&&\$7!~/nologin|false/{print \$1}'" | grep -v ubuntu | sed "s/^/$m:/"; done)
PPL=$(tail -n +2 $C/people.csv | cut -d, -f1)
SHARED=$(for a in $ACC; do u=${a#*:}; echo "$PPL" | grep -qx "${u%-admin}" || echo $a; done | xargs)
PW=$(for m in $SRV; do on $m "sshd -T 2>/dev/null | grep -q '^passwordauthentication yes'" && echo $m; done | xargs)
st PR.AA-01.1 $([ -z "$SHARED$PW" ] && echo in_place || echo partly) "shared accounts: ${SHARED:-none}; password sign-in allowed on: ${PW:-none}"
KEYONLY=$(for m in $SRV; do on desk "ssh -i /root/ana -o StrictHostKeyChecking=no -o BatchMode=yes -o ConnectTimeout=4 ana@$(ip4 $m) true 2>/dev/null" && echo $m; done | xargs)
METH=$(for m in $SRV; do on $m "sshd -T -C user=ana,host=x,addr=10.10.1.9 2>/dev/null | grep ^authenticationmethods | cut -d' ' -f2"; done | sort -u | xargs)
st PR.AA-03.2 $([ -z "$KEYONLY" ] && echo "$METH" | grep -q keyboard-interactive && echo in_place || echo missing) "one key alone opens: ${KEYONLY:-nothing}; sign-in rule: $METH"
DAILY=$(for m in $SRV; do on $m "getent group sudo | cut -d: -f4 | tr , '\n'" | grep -vE -- '-admin$|^ubuntu$|^$' | sed "s/^/$m:/"; done | xargs)
st PR.AA-05.4 $([ -z "$DAILY" ] && echo in_place || echo missing) "everyday accounts with administrator rights: ${DAILY:-none}"
LEFT=$(tail -n +2 $C/people.csv | awk -F, '$3!=""{print $1}'); OPEN=$(for a in $ACC; do u=${a#*:}; m=${a%%:*}; for l in $LEFT; do [ "${u%-admin}" = $l ] && on $m "[ \$(chage -l $u | grep -c 'Account expires.*1970') = 0 ]" && echo $a; done; done | xargs)
AUTO=$(for m in $SRV; do on $m "systemctl is-active -q close-accounts.timer" || echo $m; done | xargs)
st PR.AA-05.5 $([ -n "$OPEN" ] && echo missing || { [ -z "$AUTO" ] && echo in_place || echo partly; }) "open accounts of people who left: ${OPEN:-none}; no automatic closing on: ${AUTO:-none}"
# Updates
: > $O/$1-updates.txt; UPD=""; TOT=0; OLD=""; for m in $SRV; do on $m "apt-get -qq update >/dev/null 2>&1"; on $m "apt-get -s dist-upgrade 2>/dev/null | grep '^Inst.*-security'" | sed "s/^Inst/$m/" >> $O/$1-updates.txt; n=$(grep -c "^$m " $O/$1-updates.txt); TOT=$((TOT+n)); UPD="$UPD $m=$n"; e=$(on $m ". /etc/os-release; awk -F, -v v=\"\$VERSION_ID\" '\$1 ~ \"^\"v{print \$6}' /usr/share/distro-info/ubuntu.csv"); [[ "$e" < "$(date +%F)" ]] && OLD="$OLD $m (support ended $e)"; done
AUTOUP=$(for m in $SRV; do on $m "systemctl is-active -q unattended-upgrades" || echo $m; done | xargs)
st PR.PS-02.1 $([ $TOT = 0 ] && [ -z "$OLD$AUTOUP" ] && echo in_place || echo missing) "security updates waiting:$UPD; out of support:${OLD:- none}; automatic updates off on: ${AUTOUP:-none}$([ -z "$AUTOUP" ] && echo "; they run at: $(on shop "systemctl show apt-daily-upgrade.timer -p TimersCalendar | grep -oE 'OnCalendar=[^;]*' | tail -1")")"
# Network
FW=$(for m in $SRV; do on $m "grep -q ENABLED=yes /etc/ufw/ufw.conf && ufw status 2>/dev/null | grep -q 'Status: active'" || echo $m; done | xargs); PORTS=$(on desk "nmap -Pn -n -T4 -p 1-10000 $SHOP" | grep open | cut -d/ -f1 | xargs)
st PR.IR-01.1 $([ -z "$FW" ] && echo in_place || echo missing) "no firewall on: ${FW:-none}; ports open on shop from the office: ${PORTS:-none}"
DB=$(on desk "nc -z -w3 $SHOP 5432" && echo reachable || echo closed)
SAME=$([ "$(ip4 desk | cut -d. -f3)" = "$(echo $SHOP | cut -d. -f3)" ] && echo same || echo separate)
st PR.IR-01.2 $([ $DB = closed ] && [ $SAME = separate ] && echo in_place || echo missing) "office computer and shop server: $SAME network; database from the office: $DB"
# Logs
if echo "$HAVE" | grep -qx vault; then K=check-$RANDOM$RANDOM; for m in shop files; do on $m "logger $K"; done; sleep 8; LG=$(on vault "grep -l $K /var/log/remote/*.log 2>/dev/null | wc -l"); KEEP=$(on vault "grep -hoE 'rotate [0-9]+|monthly' /etc/logrotate.d/remote 2>/dev/null" | xargs); AL=$(on vault "systemctl is-active log-watch.timer"); else LG=0; KEEP=""; AL=none; fi
st PR.PS-04.1 $([ "$LG" -ge 2 ] && [ -n "$KEEP" ] && echo in_place || echo partly) "servers whose test message arrived on another machine: $LG; kept: ${KEEP:-$(on shop "grep -oE 'rotate [0-9]+|daily|weekly|monthly' /etc/logrotate.d/rsyslog | head -2 | xargs") on the same machine}"
st PR.PS-04.4 $([ "$AL" = active ] && echo in_place || echo missing) "alert when a server stops sending logs: $AL"
# Backups
if echo "$HAVE" | grep -qx vault; then SEP=$(on vault "find /srv/backup -name 'data*.dump' -mmin -1440 | wc -l"); SYS=$(on vault "find /srv/backup -name 'system*' -mmin -1440 | wc -l"); else SEP=0; SYS=$(on shop "ls /var/backups/shop/system.tar.gz | wc -l"); fi
EV=$(on shop "ls /etc/cron.hourly/shop-backup /etc/cron.daily/shop-backup 2>/dev/null | grep -oE 'hourly|daily'")
st PR.DS-11.1 partly "copies made: $EV (the order asks for almost continuous copies of critical data); data copies on a separate machine: $SEP; on the shop server itself: $(on shop "ls /var/backups/shop 2>/dev/null | grep -c dump")"
RT=$(tail -1 $C/restore-tests.csv); st PR.DS-11.2 $([ -n "$RT" ] && echo in_place || echo missing) "last recorded restore test: ${RT:-none}"
OFF=0; echo "$HAVE" | grep -qx remote && OFF=$(on remote "find /srv/copy -name '*.age' -mmin -1440 | wc -l"); st PR.DS-11.3 $([ $OFF -gt 0 ] && echo in_place || echo missing) "encrypted copies in a second location: $OFF"
st PR.DS-11.4 $([ -n "$RT" ] && echo partly || echo missing) "$([ -n "$RT" ] && echo 'restore result recorded, but there is no continuity plan to test it with' || echo 'no continuity plan and no recorded test')"
st PR.DS-11.5 $([ "$SYS" -gt 0 ] && echo in_place || echo missing) "separate copies of the system settings: $SYS"
echo "$1: $(cut -f2 $OUT | sort | uniq -c | xargs)" | tee -a $O/summary.txt
