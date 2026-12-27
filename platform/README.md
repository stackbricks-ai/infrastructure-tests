# A platform rebuilt from code, with its acceptance checks

`run.sh` builds a small shop with a database on a local Kubernetes cluster from Terraform code, then runs seven checks: a release, a broken release, a return to the previous version, a manual change, an alert, a database restore, and a full rebuild after deletion.

Needs Docker, kind, kubectl, Terraform and Python 3, and takes about 15 minutes. It runs on your own machine, not in a cloud account.

- `results/times.tsv`: how long each step took
- `results/tests.tsv`: requests sent and failed during the releases
- `results/data_compare.txt`: the data before and after

Version 3 of the shop fails its health check on purpose.
