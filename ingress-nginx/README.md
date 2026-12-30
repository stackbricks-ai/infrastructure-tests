# Replacing Ingress NGINX while requests keep coming

A demonstration shop and its test copy move from Ingress NGINX to Envoy Gateway on Kubernetes 1.35.8. The shop moves, goes back once and moves again. Ingress NGINX ended in March 2026 and gets no more security fixes.

This ran on our own small test cluster, on one GitHub machine with two processors. It was not a cloud account, and the times are machine times.

| Part, for the shop | Requests | Failed | Until the last request on the gateway being left |
|---|---|---|---|
| Before the move | 602 | 0 | |
| Old connections limited to 10 requests | 602 | 0 | |
| Test copy moves | 1,408 | 0 | 30 s (test copy) |
| Shop moves | 2,004 | 0 | 50 s |
| Shop goes back | 2,248 | 0 | 51 s |
| Shop moves again | 1,548 | 0 | 27 s |
| Old gateway removed | 1,380 | 0 | |

No request failed, but not everything went well:

- **19 of 30 customers lost their cart at the move.** This shop keeps carts in the memory of one copy, and the new gateway sent them to another copy.
- **The official converter opened the admin page to everybody.** We applied the output of ingress2gateway 1.2.0 without corrections, on the test copy only. 34 of 61 answers changed. It warns that it cannot convert the sign-in, but creates the open route anyway.
- **Our own first version changed 21 of 61 answers.** Live connections (WebSocket) were refused, HTTP/2 was off, the admin password was passed on to the shop, and four headers were missing. All corrected before the move.
- **Passwords have to be set again.** The new gateway reads only SHA-1 password files, not the usual MD5 and bcrypt ones.
- 18 of 63 answers still differ. Each one has its reason in `accepted.tsv`, and the move only starts if every difference is on that list.

## Files

- `1-before.sh` to `4-remove.sh`: the steps. `old/` and `new/` hold the settings before and after.
- `check.py` asks 63 questions about redirects, rewrites, size limits, timeouts, certificate, sign-in, sticky sessions and headers. `compare.py` shows what changed.
- `results/summary_shop.tsv` and `results/traffic_shop.tsv`: the figures above and every request.
- `results/converter`: output, warnings and answers of the official converter.
- `history`: the differences of our first version, and an earlier complete run. It had no failed requests either.

## Run it

Needs Docker, kind, kubectl, helm, jq and Python 3 on Linux. Use a throwaway machine.

```shell
./run.sh     # the whole trial, 18 minutes
./ready.sh   # only a cluster with the move already done
```

Each command needs a machine without the cluster of an earlier run. Remove it with `kind delete cluster --name shop`. `run.sh` empties the `results` folder first.

The test [kubernetes-upgrade](../kubernetes-upgrade) starts from this cluster.

## What this does not show

- About 20 requests a second from one machine. No heavy load. A request counts as failed if it gets no answer or an unexpected one.
- Addresses were remembered for 30 seconds. Real providers can keep them longer, so leave the old gateway running for a day or two.
- No certificates that renew themselves, no sign-in through another service, no address filters and no custom NGINX snippets.
- Sticky sessions use a field that is still in the experimental part of Gateway API.
