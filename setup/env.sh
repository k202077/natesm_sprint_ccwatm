# SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)
#
# SPDX-License-Identifier: BSD-3-Clause

# Common environment for building ICON, the Python venv, and running ICON + C-CWatM on Levante.
# Usage: source setup/env.sh
# Toolchain as in YAC's Levante build instructions (doc/src/configuration.dox) and
# ICON's config/dkrz/levante.gcc (same OpenMPI: /sw/spack-levante/openmpi-4.1.2-mnmady).

module purge
module load gcc/11.2.0-gcc-11.2.0 openmpi/4.1.2-gcc-11.2.0 git

# Paths (override before sourcing if needed)
: "${SPRINT_ROOT:=/work/k20200/k202077/natesm_sprint_ccwatm}"
: "${ICON_ROOT:=/work/k20200/k202077/icon}"
: "${ICON_BUILD:=${ICON_ROOT}/build-ccwatm-gcc}"
: "${CCWATM_ROOT:=/work/k20200/k202077/c-cwatm}"
: "${VENV:=/work/k20200/k202077/venvs/ccwatm-py311}"
export SPRINT_ROOT ICON_ROOT ICON_BUILD CCWATM_ROOT VENV

# Spack stack used by ICON (levante.gcc) - reused for GDAL/netCDF Python bindings
export NETCDF_ROOT=/sw/spack-levante/netcdf-c-4.8.1-6qheqr
export HDF5_ROOT=/sw/spack-levante/hdf5-1.12.1-kxfaux
export GDAL_ROOT=/sw/spack-levante/gdal-3.4.0-ivy5wt

# The spack libpnetcdf (pulled in via netcdf-c) needs gcc-11.2's libstdc++; it must be found
# first when e.g. numpy is imported before yac (see YAC docs, "Building on HPC System at DKRZ").
GCC_LIBDIR="$(dirname "$(gcc -print-file-name=libstdc++.so.6)")"
export LD_LIBRARY_PATH="${GCC_LIBDIR}:${GDAL_ROOT}/lib:${NETCDF_ROOT}/lib:${HDF5_ROOT}/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
export PATH="${GDAL_ROOT}/bin:${NETCDF_ROOT}/bin:${PATH}"
# ICON writes lz4-compressed netCDF on Levante; the filter plugins are needed to read it
export HDF5_PLUGIN_PATH=/sw/spack-levante/netcdf-c-main-bdxvs5/plugins
unset GCC_LIBDIR

if [ -f "${VENV}/bin/activate" ]; then
  # shellcheck disable=SC1091
  source "${VENV}/bin/activate"
fi
