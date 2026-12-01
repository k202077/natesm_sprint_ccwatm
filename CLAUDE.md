<!--
SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)

SPDX-License-Identifier: CC-BY-4.0
-->

# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this project is

NatESM sprint: couple **ICON-AES with JSBACH/QUINCY land** to the Python socio-hydrological model **C-CWatM** via **YAC**. The sprint description is `/work/k20200/k202077/natesm_sprint_ccwatm_data/reference/SprintCheck_ICON_C-CWatM.pdf`.

- ICON → C-CWatM (daily): runoff, groundwater recharge/drainage, root-zone soil moisture, evaporation over water.
- C-CWatM → ICON: irrigation water amount (the irrigation routine itself is developed by the C-CWatM authors in parallel; the send side is still a TODO in C-CWatM).
- C-CWatM time step is one day; target setup is ICON-AES ~40 km global with C-CWatM 5' global.

Deliverables: (1) a successful short coupled run, (2) a first analysis of output showing the coupling's impact, (3) a Markdown write-up of what was done, (4) a Markdown guide to reproduce the run.

## Where things live

| Path | Role |
| --- | --- |
| `/work/k20200/k202077/natesm_sprint_ccwatm` (this repo, GitHub `k202077/natesm_sprint_ccwatm` = remote `origin`) | Everything **not** implementation: docs, run/job scripts, YAC configs, analysis scripts, notes, reference material |
| `/work/k20200/k202077/c-cwatm` | C-CWatM (upstream GitHub `UWaRes/c-cwatm` = remote `origin`; branch `yac-coupling` lives on the fork `k202077/c-cwatm` = remote `k202077`). All implementation goes here: YAC coupling layer **and the ComIn plugin for ICON** |
| `/work/k20200/k202077/icon` | ICON (gitlab.dkrz.de `icon/icon`). Has its own (untracked) `CLAUDE.md` covering build, tests, `mkexp`/`make_runscripts`, architecture — read it rather than duplicating it here |
| `/work/k20200/k202077/natesm_sprint_ccwatm_data/reference/oasis_remo/` (outside the repo: third-party, not licensed for publication — never add it to the repo) | Remo side of the existing OASIS3-MCT coupling (`Coupler_init.f90`, `Coupler_dynamic.f90`, `mo_couple.f90`, `namcouple`) — template for fields, frequencies, regridding |

## Hard constraints

- **No source changes in ICON.** Anything ICON needs for the coupling is a **ComIn plugin living in the c-cwatm repo**. Configuring/building ICON with different options (e.g. `--enable-comin`, YAC Python bindings) in a new build directory is fine.
- **Pushing:** only (a) c-cwatm branch `yac-coupling` to the fork (remote `k202077`, `git@github.com:k202077/c-cwatm.git`) and (b) this repository's `master` to `origin` (`git@github.com:k202077/natesm_sprint_ccwatm.git`). Never push to c-cwatm's `origin` (UWaRes) or ICON. Commit only when asked.
- Levante/DKRZ: SLURM account **`k20200`** for every job. Keep compute small; **ask before submitting anything beyond a small test job**. The C-CWatM jobscripts in its repo use the original authors' account (`ch0636`) and conda env (`mpi_env`) — don't submit them as-is.

## Repository layout and workflow

| path | content |
|---|---|
| `setup/` | `env.sh` (source first: modules, venv, paths, `HDF5_PLUGIN_PATH`), `make_venv.sh`, `build_icon.sbatch`, `build_yac_python_host.sh`, `prepare_indus_mask.sh` |
| `tests/` | `nocoupl_regression.sbatch` (standalone C-CWatM must be bit-identical to `main`), `offline_yac.sbatch` (C-CWatM via YAC + `run_yac_forcing.py`), `compare_ccwatm_outputs.py` |
| `experiments/` | mkexp config `ccwatm_indus.config` (variants ctrl/oneway/twoway), `coupling_{oneway,twoway}.yaml`, `settings_indus.ini`, `run_ccwatm.sh` (C-CWatM MPMD launcher) |
| `analysis/analyse_coupling.py` | figures + summary into `docs/figures/` |
| `docs/` | `implementation.md` (what was done, choices, results), `reproduce.md` (step-by-step) |

Outside the repository: venv `/work/k20200/k202077/venvs/ccwatm-py311`, ICON build `icon/build-ccwatm-gcc`, runs `/work/k20200/k202077/natesm_sprint_ccwatm_runs/icon/experiments/<EXP_ID>/` (work dirs on `/scratch`), job logs of tests `/work/k20200/k202077/natesm_sprint_ccwatm_logs`, converted Indus mask `/work/k20200/k202077/natesm_sprint_ccwatm_data`. `docs/reproduce.md` has the full command sequence.

Licensing follows REUSE (BSD-3-Clause code, CC-BY-4.0 docs/figures, GPL-3.0-or-later for `experiments/settings_indus.ini`; copyright `Deutsches Klimarechenzentrum GmbH (DKRZ)`): every new file gets an SPDX header (`reuse annotate`) or a `REUSE.toml` entry, and `reuse lint` must pass before committing. No third-party material without a licence that allows publication — the repo is public.

Commit work in logical steps (user requirement) in both this repo and c-cwatm (branch `yac-coupling`); push only `yac-coupling` to the c-cwatm fork remote `k202077` and this repo's `master` to its `origin`.

## C-CWatM coupling (c-cwatm, branch `yac-coupling`)

- Layer `cwatm/coupling/`, modelled on YAC's *Coupling Interface Design* / `examples/coupling_layer` (latest YAC with docs: `/home/k/k202077/YAC`): `coupler_base` (abstract), `coupler` (run-time registry), `coupler_yac` (only `yac` import; written for ICON's bundled YAC **3.20** Python API — no `Action.update_only`, `yac.abort`), `coupler_oasis` (untested, no pyoasis on Levante), `grid.RegularGrid` (compressed vector <-> coupling order: rows south->north, lon fastest), `partner_land` (field names `ccwatm_recv_*`, `ccwatm_send_IrrConsumpt`), `coupling.Coupling` (context manager; aborts the whole MPI job on errors).
- Model side only in `management_modules/model_coupling.py`; settings `[COUPLING] coupl_flag = no_coupl|yac_coupl|oasis_coupl` (library only), `coupling_config`, per partner `coupl_land = True|False` (default True with a library; `land_is_coupled()` decides whether forcing files are read) and `coupl_irri = no_irri|send_irri|send_irri_frac`; partners are optional (`None`) in `CouplingConfig`/`Partners`; `OWE_meth = T` -> air temperature received, evaporation via Hamon (`readmeteo.ewref_from_temperature`).
- Exchange convention: ICON computes then exchanges; C-CWatM receives day d, computes day d, sends irrigation of day d (applied by ICON on d+1). YAC lag 1 on both sides because exchanges are labelled with the **end** of the model day.
- `run_yac_forcing.py`: offline forcing component (direct yac use, test tool). `pyoasis_cpl.py` is gone.

## ICON side (no ICON source changes)

- Python ComIn plugin `c-cwatm/comin_plugin/ccwatm_comin_plugin.py` (pattern: `icon/externals/comin/plugins/python_adapter/examples/yac_example.py`): component `icon_land` on `icon_atmos_grid`; puts JSBACH `hydro_*_box` vars + `tas` at `EP_ATM_TIMELOOP_END`, gets irrigation there and adds it to `prlr` between `EP_ATM_MICROPHYSICS_AFTER` and `EP_ATM_PHYSICS_AFTER`.
- Needs `coupling_mode_nml: coupled_to_output = .true.` (YAC init + `EP_ATM_CPL_*` without partner).
- **YAC inside ICON from Python:** ComIn's recipe (export `yac_*` from the host; plugin's YAC symbols stay global) fails with the regular bundled bindings because the venv's uv Python links extensions with `-Wl,--exclude-libs,ALL` (check `sysconfig.get_config_var('LDSHARED')`), making their YAC symbols local -> private YAC, `invalid yac_instance_id`. Use `$ICON_BUILD/externals/yac/python_host` (bindings relinked without YAC; `icon` exports `yac_*`/`YAC_*` via `setup/yac_dynamic_list.txt`). C-CWatM's own process uses the regular `externals/yac/python`.
- ICON sets YAC's start/end date at run time (`yac_fdef_datetime` with `tc_startdate`/`tc_stopdate` of the current run, `mo_coupling_utils.f90`); YAC aborts on inconsistent dates, so `coupling_*.yaml` contain no `start_date`/`end_date` and C-CWatM's run period (`run_ccwatm.sh`) must equal ICON's.
- `BUNDLED_PYTHONPATH` in `$ICON_BUILD/run/SETUP.config` contains a literal `${abs_top_builddir}`; expand it.
- mkexp: run from `$ICON_BUILD/run`, pass `EXP_ID=...` explicitly (not expanded from `$VARIANT` in file names); an `[output]` section is required or post-processing deletes the output with the run dir.
- ICON R2B4 AES: `PT4M` blows up on day 2 (also uncoupled); `PT2M` used (~3.5 min/simulated day on 1 node).
- JSBACH `hydro_evapopot_box` is unusable as open-water evaporation (~25 mm/day over the Indus in January).
