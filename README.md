# Infrastructure tests by StackBricks

Twelve tests that we ran on our own demonstration systems from 27 to 31 December 2026. You can read the scripts, check the measurements and run them yourself.
No client systems and no client data. We built the gaps in on purpose, and the passwords in the scripts exist only here.

| Test | What it shows | Report |
|---|---|---|
| [restore-test](restore-test) | A shop is deleted and restored from its backups. 960 orders are lost, because the database was copied once a night. | [stackbricks.com/recovery](https://stackbricks.com/recovery/) |
| [cloud-check](cloud-check) | The same shop on five servers and then on three, with its outages measured before and after the corrections. | [stackbricks.com/cloud-check](https://stackbricks.com/cloud-check/) |
| [platform](platform) | A platform is deleted and rebuilt from code in 66 seconds, with the same data. A broken release stops by itself. | [stackbricks.com/platform](https://stackbricks.com/platform/) |
| [nis2-check](nis2-check) | Sixteen controls from the Romanian NIS2 rules, checked on two servers before and after the fixes: one in place, then 14. | [stackbricks.com/nis2-example](https://stackbricks.com/nis2-example/) |
| [secure-release](secure-release) | A software release gets a component list, a scan and a signature. Known weaknesses with a fix go from 65 to none. | [stackbricks.com/secure-releases](https://stackbricks.com/secure-releases/) |
| [secure-release-gitlab](secure-release-gitlab) | The same setup on a GitLab server. A developer cannot approve a release or read the signing key, but can replace a published file until one more rule is set. A second test gives signing its own protected runner on a second machine. | [in its folder](secure-release-gitlab#readme) |
| [device-release](device-release) | The software of a small device gets a component list, a scan and a signature. An update cuts the weaknesses to look at from 1,349 to 353, and the list misses the C library. | [in its folder](device-release#readme) |
| [ingress-nginx](ingress-nginx) | A shop moves from Ingress NGINX to a new gateway, goes back and moves again. None of 9,792 requests fails, but 19 of 30 customers lose their cart. | [in its folder](ingress-nginx#readme) |
| [kubernetes-upgrade](kubernetes-upgrade) | A cluster goes from Kubernetes 1.35 to 1.36 and back in three ways. 34 of 9,202 requests fail during the main upgrade, and none with another setting. | [in its folder](kubernetes-upgrade#readme) |
| [private-ai](private-ai) | An assistant answers from company documents on one machine. No leak in 20 attempts, done three times, and nothing sent outside in an hour. 56 of 60 known questions are right. | [in its folder](private-ai#readme) |
| [ai-gateway](ai-gateway) | One internal address for AI models, with a key, a spending limit and a log for each of three teams. Four of five pass marks are met. The fifth fails on one connection from the test machine's own system, and the gateway needs a network rule to stay inside. | [in its folder](ai-gateway#readme) |
| [windows-office](windows-office) | A Windows domain controller and a file server are built from code in under 10 minutes, checked against 16 NIS2 controls in 13 seconds each, deleted and restored in 108 seconds. The first restore showed why the domain controller must start first. | [in its folder](windows-office#readme) |

The numbers in the reports come from the `results` folder of each test. Your own numbers will differ with the machine and the date.

STACKBRICKS S.R.L., Bucharest. Questions: liviu@stackbricks.com
