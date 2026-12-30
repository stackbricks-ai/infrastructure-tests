# Demonstration restore test

A small order system with synthetic data, its nightly backup, a simulated failure and a timed restore.
It is the source of the example report on stackbricks.com. No customer data.

1. `1_production.sh` builds the system, makes the backups, adds a simulated morning of orders and deletes everything except the backups.
2. `unshare -n ./2_restore.sh` restores into a separate server and folder with no network, and times each step.

Needs PostgreSQL 16, Python 3 with `psycopg`, `curl` and root (the scripts create and delete `/var/lib/restore-demo`).
The passwords in the scripts exist only inside this demonstration.

| Result | |
|---|---|
| Shop usable again | After 8.5 seconds of machine time, for a database of 573 MB |
| First database restore | Failed, because the backup had no database accounts |
| First start of the shop | Failed, because the application key was not in the backup |
| Orders lost | 960, everything after the backup at 02:00 |
| Orders with an old status | 700 |
| Delivery notes missing | 267 of 23,163, because the files are copied four hours before the database |

The 8.5 seconds are not a forecast. The scripts knew both problems and repaired them at once. A person would first have to find them, and a real system is larger. The times inside the story, such as 02:00, are simulated.

Run it as root, on a machine that you do not need. Each restore needs a fresh first step:

```bash
./1_production.sh
unshare -n ./2_restore.sh
```

Built-in gaps: files copied four hours before the database, database accounts and the application key left out of the backup, one database backup a night.
`results/run3.txt` is the run used in the report. The other files hold the figures noted before the failure and after the restore.
