#!/usr/bin/env python3

# SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)
#
# SPDX-License-Identifier: BSD-3-Clause

"""Compare the netCDF outputs of two C-CWatM runs variable by variable.

Usage: compare_ccwatm_outputs.py DIR_A DIR_B [--rtol R] [--atol A]

Prints, for every netCDF file present in both directories, the largest
absolute and relative difference of each data variable, and exits with 1 if
any differs beyond the tolerances (default: bitwise identical).
"""

import argparse
import pathlib
import sys

import numpy as np
import xarray as xr


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("dir_a", type=pathlib.Path)
    parser.add_argument("dir_b", type=pathlib.Path)
    parser.add_argument("--rtol", type=float, default=0.0)
    parser.add_argument("--atol", type=float, default=0.0)
    args = parser.parse_args()

    files_a = {p.name for p in args.dir_a.glob("*.nc")}
    files_b = {p.name for p in args.dir_b.glob("*.nc")}
    for name in sorted(files_a ^ files_b):
        print(f"only in one run: {name}")
    common = sorted(files_a & files_b)
    if not common:
        print("no common netCDF files")
        return 1

    failed = False
    for name in common:
        with xr.open_dataset(args.dir_a / name) as a, \
                xr.open_dataset(args.dir_b / name) as b:
            for var in a.data_vars:
                if var not in b or a[var].dtype.kind not in "fiu":
                    continue
                va = a[var].values.astype(np.float64)
                vb = b[var].values.astype(np.float64)
                if va.shape != vb.shape:
                    print(f"{name}:{var}: shapes differ {va.shape} {vb.shape}")
                    failed = True
                    continue
                both_nan = np.isnan(va) & np.isnan(vb)
                diff = np.where(both_nan, 0.0, np.abs(va - vb))
                scale = np.where(both_nan, 1.0, np.maximum(np.abs(va), 1e-30))
                max_abs = float(np.nanmax(diff)) if diff.size else 0.0
                max_rel = float(np.nanmax(diff / scale)) if diff.size else 0.0
                ok = np.all(np.where(both_nan, True,
                                     diff <= args.atol + args.rtol * np.abs(vb)))
                failed |= not ok
                print(f"{'ok  ' if ok else 'DIFF'} {name}:{var}: "
                      f"max abs {max_abs:.3e}, max rel {max_rel:.3e}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
