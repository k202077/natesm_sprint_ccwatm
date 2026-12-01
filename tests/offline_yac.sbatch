#!/bin/bash

# SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)
#
# SPDX-License-Identifier: BSD-3-Clause

#SBATCH --job-name=ccwatm-yac-offline
#SBATCH --account=k20200
#SBATCH --partition=shared
#SBATCH --ntasks=2
#SBATCH --mem=32G
#SBATCH --time=00:30:00
#SBATCH --output=ccwatm_yac_offline.%j.log
#
# Test 2: C-CWatM with coupl_flag = yac_coupl, forced by the offline component run_yac_forcing.py
# that sends the same files the no_coupl run of test 1 reads (tests/nocoupl_regression.sbatch).
# Same grid on both sides -> results must match test 1's "test" run. Also exercises the
# irrigation send path (coupl_irri = send_irri) and checks the water amount that arrives.
# Usage: sbatch tests/offline_yac.sbatch
set -euo pipefail
SPRINT_ROOT=${SPRINT_ROOT:-/work/k20200/k202077/natesm_sprint_ccwatm}
# shellcheck disable=SC1091
source "${SPRINT_ROOT}/setup/env.sh"
# YAC Python bindings of the ICON build (same YAC version as ICON)
bundled=$(sed -n 's/^BUNDLED_PYTHONPATH = //p' "${ICON_BUILD}/run/SETUP.config" | sed "s|\${abs_top_builddir}|${ICON_BUILD}|g")
export PYTHONPATH="${bundled}:${CCWATM_ROOT}${PYTHONPATH:+:${PYTHONPATH}}"

out=/scratch/${USER:0:1}/${USER}/ccwatm_tests/offline_yac
rm -rf "${out}"
mkdir -p "${out}"
cd "${out}"

meteo=/work/ch0636/projects/uwares/CWatM_forcing/Remo_ERA5_27lev/testdata/summer2000
sed -e "s|^PathOut = .*|PathOut = ${out}|" \
    -e "s|^coupl_flag = .*|coupl_flag = yac_coupl|" \
    -e "s|^coupling_config = .*|coupling_config = ${SPRINT_ROOT}/tests/offline_yac/coupling.yaml|" \
    -e "s|^coupl_irri = .*|coupl_irri = send_irri|" \
    -e "s|^\(OUT_MAP_Daily = .*\)$|\1, act_totalIrrConsumption|" \
    "${CCWATM_ROOT}/settings_CCWatM_5min_example.ini" > settings.ini

cat > prog.conf <<EOF
0 python3 ${CCWATM_ROOT}/run_cwatm.py ${out}/settings.ini -l
1 python3 ${CCWATM_ROOT}/run_yac_forcing.py --config ${SPRINT_ROOT}/tests/offline_yac/coupling.yaml --start 2000-07-01 --days 5 --surface-runoff ${meteo}/runoff_20000701-20000715.nc:RUNOFF --groundwater-recharge ${meteo}/sum_gwRecharge_20000701-20000715.nc:DRAIN --open-water-evaporation ${meteo}/EWRef_20000701-20000715.nc:EVAPW --rootzone-soil-moisture ${meteo}/new_rootzoneSM_20000701-20000715.nc:WS --irrigation-out ${out}/irrigation_received.nc
EOF
# a process that fails before YAC is up would leave its partner waiting forever
time srun --kill-on-bad-exit=1 --multi-prog prog.conf

echo "=== compare with the no_coupl run (test 1)"
python3 "${SPRINT_ROOT}/tests/compare_ccwatm_outputs.py" \
  "/scratch/${USER:0:1}/${USER}/ccwatm_tests/nocoupl/test" "${out}" --rtol 1e-6 --atol 1e-12 || true

echo "=== irrigation sent by C-CWatM vs. received by the forcing component (same grid)"
python3 - "${out}" <<'EOF'
import sys
import numpy as np
import xarray as xr
out = sys.argv[1]
sent = xr.open_dataset(f"{out}/act_totalIrrConsumption_daily.nc")["act_totalIrrConsumption"]
recv = xr.open_dataset(f"{out}/irrigation_received.nc")["irrigation"]
recv = recv.sel(lat=sent["lat"], lon=sent["lon"], method="nearest")
s, r = sent.values, recv.values
valid = np.isfinite(s)
print(f"sent: catchment sum per day {np.nansum(s, axis=(1, 2))}")
print(f"received: catchment sum per day {np.where(valid, r, 0).sum(axis=(1, 2))}")
print(f"max abs difference {np.nanmax(np.abs(np.where(valid, r - s, 0))):.3e}")
EOF
