# Cloud cost and resilience check on a demonstration cluster

`run.sh` creates a local Kubernetes cluster with five workers, starts a small shop with built-in gaps, and measures it under light traffic. It then drains a server, stops another without warning, corrects the setup, removes two servers and repeats every test.

Needs Docker, kind, kubectl and Python 3 with PyYAML, and takes about 50 minutes. `prices.sh` reads the public AWS price list for Frankfurt.

- `results/tests.tsv`: failed requests in each test
- `results/before_usage.tsv` and `results/after_usage.tsv`: reserved and used processors
- `results/prices.tsv`: prices used in the report

Corrected in the second half: two copies of the front page with health checks, reservations from measured use, unused disks and a load balancer removed, fixed versions for two images. Not corrected: the database has no backup and runs as a single copy, and its password is in the manifest.
