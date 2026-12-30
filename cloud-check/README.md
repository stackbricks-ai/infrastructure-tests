# Cloud cost and resilience check on a demonstration cluster

`run.sh` creates a local Kubernetes cluster with five workers, starts a small shop with built-in gaps, and measures it under light traffic. It then drains a server, stops another without warning, corrects the setup, removes two servers and repeats every test.

Needs Docker, kind, kubectl and Python 3 with PyYAML, and takes about 50 minutes. `prices.sh` reads the public AWS price list for Frankfurt.

| Failed requests | Five servers, before | Three servers, after |
|---|---|---|
| Ten minutes of light traffic | 0 of 6,000 | 0 of 6,000 |
| A server is emptied for maintenance | 41 of 1,200 | 0 of 1,200 |
| A server stops without warning | 3,522 of 5,400, no answer for 352 s | 392 of 3,000, most of them in the first 50 s, the last after 121 s |
| Processors reserved | 6.8 | 0.9 |

The last test ran for nine minutes before and five minutes after, so compare the seconds and not the shares.

What this does not show:

- All servers are containers on one machine and share its processors. The test shows where programs run and what fails, not how fast they are.
- Ten requests a second for ten minutes is far too little to size a real system. Use at least two weeks, with the busiest day.
- We used twice the highest value we measured as the reservation. That is a rule of thumb.
- The test requests do not use the database. It still runs as a single copy, so losing its server would interrupt the shop's background work.

Run it with `./run.sh`. Before a second run, remove the cluster with `kind delete cluster --name shop`.

- `results/tests.tsv`: failed requests in each test
- `results/before_usage.tsv` and `results/after_usage.tsv`: reserved and used processors
- `results/prices.tsv`: prices of the day. The report uses the normal hourly price of 0.12075 dollars for an m7i.large. The other lines for it are reservations for one or three years

Corrected in the second half: two copies of the front page with health checks, reservations from measured use, unused disks and a load balancer removed, fixed versions for two images. Not corrected: the database has no backup and runs as a single copy, and its password is in the manifest.
