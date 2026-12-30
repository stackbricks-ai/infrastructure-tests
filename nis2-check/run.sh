#!/bin/bash
cd "$(dirname "$0")"
# The corrections also rewrite the lists in company/, so a second run would not start from the same company.
if command -v lxc >/dev/null && lxc info shop >/dev/null 2>&1; then echo "This machine already ran the test. Use a new machine and a fresh copy of this folder."; exit 1; fi
mkdir -p results; : > results/summary.txt; exec > >(tee results/log.txt) 2>&1; . ./lib.sh
say build; ./1_build.sh; say "check before"; ./2_check.sh before; say corrections; ./3_correct.sh; sleep 70; say tests; ./4_tests.sh; sleep 70; say "check after"; ./2_check.sh after; say end; cat results/summary.txt; rm -rf results/company_after; cp -r company results/company_after; lxc version
