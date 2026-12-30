# A platform rebuilt from code, with its acceptance checks

`run.sh` builds a small shop with a database on a local Kubernetes cluster from Terraform code, then runs seven checks: a release, a broken release, a return to the previous version, a manual change, an alert, a database restore, and a full rebuild after deletion.

| Check | Result |
|---|---|
| First build, from nothing | 75 s |
| New version while people use the shop | 9 s, 0 of 1,000 requests failed |
| Broken version | Stopped after 67 s, 0 of 2,000 requests failed |
| Back to the previous version | 9 s, 0 of 1,000 requests failed |
| Change made by hand | Found and corrected |
| Alert when the shop stops | After 77 s |
| Everything deleted, then rebuilt with its data | 66 s, the same 500,000 orders |

What this does not show:

- The data comes back from a backup made minutes before the deletion, kept outside the cluster. Nobody ordered anything in between. With a nightly backup, the orders of the day would be missing.
- The test requests only read an order. They do not write.
- It is a small shop on one machine. A cloud account takes longer, for example to create the servers.

Run it with `./run.sh`. Before a second run, remove the old cluster and its notes:

```bash
kind delete cluster --name staging
rm -f 1-cluster/*.tfstate* 2-platform/*.tfstate*
```

Needs Docker, kind, kubectl, Terraform, `sudo` and Python 3, and takes about 15 minutes. It uses port 8080 and the folder `/tmp/backup`. It runs on your own machine, not in a cloud account.

- `results/times.tsv`: how long each step took
- `results/tests.tsv`: requests sent and failed during the releases
- `results/data_compare.txt`: the data before and after

Version 3 of the shop fails its health check on purpose.
