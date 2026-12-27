# Logs kept on another machine for 12 months, with an alert when a server on the list stops sending. Needs $VAULT.
SENDERS="shop files"
on vault "echo $SENDERS | tr ' ' '\n' > /etc/log-senders; mkdir -p /var/log/remote; chown syslog:adm /var/log/remote; cat > /etc/rsyslog.d/10-remote.conf <<'X'
module(load=\"imtcp\" KeepAlive=\"on\")
template(name=\"R\" type=\"string\" string=\"/var/log/remote/%HOSTNAME%.log\")
ruleset(name=\"r\") { action(type=\"omfile\" dynaFile=\"R\") }
input(type=\"imtcp\" port=\"514\" ruleset=\"r\")
X
printf '/var/log/remote/*.log {\n monthly\n rotate 12\n compress\n missingok\n su root adm\n postrotate\n  /usr/lib/rsyslog/rsyslog-rotate\n endscript\n}\n' > /etc/logrotate.d/remote; systemctl restart rsyslog
cat > /usr/local/sbin/log-watch <<'X'
#!/bin/sh
# Alerts about every server on the list whose log is missing or older than two minutes
while read -r n; do f=/var/log/remote/\$n.log; t=\$(stat -c %Y \$f 2>/dev/null || echo 0); [ \$(( \$(date +%s) - t )) -gt 120 ] && echo \"\$(date +%s) no logs from \$n\" >> /var/log/log-alerts; done < /etc/log-senders; true
X
chmod +x /usr/local/sbin/log-watch; printf '[Service]\nType=oneshot\nExecStart=/usr/local/sbin/log-watch\n' > /etc/systemd/system/log-watch.service
printf '[Timer]\nOnBootSec=150\nOnUnitActiveSec=30\nAccuracySec=1\n[Install]\nWantedBy=timers.target\n' > /etc/systemd/system/log-watch.timer; systemctl daemon-reload; systemctl enable -q --now log-watch.timer"
# Each server keeps its messages in a queue while the log machine is away. The messages come straight from the system journal:
# inside these containers the usual socket is blocked by AppArmor, so the log program ran but received nothing.
for m in $SENDERS; do on $m "sed -i 's/^module(load=\"imuxsock\").*/module(load=\"imjournal\" StateFile=\"imjournal.state\")/' /etc/rsyslog.conf; cat > /etc/rsyslog.d/60-vault.conf <<'X'
*.* action(type=\"omfwd\" target=\"$VAULT\" port=\"514\" protocol=\"tcp\" KeepAlive=\"on\" action.resumeRetryCount=\"-1\" action.resumeInterval=\"10\" queue.type=\"LinkedList\" queue.filename=\"vault\" queue.maxDiskSpace=\"200m\" queue.saveOnShutdown=\"on\")
X
echo '* * * * * root logger -t heartbeat alive' > /etc/cron.d/heartbeat; chmod 644 /etc/cron.d/heartbeat; systemctl restart rsyslog; logger -t heartbeat start"; done
