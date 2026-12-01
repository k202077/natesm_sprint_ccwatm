#!/bin/bash

# SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)
#
# SPDX-License-Identifier: BSD-3-Clause

# Create the Python 3.11 venv used by ICON's bundled Python modules (YAC bindings, ComIn
# python_adapter), the ComIn plugin and C-CWatM. Follows YAC's Levante instructions
# (doc/src/pythonbindings.dox, "python_setup_venv").
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck disable=SC1091
source "${here}/env.sh"

if [ ! -x "${VENV}/bin/python" ]; then
  uv venv --seed --python 3.11 "${VENV}"
fi
# shellcheck disable=SC1091
source "${VENV}/bin/activate"

pip install --no-cache-dir --upgrade pip
# build requirements of YAC's Python bindings (bundled YAC 3.20.2: cython>=3.0)
pip install --no-cache-dir setuptools wheel "cython>=3.0" numpy
# mpi4py against the same OpenMPI as ICON
MPICC=mpicc pip install --no-cache-dir --no-binary=mpi4py mpi4py
# C-CWatM dependencies; netCDF4 and GDAL built against ICON's spack netCDF/HDF5 and spack GDAL,
# so that only one libnetcdf/libhdf5 is loaded per process
HDF5_DIR="${HDF5_ROOT}" NETCDF4_DIR="${NETCDF_ROOT}" \
  pip install --no-cache-dir --no-binary=netCDF4 netCDF4
pip install --no-cache-dir scipy pandas xarray matplotlib
pip install --no-cache-dir reuse   # licence linting of this repository (reuse lint)
pip install --no-cache-dir --no-build-isolation "gdal[numpy]==$(gdal-config --version)"
# ICON's experiment generator (built from a copy: a build in place would leave files in ICON's tree)
mkexp_src=$(mktemp -d)
cp -r "${ICON_ROOT}/utils/mkexp/." "${mkexp_src}/"
pip install --no-cache-dir "${mkexp_src}"
rm -rf "${mkexp_src}"

python - <<'EOF'
import sysconfig, numpy, netCDF4, scipy, xarray, pandas, mpi4py
from osgeo import gdal
print("python", sysconfig.get_python_version(), "shared lib:", sysconfig.get_config_var("LDLIBRARY"),
      "in", sysconfig.get_config_var("LIBDIR"))
print("numpy", numpy.__version__, "netCDF4", netCDF4.__version__, "nc lib", netCDF4.__netcdf4libversion__)
print("gdal", gdal.__version__, "mpi4py", mpi4py.__version__)
EOF
