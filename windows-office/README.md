# A small Windows office, built from code, checked and restored

`build.sh` builds an invented office on a Proxmox host: a domain controller and a file server, both Windows Server 2025 Standard without a desktop. Nobody types anything during the installation. Then it creates six invented people, three groups and three shared folders with 600 invented files. `nis2.sh` runs our NIS2 check for Windows on both servers. `restore.sh` copies both machines, deletes them, brings them back and checks that everything is as before.

| Step | Result on 31 December 2026 |
|---|---|
| Both servers installed and answering | 211 seconds |
| Domain ready | 410 seconds |
| File server joined, folders and files in place, all checks done | 575 seconds for the whole build |
| People reach only their own folders | Passed. A sign-in over the network with each person's own password: two allowed, two refused |
| NIS2 check, 16 controls | 12 seconds on the domain controller, 13 on the file server |
| Copy of both running servers | 52 seconds, 13 GB |
| Both servers deleted, written back, office usable again | 108 seconds, with all checks passed and all 601 files identical |

What the NIS2 check found on a fresh installation (`results/nis2-DC01.tsv`, `results/nis2-FS01.tsv`): 2 or 3 controls in place, 3 partly, 7 or 8 missing, 3 to ask by hand. Missing by default: two security updates were waiting, the logs go nowhere else, there is no backup, and PowerShell remoting is open with no second step. The account of a person who left on 30 November was still open.

What we learned:

- **Start the domain controller first after a restore.** In our first attempt both servers started together. The file server came up before the domain was ready, and for more than ten minutes it reported that its link to the domain was broken. People could still open their folders, and one command (`nltest /sc_verify`) repaired it. `restore.sh` now starts the domain controller, waits for the domain and then starts the file server. That is the run in the table.
- **Our NIS2 check was written for one server, and a domain showed its gaps.** On the domain controller it could not read the administrators group, so that control became "by hand", as it should. It also counted the controller's own machine account as an account without a person. On the file server it read only local accounts, so it did not see the person who had left. We added a part for domain accounts later the same day. See the last section.
- **The domain controller notices that it was restored.** After the restore its log showed that it had detected the copy and protected itself (events 2170, 1109 and 2208). With one domain controller that is all. With two, a restore of one needs more care, and we did not test that.
- **The copy is of the whole machine.** It was taken while both servers ran, with the guest agent asking Windows to bring its files to a safe state first.

What this does not show:

- A real office. Six invented people, 120 MB of random files, no email, no printers, no line-of-business program, no laptops joined to the domain.
- A restore somewhere else. The copy stayed on the same disk of the same computer, which protects against a mistake and not against a fire, a theft or a broken disk.
- A restore of one folder or one deleted person. We restored everything or nothing.
- An office without Proxmox. On bare machines or on Hyper-V the copy and the restore work differently, and will take longer.
- Two domain controllers, or a restore of only one of the two servers.
- The corrections. We ran the NIS2 check and fixed nothing that it found.
- Hours of work. All times are machine time on one small computer with a fast disk: 2 processor cores and 4 GB of memory for each server.

Two earlier builds are not in the table: the very first, done by hand to try the answer file, and one where a fault in our script created only one of the six people.

Run it from a machine that reaches a Proxmox 9 host as `ssh lenovo`, with `winserver2025-eval.iso` and `virtio-win.iso` in the host's ISO folder: `./build.sh`, then `./nis2.sh`, then `./restore.sh`. It uses machine numbers 210 and 211 and about 8 GB of memory. All passwords are made at the start, kept in the folder `work` and never published. The Windows is Microsoft's evaluation version: free for 180 days, for testing only and never for live use. Delete the machines when you are done. In the published results the addresses of our lab network are replaced by words.

## The part for domain accounts, added on 31 December 2026

`../nis2-check/windows/check-windows.ps1` now also reads the accounts of the domain when the server is joined to one. It reads only. It counts the accounts of people, not of computers, and it follows the administrator groups of the domain through groups inside groups. We built the office again and ran `nis2.sh`, with seven pass marks written into the script before the first run. All seven passed at the first run (`results/domain-accounts/nis2-domain.tsv`).

| Pass mark | Result |
|---|---|
| The person who left on 30 November is named as an open account, on both servers | Passed. Before, the file server did not see this account |
| The domain controller's own machine account is not named as an account without a person | Passed |
| On the domain controller the administrators are read | Passed. Before, this control was "by hand" |
| Planted: an account that belongs to nobody and needs no password | Named on both servers |
| Planted: a person put straight into Domain Admins | Named on both servers as an everyday account with administrator rights |
| Planted: a person in a group that is inside Domain Admins | Named on both servers |
| The check is started under a local account that cannot read the domain | The three account controls say "NOT READ" and become "by hand". None looks clean |

The check took 10 to 14 seconds on each server. On the fresh office the domain controller now has 4 controls in place, 2 partly, 8 missing and 2 to ask by hand.

What this part does not show:

- The line about accounts with no sign-in for 90 days was not tried. Every account in the office was minutes old.
- The check ran as the system account of each server. A run under a domain account of an administrator, which is how a real visit goes, was not tried.
- One domain with one domain controller. Several domains, trusts between domains and read-only domain controllers were not tried.
- A server outside a domain. The changed check was not run again on a server that is joined to no domain.
- When the domain cannot be read, the line still ends with "none" for the domain accounts. The words "NOT READ" at the start of the line are what counts.
- After the run we changed `nis2.sh` in two small ways and did not run it again: it now writes to `results/domain-accounts`, and it replaces our lab addresses by words itself. The files `results/nis2-*.tsv` of the morning stay as they were, from the check before this part.
