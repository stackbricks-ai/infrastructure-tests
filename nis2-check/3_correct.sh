#!/bin/bash
# The corrections. In a customer's project this is a separate order, not part of the check.
. "$(dirname "$0")/lib.sh"; set -u; export DEBIAN_FRONTEND=noninteractive
lxc network create servers ipv4.address=10.10.2.1/24 ipv4.nat=false ipv6.address=none; lxc network create safe ipv4.address=10.10.3.1/24 ipv4.nat=false ipv6.address=none; lxc network create away ipv4.address=10.10.4.1/24 ipv4.nat=false ipv6.address=none
# Between the networks everything is closed, except what is listed here
I="sudo iptables"; $I -N BETWEEN; $I -I FORWARD 1 -s 10.10.0.0/16 -d 10.10.0.0/16 -j BETWEEN; $I -A BETWEEN -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
$I -A BETWEEN -s 10.10.1.0/24 -p icmp -j ACCEPT
$I -A BETWEEN -s 10.10.1.0/24 -d 10.10.2.0/24 -p tcp -m multiport --dports 22,80 -j ACCEPT
for n in 3 4; do $I -A BETWEEN -s 10.10.1.0/24 -d 10.10.$n.0/24 -p tcp --dport 22 -j ACCEPT; done
$I -A BETWEEN -s 10.10.2.0/24 -d 10.10.3.0/24 -p tcp --dport 514 -j ACCEPT
for n in 2 4; do $I -A BETWEEN -s 10.10.3.0/24 -d 10.10.$n.0/24 -p tcp --dport 22 -j ACCEPT; done
$I -A BETWEEN -j DROP
lxc delete -f files      # the unsupported machine is replaced, not repaired
lxc launch ubuntu:24.04 files -n servers; lxc launch ubuntu:24.04 vault -n safe; lxc launch ubuntu:24.04 remote -n away
lxc stop shop; lxc config device set shop eth0 network=servers; lxc start shop
for m in files vault remote shop; do ready $m; done
SHOP=$(ip4 shop); FILES=$(ip4 files); VAULT=$(ip4 vault); REMOTE=$(ip4 remote); DESK=$(ip4 desk)
for m in shop files vault remote; do on $m "apt-get -qq update; apt-get -qq -y dist-upgrade >/dev/null 2>&1; apt-get -qq install -y unattended-upgrades ufw libpam-google-authenticator age rsyslog >/dev/null 2>&1; apt-get -qq -y purge vsftpd >/dev/null 2>&1; for t in apt-daily apt-daily-upgrade; do mkdir -p /etc/systemd/system/\$t.timer.d; printf '[Timer]\nOnCalendar=\nOnCalendar=*-*-* 0/4:00:00\nRandomizedDelaySec=15m\n' > /etc/systemd/system/\$t.timer.d/often.conf; done
printf 'APT::Periodic::Update-Package-Lists \"always\";\nAPT::Periodic::Unattended-Upgrade \"always\";\n' > /etc/apt/apt.conf.d/20auto-upgrades; systemctl daemon-reload
systemctl enable -q --now unattended-upgrades apt-daily.timer apt-daily-upgrade.timer; systemctl restart apt-daily.timer apt-daily-upgrade.timer"; done
# Personal accounts, a second step, separate administrator accounts
lxc file push -q $C/people.csv shop/etc/people.csv
for m in shop files vault remote; do lxc file push -q $C/people.csv $m/etc/people.csv
  on $m "userdel -r support 2>/dev/null; rm -f /etc/sudoers.d/90-all; for u in ana bogdan maria; do id \$u >/dev/null 2>&1 && gpasswd -d \$u sudo >/dev/null 2>&1; done; id ana >/dev/null 2>&1 || useradd -m -s /bin/bash ana; useradd -m -s /bin/bash -G sudo ana-admin
for u in ana ana-admin; do install -d -m700 -o \$u /home/\$u/.ssh; done"
  P=$(head -c 18 /dev/urandom | base64); on $m "echo 'ana-admin:$P' | chpasswd"; on desk "umask 077; echo '$P' > /root/pw-$m"   # a different administrator password on every machine
  for u in ana ana-admin; do lxc file push -q /tmp/ana.pub $m/home/$u/.ssh/authorized_keys; on $m "chown $u /home/$u/.ssh/authorized_keys; chmod 600 /home/$u/.ssh/authorized_keys; runuser -u $u -- google-authenticator -q -t -d -f -r 3 -R 30 -w 3 -C >/dev/null"; done
  on $m "sed -i 's/^@include common-auth/auth required pam_google_authenticator.so/' /etc/pam.d/sshd; rm -f /etc/ssh/sshd_config.d/*; printf 'PasswordAuthentication no\nKbdInteractiveAuthentication yes\nPermitRootLogin no\nAuthenticationMethods publickey,keyboard-interactive\n' > /etc/ssh/sshd_config.d/10-company.conf; systemctl restart ssh
cat > /usr/local/sbin/close-accounts <<'X'
#!/bin/sh
# Closes the accounts of everyone with a leaving date in /etc/people.csv
tail -n +2 /etc/people.csv | while IFS=, read -r u role left; do [ -n \"\$left\" ] && for a in \$u \$u-admin; do id \$a >/dev/null 2>&1 && usermod -L -e 1 \$a; done; done; true
X
chmod +x /usr/local/sbin/close-accounts
printf '[Service]\nType=oneshot\nExecStart=/usr/local/sbin/close-accounts\n' > /etc/systemd/system/close-accounts.service
printf '[Timer]\nOnCalendar=hourly\nPersistent=true\n[Install]\nWantedBy=timers.target\n' > /etc/systemd/system/close-accounts.timer
systemctl daemon-reload; systemctl enable -q --now close-accounts.timer; systemctl start close-accounts"
done
# Database only for the shop itself, firewall on every server
on shop "V=\$(ls /etc/postgresql); sed -i \"/^listen_addresses='\*'/d\" /etc/postgresql/\$V/main/postgresql.conf; sed -i '/10.10.0.0/d' /etc/postgresql/\$V/main/pg_hba.conf; systemctl restart postgresql; ufw allow 80/tcp; ufw allow from $DESK to any port 22 proto tcp; ufw --force enable" | tail -1
on files "ufw allow from $DESK to any port 22 proto tcp; ufw --force enable" | tail -1
on vault "ufw allow from $DESK to any port 22 proto tcp; ufw allow from 10.10.2.0/24 to any port 514 proto tcp; ufw --force enable" | tail -1
on remote "ufw allow from $DESK to any port 22 proto tcp; ufw allow from $VAULT to any port 22 proto tcp; ufw --force enable" | tail -1
. "$D/3b_logs.sh"
# The vault fetches the copies, so the shop server cannot delete them. An encrypted copy goes to a second location.
on vault "ssh-keygen -q -t ed25519 -N '' -f /root/fetch; age-keygen -o /root/age.key 2>/dev/null; mkdir -p /srv/backup"; on vault "cat /root/fetch.pub" > /tmp/fetch.pub
for m in shop remote; do on $m "useradd -m -s /bin/bash copies; install -d -m700 -o copies /home/copies/.ssh"; lxc file push -q /tmp/fetch.pub $m/home/copies/.ssh/authorized_keys; on $m "chown copies /home/copies/.ssh/authorized_keys; printf 'Match User copies\n AuthenticationMethods publickey\n' >> /etc/ssh/sshd_config.d/10-company.conf; systemctl restart ssh"; done
on shop "ufw allow from $VAULT to any port 22 proto tcp >/dev/null; chgrp -R copies /var/backups/shop; chmod 750 /var/backups/shop; mv /etc/cron.daily/shop-backup /etc/cron.hourly/shop-backup; sed -i '\$a chgrp copies /var/backups/shop/*; chmod 640 /var/backups/shop/*' /etc/cron.hourly/shop-backup; /etc/cron.hourly/shop-backup"
on remote "install -d -o copies /srv/copy"
on vault "cat > /usr/local/sbin/fetch-copies <<'X'
#!/bin/bash
set -e; T=\$(date +%Y%m%d-%H%M); S='-i /root/fetch -o StrictHostKeyChecking=accept-new'
scp -q \$S copies@$SHOP:/var/backups/shop/data.dump /srv/backup/data-\$T.dump
scp -q \$S copies@$SHOP:/var/backups/shop/system.tar.gz /srv/backup/system-\$T.tar.gz
for f in data-\$T.dump system-\$T.tar.gz; do age -r \$(age-keygen -y /root/age.key) -o /tmp/\$f.age /srv/backup/\$f; scp -q \$S /tmp/\$f.age copies@$REMOTE:/srv/copy/; rm /tmp/\$f.age; done
X
chmod +x /usr/local/sbin/fetch-copies; echo '20 * * * * root /usr/local/sbin/fetch-copies' > /etc/cron.d/fetch-copies; /usr/local/sbin/fetch-copies; ls -l /srv/backup"; on remote "ls -l /srv/copy"; on vault "cat /root/age.key" > /tmp/offline.key   # the owner keeps a copy of the key outside all servers
printf 'name,use,owner\nshop,web shop and its database,ana\ndesk,office computer,bogdan\nfiles,shared files,ana\nvault,logs and backups,ana\nremote,second backup location,ana\n' > $C/machines.csv
printf 'process,use,owner\nnginx,web server,ana\nsshd,remote sign-in,ana\npostgres,shop database,ana\n' > $C/software.csv
printf 'account,role,left\nana,administrator,\nbogdan,office,\nmaria,administrator,2026-09-30\ncopies,fetches the backups,\n' > $C/people.csv
# Restart everything, to prove that the corrections stay after a restart
for m in shop files vault remote; do lxc restart $m; done; for m in shop files vault remote; do ready $m; done
