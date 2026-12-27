# Demonstration restore test

A small order system with synthetic data, its nightly backup, a simulated failure and a timed restore.
It is the source of the example report on stackbricks.com. No customer data.

1. `1_production.sh` builds the system, makes the backups, adds a simulated morning of orders and deletes everything except the backups.
2. `unshare -n ./2_restore.sh` restores into a separate server and folder with no network, and times each step.

Needs PostgreSQL 16, Python 3 with `psycopg`, `curl` and root (the scripts create and delete `/var/lib/restore-demo`).
The passwords in the scripts exist only inside this demonstration.

Built-in gaps: files copied four hours before the database, database accounts and the application key left out of the backup, one database backup a night.
Results of the run used in the report: `results/run3.txt`.
