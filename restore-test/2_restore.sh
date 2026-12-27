#!/bin/bash
# Restores the backup into an isolated environment and times every step. Run through: unshare -n
set -uo pipefail; cd "$(dirname "$0")"; . ./common.sh
python3 -c "import fcntl,socket,struct; s=socket.socket(); fcntl.ioctl(s,0x8914,struct.pack('16sh',b'lo',0x49))"  # loopback up, no other interface exists
S=$R/restored; mkdir -p $S/files; chown -R postgres $S; L=$R/evidence/timeline.tsv; : > $L
T0=$(date +%s.%N)
step() { local a=$(date +%s.%N); local label="$1"; shift; "$@" > $R/evidence/last.log 2>&1; local rc=$?; local b=$(date +%s.%N)
  printf "%s\t%.1f\t%.1f\t%s\n" "$label" $(echo "$a-$T0"|bc) $(echo "$b-$a"|bc) "$([ $rc = 0 ] && echo ok || echo FAILED)" | tee -a $L
  { echo "== $label rc=$rc"; tail -5 $R/evidence/last.log; } >> $R/evidence/details.log; return $rc; }
: > $R/evidence/details.log
isolated() { ! timeout 5 bash -c 'exec 3<>/dev/tcp/1.1.1.1/443' && [ "$(tail -n +3 /proc/net/dev | cut -d: -f1 | tr -d ' ')" = lo ]; }
step "Test environment has no way out to other systems" isolated
step "Backup files are complete (checksums match)" bash -c "cd $R/backup && sha256sum -c SHA256SUMS"
step "New database server started" start_db $S/db 55433
P="psql -v ON_ERROR_STOP=1 -q -h $R/sock -p 55433 -U postgres"
$P -c "create database shop"
rst() { as $B/pg_restore -h $R/sock -p 55433 -U postgres -d shop "$@" $R/backup/shop.dump; }
step "First database restore" rst --exit-on-error
if [ $? != 0 ]; then
  $P -c "drop database shop" -c "create database shop"
  step "Repair: database accounts created by hand" $P -c "create role shop_owner nologin" -c "create role shop_app login password 'demo-only'"
  step "Second database restore" rst --exit-on-error -j 2
fi
step "Files restored" tar -xzf $R/backup/files.tar.gz -C $S/files
export DATABASE_URL="postgresql://shop_app:demo-only@127.0.0.1:55433/shop" UPLOADS_DIR=$S/files PORT=8099
app() { python3 app.py & echo $! > $R/app.pid; sleep 1; for i in 1 2 3 4 5 6 7 8 9 10; do kill -0 $(cat $R/app.pid) 2>/dev/null || return 1; curl -s -o /dev/null http://127.0.0.1:8099/ && return 0; sleep 0.5; done; return 1; }
step "First application start" app
if [ $? != 0 ]; then
  newkey() { head -c 32 /dev/urandom | base64 > $S/session.key; }
  step "Repair: missing application key replaced" newkey
  export SESSION_SECRET=$(cat $S/session.key)
  step "Second application start" app
fi
IFS='|' read OID OTOTAL < $R/evidence/agreed_order.txt
login() { curl -sf -c $S/jar -H 'Content-Type: application/json' -d '{"email":"test@example.com","password":"demo-only-password"}' http://127.0.0.1:8099/login; }
order() { curl -sf -b $S/jar http://127.0.0.1:8099/orders/$OID | python3 -c "import sys,json; d=json.load(sys.stdin); print(d); sys.exit(0 if d['total']==d['lines_total']=='$OTOTAL' else 1)"; }
note() { curl -sf -b $S/jar -o $S/note.txt http://127.0.0.1:8099/orders/$OID/document && grep -q "Delivery note note-$OID" $S/note.txt; }
step "Test user signs in" login
step "Agreed order opens with the right total" order
step "Its delivery note opens" note
T1=$(date +%s.%N); printf "TOTAL\t%.1f\n" $(echo "$T1-$T0"|bc) | tee -a $L
# Comparison with the figures noted at the moment of the failure
Q="$P -d shop -At -F|"
$Q -f checks.sql > $R/evidence/restored.txt
paste -d'|' $R/evidence/source.txt $R/evidence/restored.txt | cut -d'|' -f1,2,4
$Q -c "select id,status,total from orders where created_at >= '2026-12-15' order by id" | tr '|' '\t' > $R/evidence/restored_recent.tsv
python3 - <<Y
import os
R='$R/evidence/'
a={l.split('\t')[0]:l for l in open(R+'source_recent.tsv')}; b={l.split('\t')[0]:l for l in open(R+'restored_recent.tsv')}
print('orders missing', len(a.keys()-b.keys()), '| orders with an old status', sum(1 for k in b if a[k]!=b[k]))
Y
$Q -c "select file_name from documents" | sort > $S/expected; (cd $S/files && ls) | sort > $S/present
echo "documents without a file: $(comm -23 $S/expected $S/present | wc -l) of $(wc -l < $S/expected); files restored $(wc -l < $S/present)"
$Q -c "select 'first and last order without a file', min(to_char(o.created_at,'YYYY-MM-DD HH24:MI')), max(to_char(o.created_at,'YYYY-MM-DD HH24:MI')) from orders o join documents d on d.order_id=o.id where o.created_at > '2026-12-21 21:59'"
M=$(comm -23 $S/expected $S/present | head -1 | tr -dc 0-9); echo "opening the note of order $M: $(curl -s -b $S/jar http://127.0.0.1:8099/orders/$M/document)"
echo "wrong password: $(curl -s -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' -d '{"email":"test@example.com","password":"x"}' http://127.0.0.1:8099/login)  no sign-in: $(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8099/orders/$OID)"
kill $(cat $R/app.pid); as $B/pg_ctl -D $S/db -m fast stop > /dev/null
