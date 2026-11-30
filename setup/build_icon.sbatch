#!/bin/bash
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
# Submit from anywhere: sbatch setup/build_icon.sbatch
set -euo pipefail

SPRINT_ROOT=${SPRINT_ROOT:-/work/k20200/k202077/natesm_sprint_ccwatm}
# shellcheck disable=SC1091
source "${SPRINT_ROOT}/setup/env.sh"

# LDFLAGS as in levante.gcc plus the dynamic list (the wrapper's value would be overridden)
LDFLAGS="-L${HDF5_ROOT}/lib -L${NETCDF_ROOT}/lib -L/sw/spack-levante/netcdf-fortran-4.5.3-jlxcfz/lib"
LDFLAGS+=" -L/sw/spack-levante/netlib-lapack-3.9.1-y24c4j/lib64 -L/sw/spack-levante/eccodes-2.27.0-ye4cjx/lib64"
LDFLAGS+=" -L/sw/spack-levante/libfyaml-0.7.12-fvbhgo/lib"
LDFLAGS+=" -Wl,--dynamic-list=${SPRINT_ROOT}/setup/yac_dynamic_list.txt"

mkdir -p "${ICON_BUILD}"
cd "${ICON_BUILD}"
echo "configure in ${ICON_BUILD} at $(date)"
"${ICON_ROOT}/config/dkrz/levante.gcc" \
  --enable-bundled-python=mtime,yac,comin \
  PYTHON="${VENV}/bin/python3" \
  LDFLAGS="${LDFLAGS}" > configure.out 2>&1
echo "CONFIGURE_OK $(date)"
make -j 64 > make.out 2>&1
echo "MAKE_OK $(date)"
ls -l bin/icon
