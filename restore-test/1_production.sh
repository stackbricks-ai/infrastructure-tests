#!/bin/bash
# Builds the demonstration system and its nightly backup, adds a morning of work, then destroys it.
set -euo pipefail; cd "$(dirname "$0")"; . ./common.sh
rm -rf $R; mkdir -p $R/{sock,prod-files,backup,evidence}; chown -R postgres $R
start_db $R/prod 55432
P="psql -v ON_ERROR_STOP=1 -q -h $R/sock -p 55432 -U postgres"
$P -c "create role shop_owner nologin" -c "create role shop_app login password 'demo-only'" -c "create database shop owner shop_owner"
P="$P -d shop"
(echo "set role shop_owner;"; cat schema.sql) | $P
$P <<'S'
select setseed(0.27);
insert into customers(name,city) select 'Demo customer '||i, (array['București','Cluj-Napoca','Iași','Timișoara','Brașov'])[1+i%5] from generate_series(1,20000) i;
insert into products(name,price) select 'Demo product '||i, round((5+random()*495)::numeric,2) from generate_series(1,500) i;
S
python3 - <<'S' | $P
import hashlib, os
salt=os.urandom(16).hex()
print(f"insert into users(email,salt,hash) values('test@example.com','{salt}','{hashlib.pbkdf2_hmac('sha256',b'demo-only-password',bytes.fromhex(salt),200000).hex()}');")
S
$P -v n=1200000 -v t0='2024-12-22 02:00' -v t1='2026-12-22 02:00' -f orders.sql
$P -c "update orders set status=case when created_at < '2026-12-20' then 'paid' else 'new' end"
docs() { $P -At -c "insert into documents(order_id,file_name,created_at) select id, 'note-'||id||'.txt', created_at from orders o where created_at >= '2026-12-08' and not exists (select 1 from documents d where d.order_id=o.id) returning file_name||'|'||extract(epoch from created_at)::bigint" | python3 -c "
import sys,os
for l in sys.stdin:
    n,t=l.strip().split('|'); p='$R/prod-files/'+n
    open(p,'w').write(('Delivery note '+n+'\n')+'Example text for the demonstration.\n'*300); os.utime(p,(int(t),int(t)))"; }
docs
$P -c "grant usage on schema public to shop_app" -c "grant select,insert,update on all tables in schema public to shop_app" -c "vacuum analyze"
# The evening copy of the files (22:00) and the nightly database backup (02:00)
( cd $R/prod-files && find . -type f ! -newermt '2026-12-21 22:00' -print0 | tar --null -T - -czf $R/backup/files.tar.gz )
as $B/pg_dump -h $R/sock -p 55432 -U postgres -Fc -f $R/backup/shop.dump shop
( cd $R/backup && sha256sum files.tar.gz shop.dump > SHA256SUMS )
# A morning of work after the backup
$P -v n=960 -v t0='2026-12-22 02:00' -v t1='2026-12-22 11:40' -f orders.sql; docs
$P -c "update orders set status='paid' where id in (select id from orders where status='new' and created_at between '2026-12-20' and '2026-12-22 02:00' order by random() limit 700)"
$P -At -F'|' -f checks.sql > $R/evidence/source.txt
$P -At -c "copy (select id,status,total from orders where created_at >= '2026-12-15' order by id) to stdout" > $R/evidence/source_recent.tsv
$P -At -F'|' -c "select o.id, o.total from orders o join documents d on d.order_id=o.id where o.created_at < '2026-12-21 18:00' order by o.id desc limit 1" > $R/evidence/agreed_order.txt
$P -At -c "select pg_size_pretty(pg_database_size('shop')), pg_database_size('shop')" > $R/evidence/size.txt; ls -l $R/backup >> $R/evidence/size.txt; ls $R/prod-files | wc -l >> $R/evidence/size.txt
# The failure: the server and its files are gone
as $B/pg_ctl -D $R/prod -m immediate stop >/dev/null; rm -rf $R/prod $R/prod-files $R/prod.log
echo "production destroyed"; cat $R/evidence/size.txt $R/evidence/source.txt
