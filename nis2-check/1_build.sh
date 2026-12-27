#!/bin/bash
# The demonstration company as we "found" it. The gaps are built in on purpose.
. "$(dirname "$0")/lib.sh"; set -u
export DEBIAN_FRONTEND=noninteractive
sudo systemctl stop docker docker.socket 2>/dev/null; sudo iptables -P FORWARD ACCEPT; sudo iptables -t nat -A POSTROUTING -s 10.10.0.0/16 ! -d 10.10.0.0/16 -j MASQUERADE
which lxc >/dev/null || sudo snap install lxd; sudo lxd waitready --timeout 60; sudo lxd init --auto --storage-backend dir; sudo chmod 666 /var/snap/lxd/common/lxd/unix.socket
lxc network create office ipv4.address=10.10.1.1/24 ipv4.nat=false ipv6.address=none
for m in shop desk; do lxc launch ubuntu:24.04 $m -n office || exit 1; done
lxc launch ubuntu:20.04 files -n office || exit 1
for m in shop desk files; do ready $m; done
SNAP=20260901T000000Z   # installs the versions of 1 September, as on a server nobody has updated since
on shop "systemctl disable --now unattended-upgrades apt-daily.timer apt-daily-upgrade.timer; apt-get -qq update --snapshot $SNAP; apt-get -qq install -y --allow-downgrades --snapshot $SNAP nginx postgresql vsftpd >/dev/null 2>&1; echo installed: \$(dpkg-query -W -f '\${Package} \${Version}, ' nginx postgresql-16 vsftpd openssh-server)"
on desk "apt-get -qq update; apt-get -qq install -y nmap oathtool expect postgresql-client netcat-openbsd >/dev/null 2>&1; which nmap oathtool expect"
on files "systemctl disable --now unattended-upgrades 2>/dev/null; true"
on desk "for k in ana bogdan maria; do ssh-keygen -q -t ed25519 -N '' -f /root/\$k; done"
for k in ana bogdan maria; do on desk "cat /root/$k.pub" > /tmp/$k.pub; done
for m in shop files; do
  for u in ana bogdan maria support; do on $m "useradd -m -s /bin/bash $u; install -d -m700 -o $u /home/$u/.ssh; usermod -aG sudo $u"; done
  for u in ana bogdan maria; do lxc file push -q /tmp/$u.pub $m/home/$u/.ssh/authorized_keys; done
  cat /tmp/{ana,bogdan,maria}.pub > /tmp/all.pub; lxc file push -q /tmp/all.pub $m/home/support/.ssh/authorized_keys
  on $m "chown -R ana /home/ana/.ssh; chown -R bogdan /home/bogdan/.ssh; chown -R maria /home/maria/.ssh; chown -R support /home/support/.ssh; chmod 600 /home/*/.ssh/authorized_keys; echo '%sudo ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/90-all; rm -f /etc/ssh/sshd_config.d/*; echo 'PasswordAuthentication yes' > /etc/ssh/sshd_config.d/10-company.conf; systemctl restart ssh"
done
on shop "V=\$(ls /etc/postgresql); echo \"listen_addresses='*'\" >> /etc/postgresql/\$V/main/postgresql.conf; echo 'host all all 10.10.0.0/16 scram-sha-256' >> /etc/postgresql/\$V/main/pg_hba.conf; systemctl restart postgresql; sleep 3
cd /tmp; sudo -u postgres psql -qc \"create role shop login password 'demo-only'\" -c 'create database shop owner shop'
sudo -u postgres psql -q -d shop -c \"create table orders as select g id, now()-random()*interval '700 days' created_at, round((5+random()*495)::numeric,2) total from generate_series(1,200000) g; alter table orders add primary key(id); grant select on orders to shop\"
mkdir -p /var/backups/shop; cat > /etc/cron.daily/shop-backup <<'X'
#!/bin/sh
cd /tmp
runuser -u postgres -- pg_dump -Fc shop > /var/backups/shop/data.dump
tar czf /var/backups/shop/system.tar.gz /etc 2>/dev/null
X
chmod +x /etc/cron.daily/shop-backup; /etc/cron.daily/shop-backup; ls -l /var/backups/shop"
lxc list -c ns4
