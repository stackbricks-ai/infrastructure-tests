# The same release setup on a GitLab server

`trial.sh` starts a GitLab server of our own (Community Edition, the free one), creates a private project with a developer and a maintainer, and sends three releases of a small demonstration program through the pipeline in `app/.gitlab-ci.yml`. Then it tries to get around the rules.

| Check | Result on 28 December 2026 |
|---|---|
| Release with two outdated components | Stopped at the scan, 70 findings, nothing published |
| Release with both updated and a smaller image | No findings. Waited until a maintainer approved it, then signed and published |
| Developer approves the release | Refused |
| Developer creates a release tag | Refused |
| Developer reads the signing key from a branch | Not visible |
| Customer checks the published files | Signature and checksums correct |
| Developer replaces a published file, default settings | **Possible.** The customer's check caught the changed file |
| The same attempt after a package protection rule | Refused. The next release still went out |
| File and checksum list both changed | The signature check caught it |

What makes it work, and what to set in a real project:

- Release tags (`v*`) are protected, so only maintainers can create them.
- The signing key and its password are protected variables, so only jobs for protected tags can read them.
- The signing job waits for a person. Only people who may create the tag can start it.
- A package protection rule stops developers from publishing or replacing files.
- The list of known weaknesses is stored in the job image. When each job downloaded it, one scan took more than seven minutes instead of about one. Rebuild that image every day.

What it does not do:

- In the free edition one maintainer can create the tag and approve the same release. Requiring a second person needs [protected environments with approvals](https://docs.gitlab.com/ci/environments/deployment_approvals/), which are part of the paid plans.
- Maintainers and administrators can change all these rules.
- The jobs use the Docker of the test machine. In production, give the signing job a runner of its own.
- We measured machine time, not hours of work.

Needs a throwaway Linux machine with Docker, Node.js and Cosign, 8 GB of memory and about 30 GB of free disk. It uses port 80 and adds one line to `/etc/hosts`. All passwords and tokens are made at the start and disappear with the machine. The numbers are in `results`.
