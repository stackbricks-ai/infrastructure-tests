# Upgrading a Kubernetes cluster by one version, and the way back

Our own trial from the night of 27 to 28 December 2026. A cluster goes from Kubernetes 1.35.8 to 1.36.4 and back while a demonstration shop receives about 20 requests a second.

**It ran on our own small test cluster, not on AWS.** Three machines, all inside one GitHub machine with two processors and 7 GB of memory. The times are machine times. They say nothing about the hours that a customer's cluster would take.

## Result

The upgrade worked in all four complete runs, in 387 to 480 seconds. In the main run the shop gave the same answers to our 61 questions afterwards as before.

| Part, main run | Time | Requests to the shop | Failed |
|---|---|---|---|
| Control plane | 184 s | 3,680 | 0 |
| Its machine | 24 s | 776 | 0 |
| First worker | 114 s | 2,586 | 4 |
| Second worker | 93 s | 2,160 | 30 |
| **Whole upgrade, with pauses** | **480 s** | **9,202** | **34** |

- **All 34 failures hit customers with an open connection.** The likely cause: the shop's public address moved to another machine, which did not know these connections. Two more runs with the same settings had 42 failures in 8,812 requests and 31 in 7,907.
- **With one other setting, none of 7,420 requests failed.** We ran it once. The address can then stay where it is while a machine is emptied (`externalTrafficPolicy: Cluster`). The price: the shop no longer sees the visitor's own address.
- The control plane itself did not answer for 73 and 44 seconds, and for another 5 seconds when its machine was upgraded. The shop kept running, but nobody could change anything. A cluster with three control machines should avoid most of this. We did not test that.
- The small order program with one copy and a local disk was away for 92 seconds. The check had announced that. It confirmed 1,446 orders during the run, and all of them were on the disk at the end.
- All 30 test customers lost their cart, because this shop keeps carts in memory.
- Afterwards almost everything ran on one worker. Kubernetes does not spread programs again by itself.

## The check before the upgrade

`ready-check.py` only reads. We built problems into the test system first, and it found all of them, plus two that we had not built in. It said STOP 15 times. After the corrections it said STOP zero times, and only then may the upgrade start.

| Kind | What it found | What would have happened |
|---|---|---|
| Interfaces and settings | An old switch, `TopologyAwareHints`, in 11 places | The new control plane does not start |
| | A switch for an old kind of volume (`gitRepo`) | The new version of the program that runs each machine (kubelet) does not start |
| | A program that uses this volume | It does not start on 1.36 |
| | A job file from before version 1.25 | It cannot be installed, already today |
| | An alarm on a measurement that got a new name | It stays silent |
| | A test version of an interface | Works in 1.36, gone in 1.37 |
| Add-ons | cert-manager 1.20, which lists Kubernetes 1.32 to 1.35 | Not supported. We updated it to 1.21, which lists 1.33 to 1.36 |
| Emptying a machine | A rule that the only copy of a program must always run | Emptying waits forever |
| | A program started by hand | Emptying is refused |
| | A leftover rule of a removed security tool | Programs cannot start again on another machine |
| | A program that reserves 70% of a machine and uses almost nothing | No room for the others |
| | *Not built in:* the shop's gateway and the cluster's name server | Both copies could be stopped at the same time |

`results/proof.txt` shows for most findings that they are real. For example, version 1.36.4 answers `unrecognized feature gate: TopologyAwareHints` and stops.

No interface disappears between 1.35 and 1.36. We asked a fresh cluster of each version (`target.sh`) and compared the lists, instead of relying on documentation.

The check knows the add-ons in `addons.tsv` and the renamed measurements in `renamed.tsv`. For anything else it says LOOK, never ok. A list for a customer's add-ons has to be written each time.

## The way back

We tried three ways. With each of them the shop came back to 1.35.8 and worked.

| Way | Time | Requests to the shop | Failed | What is lost |
|---|---|---|---|---|
| Put the backup back | 269 s | 6,451 | 371 | Everything that was changed in the cluster after the backup |
| The same, with the other setting of the entrance | 175 s | 6,094 | 251 | The same |
| Install the old version over the new one | 358 s | 8,452 | 57 | Nothing in our test |
| Leave the old cluster untouched and move to a second one | 25 s | 7,508 (whole test) | 0 | Customers' carts |

- **Backup:** for 23 seconds no request got a good answer, and for 15 seconds in the other run. The control plane was away for 12 and 10 seconds.
- **Old version over the new one:** this worked, but the Kubernetes documentation does not describe it. The old kubeadm accepts it only if it leaves out the cluster's name server. That and the database stay on their newer versions. We tried it minutes after the upgrade, and nothing in the cluster used anything that only 1.36 knows. Rehearse it on a copy before you count on it.
- **Second cluster:** built on 1.36.4 beside the first in 129 seconds, it gave the same 61 answers. Only the shop's name moved: there, back, and there again. The 25 seconds are the time until nobody used the cluster being left any more. It needs twice the machines for a while.

**What is and is not possible**

- The machines go back first, one at a time. A machine must never run a newer version than the control plane.
- The backup is a copy of the cluster's database, not of the shop's data. In our test a new setting and a third copy of a program were gone afterwards. The orders stayed, because they are on a disk.
- After the backup is put back, the cluster remembers programs that no longer run. It stops the running ones and starts the old ones, all at once. That is why the shop was away. In one run, two of 61 answers were still wrong about a minute later.
- **On AWS this looks different.** Customers cannot reach the database of an EKS cluster, so they cannot put back such a backup. Since July 2026 AWS offers its own way back: one version, within 7 days of the upgrade, machines first. Its documentation says that the cluster's contents stay. We have not tested it.
- A second cluster is the cleanest way back for the cluster, but not for data. Anything that customers write has to live outside both clusters, or be copied.

## Run it again

Needs Docker, kind, kubectl, helm, jq and Python 3 with PyYAML on Linux with two processors, and the folder [ingress-nginx](../ingress-nginx), which builds the shop. Use a throwaway machine.

```shell
./run.sh                                                     # upgrade, then back from the backup, 27 minutes
ENTRANCE=Cluster OUT=$PWD/results-entrance ./run.sh          # the other setting of the entrance
WAY=direct OUT=$PWD/results-direct ./run.sh                  # back without the backup
OUT=$PWD/results-second ./second.sh                          # a second cluster beside the first, 14 minutes
python3 ready-check.py v1.36.4 result.tsv folder-with-files  # only the check, on the cluster that kubectl points to
```

These are separate trials. Remove the clusters after each one, with `kind delete cluster --name shop` and `kind delete cluster --name next`. `run.sh` empties the folder in `OUT` first, so never point it at a folder with other files.

## What went wrong

- Our first correction deleted an address range to write it anew. Kubernetes waits until no program uses an address from it, so the run hung until we stopped it after 41 minutes. In a later run the order program had such an address (`history/direct-first-attempt/extra_range.txt`).
- The second run stopped after the control plane. It restarts once more when its machine gets the new version, and refused our script for a moment. The scripts now wait for five good answers in a row.
- The first run of the second cluster measured the time of the move wrongly, as 0 seconds. We corrected the script and repeated it.
- Without help, the old kubeadm stopped halfway on the direct way back: `start version '1.14.2' not supported`. It does not know the newer name server (CoreDNS). The control plane was already back, the rest was not. See `history/direct-first-attempt`. The complete run left this step out.
- On 1.36 the message for the removed volume says that it can be switched on again. That is wrong: 1.36 refuses the switch.
- In the files `proof.txt`, the line "nothing refuses" also stands below lists where something was refused. That was a mistake in our script, now corrected.
- kubeadm could not check the Linux kernel inside the test machines, so we told it to go on without this check.

## What this does not show

- One control machine, two workers, little load, no real customers.
- No cloud load balancer. Connections may break less, more or not at all there.
- Real machines are usually replaced during an upgrade. We upgraded them in place.
- The network add-on belongs to the test cluster and did not change.

## Files

- `1-problems.sh` to `6-back.sh`: the steps. `system/before` and `system/after`: the problems and their corrections.
- `ready-check.py`: the check. `results/check_before.tsv` and `results/check_after.tsv`: what it said.
- `results/summary_*.tsv`: the figures for the shop, the order program and the control plane. `results/traffic_shop.tsv`: every request.
- `results-entrance`, `results-direct`, `results-second`: the other runs.

## Versions

Kubernetes 1.35.8 and 1.36.4, kind 0.33.0, Envoy Gateway 1.10.1, MetalLB 0.16.2, cert-manager 1.20.5 and then 1.21.4, etcd 3.6.6 and then 3.6.8, containerd 2.3.4.

## Sources, read on 27 and 28 December 2026

- [Kubernetes 1.36: deprecations and removals](https://kubernetes.io/blog/2026/04/22/kubernetes-v1-36-release/) and its [list of changes](https://github.com/kubernetes/kubernetes/blob/master/CHANGELOG/CHANGELOG-1.36.md)
- [Upgrading kubeadm clusters](https://kubernetes.io/docs/tasks/administer-cluster/kubeadm/kubeadm-upgrade/) and [restoring etcd](https://kubernetes.io/docs/tasks/administer-cluster/configure-upgrade-etcd/)
- [AWS: rolling back an EKS cluster](https://docs.aws.amazon.com/eks/latest/userguide/rollback-cluster.html)
- [cert-manager: supported releases](https://cert-manager.io/docs/releases/)
