#!/bin/bash

# SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)
#
# SPDX-License-Identifier: BSD-3-Clause

#SBATCH --job-name=ccwatm-nocoupl
#SBATCH --account=k20200
#SBATCH --partition=shared
#SBATCH --ntasks=1
#SBATCH --mem=16G
#SBATCH --time=00:30:00
#SBATCH --output=ccwatm_nocoupl.%j.log
#
# Test 1: standalone C-CWatM (coupl_flag = no_coupl) with the repository's example settings
# (catchment in eastern Spain, 1-5 July 2000), run with a reference code checkout and with the
# coupling branch; the outputs must be identical.
# Usage: sbatch tests/nocoupl_regression.sbatch REFERENCE_CODE_DIR [TEST_CODE_DIR]
set -euo pipefail
SPRINT_ROOT=${SPRINT_ROOT:-/work/k20200/k202077/natesm_sprint_ccwatm}
# shellcheck disable=SC1091
source "${SPRINT_ROOT}/setup/env.sh"

ref_code=$1
test_code=${2:-${CCWATM_ROOT}}
out=/scratch/${USER:0:1}/${USER}/ccwatm_tests/nocoupl

for variant in reference test; do
  code=$([ "${variant}" = reference ] && echo "${ref_code}" || echo "${test_code}")
  rm -rf "${out:?}/${variant}"
  mkdir -p "${out}/${variant}"
  sed "s|^PathOut = .*|PathOut = ${out}/${variant}|" \
    "${code}/settings_CCWatM_5min_example.ini" > "${out}/${variant}/settings.ini"
  echo "=== ${variant}: ${code} ($(git -C "${code}" rev-parse --short HEAD))"
  (cd "${code}" && time python3 run_cwatm.py "${out}/${variant}/settings.ini" -l)
done

python3 "${SPRINT_ROOT}/tests/compare_ccwatm_outputs.py" "${out}/reference" "${out}/test"
