#!/bin/bash
cd "$(dirname "$0")"; mkdir -p results; : > results/summary.txt; exec > >(tee results/log.txt) 2>&1; . ./lib.sh
say build; ./1_build.sh; say "check before"; ./2_check.sh before; say corrections; ./3_correct.sh; sleep 70; say tests; ./4_tests.sh; sleep 70; say "check after"; ./2_check.sh after; say end; cat results/summary.txt; rm -rf results/company_after; cp -r company results/company_after; lxc version
