# NIS2 technical check

Two servers and an office computer, built with gaps on purpose. A script checks 16 technical controls from DNSC Order 1/2026 (Romania), the gaps are fixed, and the script runs again.

- Before: one control in place, five partly, ten missing.
- After: 14 in place, two partly. The data is copied every hour, not almost continuously, and there is no continuity plan.

This is not the official audit, which only auditors certified by DNSC can do. Which controls apply to a company depends on its risk level.

## Files

- `1_build.sh` builds the servers with their gaps.
- `2_check.sh` checks the controls and writes one line of evidence for each. It changes no settings. It refreshes the list of updates and tries one sign-in with an employee's key.
- `3_correct.sh` and `3b_logs.sh` make the corrections.
- `4_tests.sh` tests them: sign-in, networks, alert and restore.
- `results` holds our run of 27 December 2026.

## Run it

Use a throwaway Ubuntu machine with internet access. `run.sh` installs LXD, stops Docker and changes the machine's firewall rules, so never run it on a machine that you need. It takes about 20 minutes. Run it once per machine, from a fresh copy of this folder, because the corrections also rewrite the lists in `company`.

```shell
./run.sh
```

## Windows, AWS, Azure and Microsoft 365

`windows/check-windows.ps1` checks one Windows server. We ran it on a temporary Windows Server 2025 machine, before and after fixes, and compared 1,326 settings to show that the check changes none of them. `windows/trial.ps1` builds the gaps, so never run it on a machine that you need. On a server that is joined to a domain the check also reads the accounts of the domain: people who left, accounts that belong to nobody, and everyday accounts in the administrator groups, also through groups inside groups. We tried that part on 31 December 2026 in an invented office with a domain controller and a file server. See `../windows-office`.

`aws/check-aws.py` checks one AWS account with read-only calls. We ran it against [moto](https://github.com/getmoto/moto), a simulated account. The two Systems Manager calls are not supported there, so those answers are untested.

`azure/check-azure.py` checks one Azure subscription and `m365/check-m365.ps1` one Microsoft 365 organisation, both with read-only calls. We ran them on simulated answers built with Microsoft's own Python libraries, which also hold every address and field that the scripts use. Neither has run on a real account yet.

A reading that fails is named in the result and its control becomes `by_hand`. It never looks clean.
