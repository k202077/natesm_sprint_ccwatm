#!/usr/bin/env python3

# SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)
#
# SPDX-License-Identifier: BSD-3-Clause

"""First analysis of the coupled ICON-AES/JSBACH - C-CWatM runs (Indus, January 2020).

Compares the experiments
  ctrl   - ICON only
  oneway - ICON -> C-CWatM
  twoway - ICON <-> C-CWatM (irrigation fed back as additional rain on land)

and writes figures and a summary (JSON + Markdown table) to the output directory:

  1. identity check ctrl vs. oneway (the plugin must not change ICON)
  2. daily time series over the ICON cells of the Indus catchment (two-way vs. one-way):
     irrigation fed back, root-zone soil water, evapotranspiration, latent/sensible heat flux,
     2 m and surface temperature, precipitation
  3. maps of the January-mean two-way minus one-way differences
  4. C-CWatM catchment totals: irrigation demand/consumption, discharge, groundwater storage

Usage: analyse_coupling.py [--runs RUN_ROOT] [--out OUTDIR]
"""

import argparse
import json
import pathlib

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import numpy as np  # noqa: E402
import xarray as xr  # noqa: E402
from matplotlib.collections import PolyCollection  # noqa: E402
from scipy.spatial import cKDTree  # noqa: E402

GRID = "/pool/data/ICON/grids/public/mpim/0049/icon_grid_0049_R02B04_G.nc"
MASK = "/work/k20200/k202077/natesm_sprint_ccwatm_data/indus5min.tif"
EXPERIMENTS = ("ctrl", "oneway", "twoway")
EARTH_RADIUS = 6.371229e6  # m (ICON)
BOX = (64.0, 84.0, 22.0, 39.0)  # lon0, lon1, lat0, lat1 of the maps


def unit_vectors(lon, lat):
    lon, lat = np.radians(lon), np.radians(lat)
    return np.stack([np.cos(lat) * np.cos(lon), np.cos(lat) * np.sin(lon), np.sin(lat)], -1)


def load_icon(run_root, exp):
    out = run_root / f"ccwatm_indus_{exp}" / "outdata"
    atm = xr.open_dataset(next(out.glob(f"ccwatm_indus_{exp}_atm_2d_P1D_ml_*.nc")))
    lnd = xr.open_dataset(next(out.glob(f"ccwatm_indus_{exp}_lnd_2d_P1D_ml_*.nc")))
    ds = xr.merge([atm, lnd], compat="override").squeeze(drop=True)
    # first record: initial state; the following ones: daily means, stamped at the day's end
    return ds.isel(time=slice(1, None))


def load_ccwatm(run_root, exp, var):
    path = run_root / f"ccwatm_indus_{exp}" / "outdata" / "ccwatm" / f"{var}_daily.nc"
    return xr.open_dataset(path)[var]


def ccwatm_cell_area(da):
    """Area (m2) of the cells of a C-CWatM output field (regular lon-lat)."""
    lat = da["lat"].values
    lon = da["lon"].values
    dlat = np.abs(np.diff(lat).mean())
    dlon = np.abs(np.diff(lon).mean())
    band = np.sin(np.radians(lat + dlat / 2)) - np.sin(np.radians(lat - dlat / 2))
    return EARTH_RADIUS**2 * np.radians(dlon) * band[:, None] * np.ones((1, len(lon)))


class IconGrid:
    def __init__(self, path):
        g = xr.open_dataset(path)
        self.clon = np.degrees(g["clon"].values)
        self.clat = np.degrees(g["clat"].values)
        self.area = g["cell_area"].values
        voc = g["vertex_of_cell"].values - 1  # (3, ncells)
        self.vlon = np.degrees(g["vlon"].values)[voc].T
        self.vlat = np.degrees(g["vlat"].values)[voc].T
        self.tree = cKDTree(unit_vectors(self.clon, self.clat))

    def nearest_cell(self, lon, lat):
        """ICON cell whose centre is nearest (a good proxy of the containing cell)."""
        return self.tree.query(unit_vectors(lon, lat))[1]

    def polygons(self, cells):
        lon = self.vlon[cells].copy()
        # keep triangles on one side of the date line (not relevant for the Indus box)
        return [np.column_stack([lo, la]) for lo, la in zip(lon, self.vlat[cells])]


def ccwatm_on_icon(grid, field2d, area2d):
    """Sum of field*area of the C-CWatM cells per ICON cell (cells binned by nearest centre)."""
    lat2d, lon2d = np.meshgrid(field2d["lat"].values, field2d["lon"].values, indexing="ij")
    valid = np.isfinite(field2d.values)
    cells = grid.nearest_cell(lon2d[valid], lat2d[valid])
    total = np.zeros(grid.area.size)
    np.add.at(total, cells, (field2d.values * area2d)[valid])
    covered = np.zeros(grid.area.size)
    np.add.at(covered, cells, area2d[valid])
    return total, covered


def plot_map(ax, grid, cells, values, title, cmap="RdBu", symmetric=True, label=""):
    coll = PolyCollection(grid.polygons(cells), array=values, cmap=cmap, edgecolors="none")
    if symmetric:
        lim = np.nanmax(np.abs(values)) or 1.0
        coll.set_clim(-lim, lim)
    ax.add_collection(coll)
    ax.set_xlim(BOX[0], BOX[1])
    ax.set_ylim(BOX[2], BOX[3])
    ax.set_aspect("equal")
    ax.set_title(title, fontsize=9)
    plt.colorbar(coll, ax=ax, shrink=0.8, label=label)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--runs", type=pathlib.Path,
                        default=pathlib.Path("/work/k20200/k202077/natesm_sprint_ccwatm_runs/icon/experiments"))
    parser.add_argument("--out", type=pathlib.Path,
                        default=pathlib.Path(__file__).resolve().parent.parent / "docs" / "figures")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    summary = {}

    icon = {exp: load_icon(args.runs, exp) for exp in EXPERIMENTS}
    grid = IconGrid(GRID)
    days = icon["twoway"]["time"].values

    # ---- 1. ctrl vs. oneway: the plugin alone must leave ICON unchanged
    identity = {}
    for var in icon["ctrl"].data_vars:
        a, b = icon["ctrl"][var].values, icon["oneway"][var].values
        identity[var] = float(np.nanmax(np.abs(a - b)))
    summary["ctrl_vs_oneway_max_abs_diff"] = identity

    # ---- C-CWatM irrigation on the ICON grid, ICON cells of the catchment
    irr = {exp: load_ccwatm(args.runs, exp, "act_totalIrrConsumption") for exp in ("oneway", "twoway")}
    area2d = ccwatm_cell_area(irr["twoway"])
    _, covered = ccwatm_on_icon(grid, irr["twoway"].isel(time=0), area2d)
    catchment = covered > 0.5 * grid.area  # ICON cells mostly inside the catchment
    cells = np.flatnonzero(catchment)
    summary["icon_catchment_cells"] = int(cells.size)

    irr_icon = []  # mm/day, ICON cell mean, applied on the following day in ICON
    for t in range(irr["twoway"].sizes["time"]):
        total, _ = ccwatm_on_icon(grid, irr["twoway"].isel(time=t), area2d)
        irr_icon.append(total / grid.area * 1000.0)
    irr_icon = np.array(irr_icon)

    # ---- 2. time series over the catchment cells (area-weighted means)
    weights = grid.area[cells] / grid.area[cells].sum()
    series = {
        "irrigation fed back [mm/day]": (None, None),
        "root-zone soil water [mm]": ("hydro_wtr_rootzone_box", 1000.0),
        "evapotranspiration [mm/day]": ("hydro_evapotrans_box", -86400.0),
        "latent heat flux, upward [W/m2]": ("hfls", -1.0),
        "sensible heat flux, upward [W/m2]": ("hfss", -1.0),
        "2 m temperature [K]": ("tas", 1.0),
        "surface temperature [K]": ("ts", 1.0),
        "precipitation [mm/day]": ("pr", 86400.0),
    }
    fig, axes = plt.subplots(4, 2, figsize=(11, 11), sharex=True)
    ts_summary = {}
    for ax, (name, (var, factor)) in zip(axes.flat, series.items()):
        if var is None:
            # consumed on day d in C-CWatM, applied on day d+1 in ICON (two-way only)
            applied = np.zeros(len(days))
            applied[1:] = (irr_icon[:len(days) - 1, cells] * weights).sum(axis=1)
            ax.bar(days, applied, color="tab:blue", width=0.8)
            ts_summary[name] = {"twoway_mean": float(applied.mean())}
        else:
            for exp, color in (("oneway", "tab:gray"), ("twoway", "tab:blue")):
                val = (icon[exp][var].values[:, cells] * weights).sum(axis=1) * factor
                ax.plot(days, val, color=color, label=exp)
                ts_summary.setdefault(name, {})[f"{exp}_mean"] = float(val.mean())
                ts_summary[name][f"{exp}_last"] = float(val[-1])
            ax.legend(fontsize=8)
        ax.set_title(name, fontsize=9)
    for ax in axes[-1]:
        ax.tick_params(axis="x", rotation=45)
    fig.suptitle("ICON cells of the Indus catchment: one-way vs. two-way coupling (Jan 2020)")
    fig.tight_layout()
    fig.savefig(args.out / "icon_indus_timeseries.png", dpi=120)
    plt.close(fig)
    summary["icon_catchment_means"] = ts_summary

    # ---- 3. maps of January-mean differences (two-way minus one-way), last two weeks
    inbox = np.flatnonzero((grid.clon > BOX[0]) & (grid.clon < BOX[1]) &
                           (grid.clat > BOX[2]) & (grid.clat < BOX[3]))
    late = slice(len(days) // 2, None)
    maps = [
        ("irrigation fed back, Jan mean [mm/day]", irr_icon.mean(axis=0)[inbox], "Blues", False),
        ("d root-zone soil water [mm]", None, ("hydro_wtr_rootzone_box", 1000.0)),
        ("d evapotranspiration [mm/day]", None, ("hydro_evapotrans_box", -86400.0)),
        ("d latent heat flux up [W/m2]", None, ("hfls", -1.0)),
        ("d 2 m temperature [K]", None, ("tas", 1.0)),
        ("d precipitation [mm/day]", None, ("pr", 86400.0)),
    ]
    fig, axes = plt.subplots(2, 3, figsize=(14, 7.5))
    for ax, entry in zip(axes.flat, maps):
        if entry[1] is not None:
            plot_map(ax, grid, inbox, entry[1], entry[0], cmap=entry[2], symmetric=entry[3])
        else:
            var, factor = entry[2]
            diff = (icon["twoway"][var].isel(time=late).mean("time") -
                    icon["oneway"][var].isel(time=late).mean("time")).values * factor
            plot_map(ax, grid, inbox, diff[inbox], entry[0] + " (2nd half of Jan)")
        ax.plot(grid.clon[cells], grid.clat[cells], "k.", ms=1.5)
    fig.suptitle("Two-way minus one-way (dots: ICON cells of the Indus catchment)")
    fig.tight_layout()
    fig.savefig(args.out / "icon_indus_difference_maps.png", dpi=120)
    plt.close(fig)

    # ---- 4. C-CWatM catchment totals
    cc_vars = {
        "irrigation demand [km3/day]": ("totalIrrDemand", "volume"),
        "irrigation consumption [km3/day]": ("act_totalIrrConsumption", "volume"),
        "irrigation withdrawal [km3/day]": ("act_irrWithdrawal", "volume"),
        "groundwater storage [km3]": ("storGroundwater", "volume"),
        "root-zone soil moisture received [-]": ("rootzoneSM", "mean"),
        "outlet discharge [m3/s]": ("discharge", "max"),
    }
    fig, axes = plt.subplots(3, 2, figsize=(11, 9), sharex=True)
    cc_summary = {}
    for ax, (name, (var, how)) in zip(axes.flat, cc_vars.items()):
        for exp, color in (("oneway", "tab:gray"), ("twoway", "tab:blue")):
            da = load_ccwatm(args.runs, exp, var)
            x = da.values
            if how == "volume":
                val = np.nansum(x * area2d, axis=(1, 2)) / 1e9
            elif how == "mean":
                val = np.nansum(x * area2d, axis=(1, 2)) / np.nansum(np.where(np.isfinite(x), area2d, 0), axis=(1, 2))
            else:
                val = np.nanmax(x, axis=(1, 2))
            ax.plot(da["time"].values, val, color=color, label=exp)
            cc_summary.setdefault(name, {})[f"{exp}_mean"] = float(np.mean(val))
            cc_summary[name][f"{exp}_last"] = float(val[-1])
        ax.set_title(name, fontsize=9)
        ax.legend(fontsize=8)
    for ax in axes[-1]:
        ax.tick_params(axis="x", rotation=45)
    fig.suptitle("C-CWatM, Indus catchment: one-way vs. two-way coupling (Jan 2020)")
    fig.tight_layout()
    fig.savefig(args.out / "ccwatm_indus_timeseries.png", dpi=120)
    plt.close(fig)
    summary["ccwatm_catchment"] = cc_summary

    # irrigation water: C-CWatM consumption vs. what reaches ICON cells
    sent_km3 = float(np.nansum(irr["twoway"].values * area2d) / 1e9)
    summary["irrigation_consumed_twoway_km3_january"] = sent_km3

    (args.out / "summary.json").write_text(json.dumps(summary, indent=2))
    lines = ["| quantity | one-way | two-way | difference |", "|---|---|---|---|"]
    for group in ("icon_catchment_means", "ccwatm_catchment"):
        for name, val in summary[group].items():
            if "oneway_mean" in val:
                lines.append(f"| {name} (Jan mean) | {val['oneway_mean']:.4g} | "
                             f"{val['twoway_mean']:.4g} | {val['twoway_mean'] - val['oneway_mean']:+.3g} |")
    (args.out / "summary_table.md").write_text("\n".join(lines) + "\n")
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
