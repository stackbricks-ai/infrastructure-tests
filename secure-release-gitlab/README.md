# The same release setup on a GitLab server

`trial.sh` starts a GitLab server of our own (Community Edition, the free one), creates a private project with a developer and a maintainer, and sends three releases of a small demonstration program through the pipeline in `app/.gitlab-ci.yml`. Then it tries to get around the rules.

| Check | Result on 28 December 2026 |
|---|---|
| Release with two outdated components | Stopped at the scan, 70 weaknesses with a fix, nothing published |
| Release with both updated and a smaller image | None with a fix left. Waited until a maintainer approved it, then signed and published |
| Developer approves the release | Refused |
| Developer creates a release tag | Refused |
| Developer reads the signing key from a branch | Not visible |
| Customer checks the published files | Signature and checksums correct |
| Developer replaces a published file, default settings | **Possible.** The customer's check caught the changed file |
| The same attempt after a package protection rule | Refused. The next release still went out |
| File and checksum list both changed | The signature check caught it |

The scan covers the whole image. It counts only weaknesses that already have a fix, and stops a release when one of them is high or critical. Weaknesses without a fix do not stop it. The rules are in `app/scan-rules.yaml`.

What makes it work, and what to set in a real project:

- Release tags (`v*`) are protected, so only maintainers can create them.
- The signing key and its password are protected variables, so only jobs for protected tags can read them.
- The signing job waits for a person. Only people who may create the tag can start it.
- A package protection rule stops developers from publishing or replacing files.
- The list of known weaknesses is stored in the job image. In an earlier run each job downloaded it, and one scan took more than seven minutes instead of about one. Rebuild that image every day.

What it does not do:

- In the free edition one maintainer can create the tag and approve the same release. Requiring a second person needs [protected environments with approvals](https://docs.gitlab.com/ci/environments/deployment_approvals/), which are part of the paid plans.
- Maintainers and administrators can change all these rules.
- **All jobs share the Docker of the test machine.** A developer's job with access to the same Docker could replace the image of the signing job, and read the key at the next release. We did not test this, and we do not publish a demonstration of it. The second test below gives the signing and publishing jobs a protected runner of their own, on a machine that no other job can reach.
- The signature is not entered in a public log, so it does not prove when it was made. The customer needs our public key from a separate source.
- We measured machine time, not hours of work.

Run it with `./trial.sh`. It needs a throwaway Linux machine with Docker, Node.js and Cosign, 8 GB of memory and about 30 GB of free disk. It uses port 80 and adds one line to `/etc/hosts`. All passwords and tokens are made at the start and disappear with the machine. The numbers are in `results`.

**Correction, 30 December 2026.** The row "Developer reads the signing key from a branch" was not proven by the run of 28 December. GitLab writes the time in front of every line of a job's output, and our check looked for the answer at the start of the line. It would have reported "not visible" in any case. `trial.sh` now removes the time first and passes only when it finds both answers. We have not run `trial.sh` again. The second test below asks the same question with the corrected check, and both values were empty.

## A runner of its own for signing and publishing

`runner-trial.sh` uses two machines. The first has GitLab and the ordinary runner, whose jobs use that machine's Docker, as before. The second has only a runner for the jobs `sign` and `publish`. That runner is set as protected and takes only jobs with the tag `signing`. Its jobs get no Docker socket. The script runs from a third machine, so the first machine holds no access to the second.

It shows what the setup itself proves. It does not try to take the key.

| Check | Result on 30 December 2026 |
|---|---|
| Where the jobs of a release ran | `build` and `check` on the ordinary runner, `sign` and `publish` on the signing runner. Same for the next release |
| A developer's branch asks for the signing runner | Never picked up. In 5 minutes the signing runner asked GitLab for work 101 times and was given nothing. The job stayed in the queue |
| A developer's branch looks for the key on the ordinary runner | The job ran, and both variables were empty. It prints only "set" or "empty" |
| Developer starts the signing job, or creates a release tag | Refused, as before |
| Containers on the second machine during the whole run | Only for the four signing and publishing jobs. None of those jobs had a container on the first machine |
| Customer checks both releases | Signature and checksums correct. A changed file is caught |

What to set in a real project:

- Create the signing runner with "protected" on, a tag, and "run untagged jobs" off. Put that tag on the signing and publishing jobs only.
- Keep it on its own machine. Do not give its jobs the Docker socket. They only need Cosign and curl.
- Keep the key as a protected variable, as before. The runner decides where the job runs, the variable decides who gets the key. They are two separate rules, and the test checks each one.

What this does not show:

- **That the theft fails.** We did not attack the old setup or the new one. The table shows where GitLab sent the jobs and what a branch job received, nothing more.
- "Never" means 5 minutes of watching, 101 requests for work and [GitLab's own rule](https://docs.gitlab.com/ci/runners/configure_runners/#prevent-runners-from-revealing-sensitive-information). The job would wait until someone cancels it.
- A job on a protected branch or tag can use the signing runner and the key. Here only maintainers can push to `main`, merge into it or create a release tag. So a change to `.gitlab-ci.yml` that a maintainer merges without reading it is still a way in. Review of that file stays necessary.
- Maintainers and administrators can change the runner's settings, and GitLab itself holds the key. Whoever controls the GitLab server controls the release.
- Both machines were virtual machines on one small computer, in the same network, with no firewall between them. The second one had only SSH open. A real setup also needs a network rule, and its own updates and monitoring.
- The job image on the second machine was copied there by the script. In production it needs its own trusted source and a daily rebuild.
- We measured machine time, not hours of work. The first run of this script had two faults in our own checks (it read the job output and the runner's last contact wrongly). The table is from the second, complete run. The security results were the same in both.

Machine time: GitLab was ready after 117 seconds with its image already on the disk (161 seconds with the download), and the checks took 439 seconds, 300 of them waiting. One release takes about 30 seconds of job time. The signing runner used about 100 MB of memory.

Run it with `SERVER=user@first SIGNER=user@second ./runner-trial.sh` from a third machine with Git, jq, curl and Cosign. Both test machines need Docker, and the first one 8 GB of memory. Use throwaway machines. The numbers are in `results/runner`.
