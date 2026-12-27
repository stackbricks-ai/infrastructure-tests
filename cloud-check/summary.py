"""Failed requests, time with failures and longest full outage in a probe file."""
import sys
r = [(float(a), b == "1", float(c)) for a, b, c in (l.split() for l in open(sys.argv[1]))]; r.sort()
bad = [t for t, ok, _ in r if not ok]; good = sorted(c for _, ok, c in r if ok)
longest = 0; first = None
for t, ok, _ in r:
    if ok: first = None
    else: first = first or t; longest = max(longest, t - first + 0.1)
span = bad[-1] - bad[0] + 0.1 if bad else 0
print(f"{sys.argv[2]}\trequests={len(r)}\tfailed={len(bad)}\tfailing_period_s={span:.0f}\tlongest_full_outage_s={longest:.0f}\tmedian_ms={good[len(good)//2]*1000:.0f}\tp99_ms={good[int(len(good)*.99)]*1000:.0f}")
