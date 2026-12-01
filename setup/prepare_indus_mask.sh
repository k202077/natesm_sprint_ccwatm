#!/bin/bash

# SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)
#
# SPDX-License-Identifier: BSD-3-Clause

# Convert the Indus basin mask of the CWatM 5' input data (PCRaster .map) to GeoTIFF.
# The GDAL of the sprint venv (spack gdal 3.4) has no PCRaster driver; the conda-based
# python3 module of Levante has one and is used for this one-off conversion only.
# Usage: setup/prepare_indus_mask.sh [OUTPUT_DIR]
set -euo pipefail
out_dir=${1:-/work/k20200/k202077/natesm_sprint_ccwatm_data}
src=/work/ch0636/projects/uwares/CWatM_input/CWatM-Earth-5min/areamaps/indus5min.map
mkdir -p "${out_dir}"
module purge
module load python3/2023.01-gcc-11.2.0
python3 - "${src}" "${out_dir}/indus5min.tif" <<'EOF'
import sys
import numpy as np
from osgeo import gdal
src, dst = sys.argv[1:]
ds = gdal.Open(src)
mask = ds.GetRasterBand(1).ReadAsArray()
mask = np.where(mask == 1, 1, 0).astype(np.int16)
out = gdal.GetDriverByName("GTiff").Create(dst, ds.RasterXSize, ds.RasterYSize, 1,
                                           gdal.GDT_Int16)
out.SetGeoTransform(ds.GetGeoTransform())
out.SetProjection(ds.GetProjection())
out.GetRasterBand(1).WriteArray(mask)
out.FlushCache()
out = None
a = mask
print(f"{dst}: {a.shape[1]} x {a.shape[0]} cells, geotransform {ds.GetGeoTransform()}, "
      f"values {np.unique(a)}, {np.count_nonzero(a == 1)} basin cells")
EOF
