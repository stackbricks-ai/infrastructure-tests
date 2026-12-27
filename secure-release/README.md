# A release with a component list, a scan and a signature

`trial.sh` builds a small demonstration program three times: with two outdated components, with both updated, and with a smaller base image. Each build gets a component list and a scan, and rules in `scan-rules.yaml` decide whether the release may go out. The last one is signed and then checked, also after one byte is changed.

Needs Docker, Syft, Grype and Cosign. The counts are in `results/summary.tsv`.

We removed the package authors' email addresses from the two component lists in `results`. Nothing else in them was changed.
