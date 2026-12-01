#!/bin/bash

# SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)
#
# SPDX-License-Identifier: BSD-3-Clause

#SBATCH --job-name=icon-ccwatm-build
#SBATCH --account=k20200
#SBATCH --partition=compute
#SBATCH --nodes=1
#SBATCH --ntasks-per-node=128
#SBATCH --exclusive
#SBATCH --time=02:00:00
#SBATCH --output=build_icon.%j.log
#
# Configure + build ICON for the C-CWatM coupling in ${ICON_BUILD} (out of source, no ICON source
# changes). Differences to config/dkrz/levante.gcc defaults:
#  * PYTHON = the sprint venv (Python 3.11 with cython/numpy/mpi4py, see make_venv.sh)
#  * --enable-bundled-python=mtime,yac,comin : YAC Python bindings (same YAC as ICON) and the
#    ComIn python_adapter (used by the C-CWatM ComIn plugin)
#  * yac_* exported from the icon binary (ld 2.30 has no --export-dynamic-symbol, so a dynamic
#    list is used): YAC is linked statically, and the YAC Python module loaded by the plugin must
#    resolve to ICON's copy so that YAC ids are shared (ComIn design document, section "YAC").
# The three changes are applied to a copy of the wrapper (written into the build directory):
# passing LDFLAGS a second time on the wrapper's command line breaks the flags ICON's configure
# hands to the bundled CMake projects (they end up empty).
# Submit from anywhere: sbatch setup/build_icon.sbatch
set -euo pipefail

SPRINT_ROOT=${SPRINT_ROOT:-/work/k20200/k202077/natesm_sprint_ccwatm}
# shellcheck disable=SC1091
source "${SPRINT_ROOT}/setup/env.sh"

mkdir -p "${ICON_BUILD}"
cd "${ICON_BUILD}"

wrapper="${ICON_BUILD}/levante.gcc.ccwatm"
sed -e "s|^icon_dir=.*|icon_dir='${ICON_ROOT}'|" \
    -e "s|^\(LDFLAGS=\".*\)\"\$|\1 -Wl,--dynamic-list=${SPRINT_ROOT}/setup/yac_dynamic_list.txt\"|" \
    -e "s|--enable-bundled-python=mtime |--enable-bundled-python=mtime,yac,comin |" \
    -e "s|^PYTHON=.*|PYTHON='${VENV}/bin/python3'|" \
    "${ICON_ROOT}/config/dkrz/levante.gcc" > "${wrapper}"
chmod +x "${wrapper}"
for pattern in "^icon_dir='" "dynamic-list=" "bundled-python=mtime,yac,comin" "^PYTHON='${VENV}"; do
  grep -q -- "${pattern}" "${wrapper}" || { echo "wrapper patch failed: ${pattern}"; exit 1; }
done

echo "configure in ${ICON_BUILD} at $(date)"
"${wrapper}" > configure.out 2>&1
echo "CONFIGURE_OK $(date)"
make -j 64 > make.out 2>&1
echo "MAKE_OK $(date)"
ls -l bin/icon
# YAC Python bindings for use inside ICON (ComIn plugin), sharing ICON's YAC
"${SPRINT_ROOT}/setup/build_yac_python_host.sh"
