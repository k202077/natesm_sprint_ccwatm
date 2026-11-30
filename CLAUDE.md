# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this project is

NatESM sprint: couple **ICON-AES with JSBACH/QUINCY land** to the Python socio-hydrological model **C-CWatM** via **YAC**. The sprint description is `reference/SprintCheck_ICON_C-CWatM.pdf`.

- ICON → C-CWatM (daily): runoff, groundwater recharge/drainage, root-zone soil moisture, evaporation over water.
- C-CWatM → ICON: irrigation water amount (the irrigation routine itself is developed by the C-CWatM authors in parallel; the send side is still a TODO in C-CWatM).
- C-CWatM time step is one day; target setup is ICON-AES ~40 km global with C-CWatM 5' global.

Deliverables: (1) a successful short coupled run, (2) a first analysis of output showing the coupling's impact, (3) a Markdown write-up of what was done, (4) a Markdown guide to reproduce the run.

## Where things live

| Path | Role |
| --- | --- |
| `/work/k20200/k202077/natesm_sprint_ccwatm` (this repo) | Everything **not** implementation: docs, run/job scripts, YAC configs, analysis scripts, notes, reference material |
| `/work/k20200/k202077/c-cwatm` | C-CWatM (GitHub `UWaRes/c-cwatm`). All implementation goes here: YAC coupling layer **and the ComIn plugin for ICON** |
| `/work/k20200/k202077/icon` | ICON (gitlab.dkrz.de `icon/icon`). Has its own (untracked) `CLAUDE.md` covering build, tests, `mkexp`/`make_runscripts`, architecture — read it rather than duplicating it here |
| `reference/oasis_remo/` | Remo side of the existing OASIS3-MCT coupling (`Coupler_init.f90`, `Coupler_dynamic.f90`, `mo_couple.f90`, `namcouple`) — template for fields, frequencies, regridding |

## Hard constraints

- **No source changes in ICON.** Anything ICON needs for the coupling is a **ComIn plugin living in the c-cwatm repo**. Configuring/building ICON with different options (e.g. `--enable-comin`, YAC Python bindings) in a new build directory is fine.
- **Never push** any repository. Commit only when asked.
- Levante/DKRZ: SLURM account **`k20200`** for every job. Keep compute small; **ask before submitting anything beyond a small test job**. The C-CWatM jobscripts in its repo use the original authors' account (`ch0636`) and conda env (`mpi_env`) — don't submit them as-is.

## C-CWatM coupling architecture (current state)

- Coupler selection is a string flag in the settings `.ini`, section `[COUPLING]`, key `coupl_flag` (`no_coupl` = read forcing from files on the C-CWatM grid; `oasis_coupl` = receive via OASIS). Example settings: `settings_CCWatM_5min_example.ini`.
- The coupler is touched in exactly three places, all branching on `binding['coupl_flag']`:
  - `cwatm/cwatm_initial.py` — imports/instantiates `pyoasis_cpl` and calls `.initial()` early (before `readmeteo`).
  - `cwatm/cwatm_dynamic.py` — calls `.dynamic()` once per (daily) step.
  - `cwatm/hydrological_modules/readmeteo.py` — skips file reading when coupled and checks that the four forcing fields were declared.
- `cwatm/management_modules/pyoasis_cpl.py` — single class holding the whole OASIS interface: component `hydro_component`, serial partition, regular lat-lon grid `ccwatm_grid` from `maskmapAttr` (corners via `grid_tools.py`), 4 `IN` fields `ccwatm_recv_{runoff,gwRecharge,EWRef,rootzoneSM}`. Received 2-D fields are `flipud(field.T)`, masked with `maskinfo['mask']` and compressed to C-CWatM's 1-D land-point vectors, then multiplied by `self.var.conv_*` factors. Exchange time is seconds since `dateVar['dateStart']`.
- Offline test partner: `run_oasis_forcing_REMO.py` (+ `run_oasis_dummy.py`) uses `cwatm/management_modules/coupling.py` (`MeteoForc2Var`, `init_oasis_forcing`) to read Remo output and send `FIELD_SEND_*` on `forcing_grid`. Run MPMD: `mpirun -np 1 python3 run_cwatm.py <ini> : -np 1 python3 run_oasis_forcing_REMO.py <ini>` (see `jobscript_ccwatm.sh`). `namcouple` in the c-cwatm root configures that OASIS run (daily exchange, CONSERV for runoff/recharge, DISTWGT for EWRef/SM).
- Standalone run: `python3 run_cwatm.py <settings.ini>`. There is no test suite or linter configured.

## Target design for the YAC coupling

The user wants C-CWatM's coupling refactored so it can support **more than one coupler (OASIS, YAC) and more than one coupling partner**, following YAC's *Coupling Interface Design* guide and its `coupling_layer` example. These exist only in **upstream YAC master**, not in ICON's bundled `externals/yac` (older). A current checkout with docs and examples is at **`/home/k/k202077/YAC`** (has its own `CLAUDE.md`).

Read `doc/src/coupling_interface_design.dox`, `examples/coupling_layer/DESIGN.md`, and the Python component `examples/coupling_layer/radiation/` (`coupling/coupler_base.py`, `coupler_yac.py`, `coupler_none.py`, `coupler.py`, `partner_base.py`, `coupling.py`, `coupling_atm.py`). Core rules: split into a basic coupling module (init/setup/finalise, component+grid ids), one partner-specific module per partner (field defs + exchange + unit conversion), and a coupler module abstracting the library (selectable at runtime); no coupler symbols outside the layer; component definition and `enddef` each happen once, in the basic module.

## ICON side: ComIn plugin + YAC

- ICON's atmosphere coupling init (`src/coupling/mo_atmo_coupling_frame.f90`, `construct_atmo_coupling`) calls ComIn entry points `EP_ATM_CPL_DEFCOMP_BEFORE/AFTER`, `EP_ATM_CPL_SYNCDEF_BEFORE/AFTER`, `EP_ATM_CPL_ENDDEF_BEFORE/AFTER`. **They only fire if `is_coupled_run()` is true**, i.e. some `coupled_to_*` flag is set in ICON's `coupling_mode_nml` (`src/namelists/mo_coupling_nml.f90`). Plan the namelist accordingly.
- Reference plugin: `icon/externals/comin/plugins/yac_input/yac_input_plugin.c` — gets ICON's YAC instance via `comin_descrdata_get_global_yac_instance_id()`, registers its own component with `yac_cpredef_comp_instance` in `EP_ATM_CPL_DEFCOMP_BEFORE`, defines grid/points/fields in `EP_ATM_CPL_SYNCDEF_BEFORE`, exchanges in a time-loop EP. Python plugins go through `externals/comin/plugins/python_adapter`.
- Land variables (JSBACH) must be reachable through ComIn (`comin_var_get`); check which JSBACH/QUINCY fields are exposed in ICON's variable lists before designing the field set.
- Existing ICON build `icon/build-xpp-intel` was configured with `--disable-comin` and YAC `--enable-python-bindings=no`; a coupled run needs a separate build with ComIn enabled and YAC Python bindings (C-CWatM must use the **same YAC version** as the ICON binary). Builds go to a compute node via an sbatch script (see `icon/build-xpp-intel.sbatch` for the pattern).
