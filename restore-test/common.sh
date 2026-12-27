export B=/usr/lib/postgresql/16/bin R=/var/lib/restore-demo TZ=Europe/Bucharest PGTZ=Europe/Bucharest
as() { runuser -u postgres -- "$@"; }
start_db() { as $B/initdb -D "$1" -U postgres --auth-local=trust --auth-host=scram-sha-256 -E UTF8 --locale=C.UTF-8 >/dev/null; printf "port=$2\nlisten_addresses='127.0.0.1'\nunix_socket_directories='$R/sock'\nshared_buffers=1GB\nmaintenance_work_mem=512MB\nmax_wal_size=4GB\ntimezone='Europe/Bucharest'\n" >> "$1/postgresql.conf"; as $B/pg_ctl -D "$1" -w -l "$1.log" start >/dev/null; }
