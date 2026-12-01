<!--
SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)

SPDX-License-Identifier: CC-BY-4.0
-->

# Reproducing the coupled ICON – C-CWatM runs

This guide reproduces the three experiments of the sprint on Levante (DKRZ):
ICON-AES/JSBACH (R2B4, AMIP, January 2020) coupled via YAC to C-CWatM (5′, Indus basin),
in the variants

| variant | what runs | coupling |
|---|---|---|
| `ctrl` | ICON only | none (YAC initialised, no partner) |
| `oneway` | ICON + C-CWatM | ICON → C-CWatM |
| `twoway` | ICON + C-CWatM | ICON → C-CWatM, C-CWatM irrigation → ICON |

Paths below are those of the sprint; all of them are variables in `setup/env.sh`
(`SPRINT_ROOT`, `ICON_ROOT`, `ICON_BUILD`, `CCWATM_ROOT`, `VENV`), so another user only adjusts
that file, the account, and the absolute paths in `experiments/ccwatm_indus.config`,
`experiments/settings_indus.ini` and `analysis/analyse_coupling.py`.

Compute used: ICON build ≈ 15 min on 1 node; each 31-day run ≈ 2 h on 1 node.

## 1. Code

| repository | version |
|---|---|
| ICON (`/work/k20200/k202077/icon`) | `main` as checked out for the sprint (commit `5aec9e308b`), **unmodified** |
| C-CWatM (`/work/k20200/k202077/c-cwatm`) | branch `yac-coupling` of the fork [k202077/c-cwatm](https://github.com/k202077/c-cwatm/tree/yac-coupling) (upstream: [UWaRes/c-cwatm](https://github.com/UWaRes/c-cwatm)) |
| this repository (`/work/k20200/k202077/natesm_sprint_ccwatm`) | `master` of [k202077/natesm_sprint_ccwatm](https://github.com/k202077/natesm_sprint_ccwatm) |

```bash
git clone git@github.com:k202077/natesm_sprint_ccwatm.git /work/k20200/k202077/natesm_sprint_ccwatm
git clone -b yac-coupling git@github.com:k202077/c-cwatm.git /work/k20200/k202077/c-cwatm
```

ICON's bundled YAC is v3.20; C-CWatM must use the same YAC (its Python bindings are taken from
the ICON build).

## 2. Python environment

Follows YAC's Levante instructions (gcc 11.2, OpenMPI 4.1.2, Python 3.11 from `uv`):

```bash
setup/make_venv.sh
```

creates `/work/k20200/k202077/venvs/ccwatm-py311` with numpy, scipy, pandas, xarray, matplotlib,
mpi4py (built against Levante's OpenMPI), netCDF4 and GDAL (built against the spack netCDF/GDAL
used by ICON) and ICON's experiment tool `mkexp`. All later steps start with

```bash
source setup/env.sh
```

## 3. Build ICON (no source changes)

```bash
sbatch --account=k20200 setup/build_icon.sbatch
```

Builds into `$ICON_BUILD` (`icon/build-ccwatm-gcc`) with a copy of `config/dkrz/levante.gcc`
that differs in three points:

* `PYTHON` = the venv, `--enable-bundled-python=mtime,yac,comin` — YAC's Python bindings and
  ComIn's `python_adapter` (which runs the Python plugin inside ICON);
* `-Wl,--dynamic-list=setup/yac_dynamic_list.txt` — the `icon` binary exports all `yac_*`/`YAC_*`
  symbols (the system linker is too old for `--export-dynamic-symbol`);
* afterwards `setup/build_yac_python_host.sh` links a second variant of the YAC bindings
  (`$ICON_BUILD/externals/yac/python_host`) **without** YAC; inside ICON it resolves all YAC
  symbols from the `icon` binary and therefore shares ICON's YAC instance. (The regular bindings
  are linked with the `-Wl,--exclude-libs,ALL` that the venv's uv Python adds to every extension
  module; this makes their YAC symbols local, so they keep their own YAC and fail inside ICON
  with `invalid yac_instance_id`.)

## 4. Input data

* ICON: standard Levante pool data of the `amip-aes-R2B4` experiment (grid 0049), linked by mkexp.
* C-CWatM: CWatM 5′ input data in `/work/ch0636/projects/uwares/CWatM_input/CWatM-Earth-5min`
  (read access needed) and the global soil maps of the c-cwatm repository (`input_soil/`).
* Indus mask: the PCRaster map of the CWatM data converted to GeoTIFF once:

  ```bash
  setup/prepare_indus_mask.sh      # -> /work/k20200/k202077/natesm_sprint_ccwatm_data/indus5min.tif
  ```

## 5. Optional tests

```bash
cd /work/k20200/k202077/natesm_sprint_ccwatm_logs     # any directory for the job logs
# reference checkout of C-CWatM's main branch on a shared file system
git -C $CCWATM_ROOT worktree add /scratch/${USER:0:1}/$USER/ccwatm_tests/ccwatm-main main
sbatch $SPRINT_ROOT/tests/nocoupl_regression.sbatch /scratch/${USER:0:1}/$USER/ccwatm_tests/ccwatm-main
sbatch $SPRINT_ROOT/tests/offline_yac.sbatch
```

* `nocoupl_regression`: C-CWatM standalone (no coupling) before and after the refactoring;
  outputs must be identical.
* `offline_yac`: C-CWatM coupled via YAC to `run_yac_forcing.py`, which sends the same forcing
  files; results must equal the standalone run, and the irrigation sent back must arrive
  unchanged.

## 6. Generate and run the experiments

```bash
cd $ICON_BUILD/run
for v in ctrl oneway twoway; do
  mkexp $SPRINT_ROOT/experiments/ccwatm_indus.config VARIANT=$v EXP_ID=ccwatm_indus_$v
done
for v in ctrl oneway twoway; do
  (cd /work/k20200/k202077/natesm_sprint_ccwatm_runs/icon/experiments/ccwatm_indus_$v/scripts &&
   sbatch ccwatm_indus_$v.run_start)
done
```

(`EXP_ID` must be given explicitly.) For a quick test add e.g.
`EXP_ID=ccwatm_indus_smoke FINAL_DATE=2020-01-03 INTERVAL=P2D`.

What the configuration does (`experiments/ccwatm_indus.config`):

* `coupling_mode_nml: coupled_to_output = .true.` — makes ICON initialise YAC and call ComIn's
  coupling entry points without needing a coupled partner;
* `comin_plugin_nml` — loads `libpython_adapter.so` with
  `$CCWATM_ROOT/comin_plugin/ccwatm_comin_plugin.py` (`--irrigation` for `twoway`);
* MPMD: 127 ICON ranks plus one C-CWatM rank on one node; C-CWatM is started by
  `experiments/run_ccwatm.sh`, which writes the run's C-CWatM settings from
  `experiments/settings_indus.ini` (run period, irrigation mode, output directory);
* `coupling.yaml` in the run directory is `experiments/coupling_{oneway,twoway}.yaml`; ICON and
  C-CWatM both read it;
* time step `PT2M` (see `docs/implementation.md` for why not the standard 40 s or 4 min).

Output (per experiment) in `/work/k20200/k202077/natesm_sprint_ccwatm_runs/icon/experiments/<EXP_ID>/`:
`outdata/<EXP_ID>_{atm,lnd}_2d_P1D_ml_20200101.nc` (ICON daily means, lz4-compressed; reading
needs `HDF5_PLUGIN_PATH`, set by `env.sh`), `outdata/ccwatm/*_daily.nc` (C-CWatM), `log/`.

Things to look for in the run log (`log/<EXP_ID>.run.<jobid>.log`):

* `[ccwatm_comin_plugin] sending …` — variables found by the plugin;
* `[coupling] definition phase ended` — C-CWatM's YAC setup completed;
* `[ccwatm_comin_plugin] <date>: irrigation on N cells of rank R …` — irrigation arriving (two-way);
* `Experiment finished successfully`.

The job may end with `sbatch.bin: error: Invalid --time specification` after "Experiment finished
successfully" when submitted with `sbatch --time=…`; this concerns only the automatic follow-up
submission and can be ignored.

## 7. Analysis

```bash
python analysis/analyse_coupling.py
```

writes `docs/figures/{icon_indus_timeseries,icon_indus_difference_maps,ccwatm_indus_timeseries}.png`
and `docs/figures/summary.json`, `docs/figures/summary_table.md` (see `docs/implementation.md` for the discussion).
