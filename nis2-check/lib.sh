D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); O=$D/results; C=$D/company
on() { local m=$1; shift; lxc exec "$m" -- bash -c "$*" </dev/null; }
ip4() { lxc list "^$1\$" -c 4 -f csv | grep -oE '10\.[0-9]+\.[0-9]+\.[0-9]+' | head -1; }
ready() { for i in $(seq 1 90); do on $1 "systemctl is-system-running 2>/dev/null | grep -qE 'running|degraded'" && [ -n "$(ip4 $1)" ] && return 0; sleep 1; done; echo "NOT READY $1"; return 1; }
say() { echo; echo "=== $(date -u +%H:%M:%S) $*"; }
