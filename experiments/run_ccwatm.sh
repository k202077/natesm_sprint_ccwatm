#!/bin/bash

# SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)
#
# SPDX-License-Identifier: BSD-3-Clause

# Start C-CWatM as an MPMD process of a coupled ICON run (called from the ICON run script, in
# ICON's run directory).
# Usage: run_ccwatm.sh SETTINGS_TEMPLATE IRRIGATION_MODE START END [OUTPUT_DIR]
#   IRRIGATION_MODE: no_irri | send_irri | send_irri_frac (C-CWatM's coupl_irri)
#   START, END: ICON's run period (ISO dates, END exclusive), C-CWatM runs the same days
#   OUTPUT_DIR: C-CWatM output (default ./ccwatm_out)
# Writes ./ccwatm_settings.ini (YAC configuration ./coupling.yaml, the same file ICON reads) and
# runs C-CWatM with the sprint venv and ICON's YAC Python bindings.
set -euo pipefail
template=$1
irrigation=$2
start=$3
end=$4
SPRINT_ROOT=${SPRINT_ROOT:-/work/k20200/k202077/natesm_sprint_ccwatm}
# shellcheck disable=SC1091
source "${SPRINT_ROOT}/setup/env.sh" > /dev/null

bundled=$(sed -n 's/^BUNDLED_PYTHONPATH = //p' "${ICON_BUILD}/run/SETUP.config" | sed "s|\${abs_top_builddir}|${ICON_BUILD}|g")
export PYTHONPATH="${bundled}:${CCWATM_ROOT}"

step_start=$(date -u -d "${start%%T*}" +%d/%m/%Y)
step_end=$(date -u -d "${end%%T*} - 1 day" +%d/%m/%Y)

run_dir=$(pwd)
out_dir=${5:-${run_dir}/ccwatm_out}
mkdir -p "${out_dir}"
sed -e "s|^PathOut = .*|PathOut = ${out_dir}|" \
    -e "s|^coupling_config = .*|coupling_config = ${run_dir}/coupling.yaml|" \
    -e "s|^coupl_irri = .*|coupl_irri = ${irrigation}|" \
    -e "s|^StepStart = .*|StepStart = ${step_start}|" \
    -e "s|^StepEnd = .*|StepEnd = ${step_end}|" \
    "${template}" > "${run_dir}/ccwatm_settings.ini"
cp "${run_dir}/ccwatm_settings.ini" "${out_dir}/"

echo "run_ccwatm.sh: ${step_start} - ${step_end}, coupl_irri = ${irrigation}"
exec python3 "${CCWATM_ROOT}/run_cwatm.py" "${run_dir}/ccwatm_settings.ini" -l
