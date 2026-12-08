<!--
SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)

SPDX-License-Identifier: CC-BY-4.0
-->

# YAC coupling of ICON-Land and C-CWatM — what was done

NatESM sprint "Implementing a YAC coupling between ICON-Land and C-CWatM for representing water
management". How to rerun everything: [`reproduce.md`](reproduce.md).

The sprint description and the Remo side of the former OASIS3-MCT coupling (Remo sources and
`namcouple`, provided by the C-CWatM developers) are not part of this repository, because they
are third-party material without a licence for redistribution. On Levante they are in
`/work/k20200/k202077/natesm_sprint_ccwatm_data/reference/`; below they are cited as
`reference/…` relative to that directory.

## Summary

* C-CWatM got a **coupling layer** (`cwatm/coupling/`) following YAC's *Coupling Interface
  Design*: the coupling library (YAC or OASIS3-MCT) is chosen at run time, partners are separate
  modules, and the model itself no longer contains coupler calls.
* ICON is coupled **without any change to its source code**: a **Python ComIn plugin** (part of
  the c-cwatm repository) registers its own YAC component inside ICON, sends JSBACH's runoff,
  drainage and root-zone soil moisture plus the 2 m temperature, and applies C-CWatM's
  irrigation as additional rain on land.
* Tests: the refactored C-CWatM reproduces its standalone results bit for bit; coupled via YAC to
  an offline forcing component it reproduces them again, and the irrigation it sends arrives
  unchanged.
* A **31-day coupled run** of ICON-AES/JSBACH (R2B4) with C-CWatM (5′, Indus) was performed in
  three variants (uncoupled, one-way, two-way); the first analysis is in [Results](#results).

Code locations:

| what | where |
|---|---|
| coupling layer, plugin, offline test partner | c-cwatm, branch `yac-coupling` of the fork [k202077/c-cwatm](https://github.com/k202077/c-cwatm/tree/yac-coupling) (based on `UWaRes/c-cwatm` `main`) |
| environment, build, experiments, tests, analysis, docs | this repository, [k202077/natesm_sprint_ccwatm](https://github.com/k202077/natesm_sprint_ccwatm) |
| ICON | unmodified; separate build directory `build-ccwatm-gcc` |

## 1. Coupled system

```mermaid
flowchart TB
  subgraph ICON["ICON (127 MPI ranks)"]
    phys["AES physics + JSBACH"]
    adapter["ComIn python_adapter"]
    plugin["ccwatm_comin_plugin.py<br/>YAC component icon_land<br/>grid icon_atmos_grid"]
    phys --- adapter --- plugin
  end

  yac(["YAC<br/>one instance (ICON's)<br/>coupling.yaml"])

  subgraph CCWATM["C-CWatM (1 MPI rank, daily step, 5′ grid)"]
    subgraph LAYER["cwatm/coupling (coupling layer)"]
      coupler["coupler_yac<br/>(or coupler_oasis)"]
      coupling["coupling<br/>(basic module)"]
      partner["partner_land<br/>(land partner)"]
      coupler --- coupling --- partner
    end
    model["C-CWatM model<br/>YAC component ccwatm<br/>grid ccwatm_grid (catchment)"]
    partner --- model
  end

  plugin -- "forcing, daily means" --> yac
  yac -- "forcing" --> coupler
  coupler -- "irrigation of day d" --> yac
  yac -- "irrigation, added to prlr on day d+1" --> plugin
```

Exchanged fields (YAC field names as in `experiments/coupling_*.yaml`):

| direction | ICON variable | ICON-side field | C-CWatM-side field | conversion / use |
|---|---|---|---|---|
| ICON → C-CWatM | `hydro_runoff_box` | `surface_runoff` | `ccwatm_recv_runoff` | ×86.4 → m/day |
| ICON → C-CWatM | `hydro_drainage_box` | `groundwater_recharge` | `ccwatm_recv_gwRecharge` | ×86.4 → m/day |
| ICON → C-CWatM | `hydro_wtr_rootzone_rel_box` | `rootzone_soil_moisture` | `ccwatm_recv_rootzoneSM` | relative, 0–1 |
| ICON → C-CWatM | `tas` | `air_temperature` | `ccwatm_recv_Temp` | open-water evaporation (Hamon) |
| C-CWatM → ICON | `prlr` (on land) | `irrigation` | `ccwatm_send_IrrConsumpt` | m/day, cell mean; added on the next day |

**Exchange timing.** ICON puts its fields every time step (2 min); YAC averages them over the
day. ICON computes day *d*, puts the means of day *d* at its end and then gets the irrigation.
C-CWatM *receives, computes and sends*: its step for day *d* receives ICON's means of day *d*,
computes the day and sends the irrigation water it consumed on that day, which ICON receives at
the end of day *d* and applies during day *d+1*. C-CWatM thus uses the forcing of the day it
computes; only the irrigation acts on ICON with a lag of one day. In the YAC configuration both
sides have `src_lag`/`tgt_lag` 1 because every exchange is labelled with the *end* of the day it
belongs to (C-CWatM's step for day *d* exchanges at *d*+1 00:00). The two models alternate rather
than run concurrently; C-CWatM's day is cheap compared with ICON's, so ICON hardly waits. The
ordering cannot deadlock: ICON puts the forcing before it waits for the irrigation, so C-CWatM's
get completes, and C-CWatM puts the irrigation before it waits for the next day's forcing.

**Interpolation** (`experiments/coupling_*.yaml`): first-order conservative remapping with
`fracarea` normalisation for the forcing (mean over the land part of the ICON cells, nearest
neighbour as fallback) and with `destarea` normalisation for the irrigation (water amount
conserved). ICON-side fields are masked to cells with land (`sftlf > 0`), C-CWatM's to its
catchment.

## 2. C-CWatM coupling layer (c-cwatm, branch `yac-coupling`)

Modelled on YAC's `examples/coupling_layer` (Python radiation component) and the rules of
`doc/src/coupling_interface_design.dox` (latest YAC).

| module | role |
|---|---|
| `coupler_base.py` | abstract `Coupler`: the coupling-library operations C-CWatM needs (component, grid, fields, put/get, finalise/abort) |
| `coupler.py` | run-time registry; imports only the selected library |
| `coupler_yac.py` | YAC implementation; the only module importing `yac`. Written for the bindings of YAC 3.20 (bundled with ICON) |
| `coupler_oasis.py` | OASIS3-MCT implementation, ported from the former `pyoasis_cpl.py` (**not run-tested**: no `pyoasis` on Levante) |
| `grid.py` | `RegularGrid`: C-CWatM's lon-lat grid and the conversion between its compressed catchment vectors and the coupling order |
| `partner_base.py`, `partner_land.py` | land-surface partner: defines the received fields (runoff, recharge, root-zone soil moisture, open-water evaporation *or* air temperature) and the optional irrigation field, checks the exchange date against the model clock, converts units |
| `coupling.py` | basic module: `Coupling` context manager (init → setup → finalise, abort on any error) |
| `management_modules/model_coupling.py` | the model's side: settings → layer configuration, receive/send calls |

Model changes are small: `cwatm_initial.py` creates the coupling first and sets it up as soon
as the mask is known (any later error aborts the whole coupled run instead of leaving ICON
waiting); `cwatm_dynamic.py` receives the forcing where the OASIS call used to be and sends the
irrigation after the water-demand module; a coupled run no longer needs forcing files.

New settings (`[COUPLING]`): `coupl_flag = no_coupl | yac_coupl | oasis_coupl` selects only
the coupling library, `coupling_config` (YAML file). Which partners a run is coupled to is
switched per partner: `coupl_land = True | False` (forcing received from the land surface model
instead of read from files; default `True` with a library), with
`coupl_irri = no_irri | send_irri | send_irri_frac` for that partner (the convention of the
C-CWatM developers' newer OASIS version). A future partner (e.g. coupled output) gets its own
switch and its own optional entry in the layer's `CouplingConfig`/`Partners`, so the forcing
can still come from files while C-CWatM is coupled to something else. With `OWE_meth = T` the
air temperature is received instead of open-water evaporation.

Also added: `run_yac_forcing.py`, an offline forcing component (reads daily forcing files, sends
them via YAC, optionally receives the irrigation) for testing without ICON.

Left over from the original OASIS setup (not used by the model or the YAC coupling):

* `cwatm/management_modules/coupling.py`: helpers for the offline OASIS forcing component
  (`MeteoForc2Var`, `parse_settings_file`, `read_modelrun_info`, `init_oasis_forcing`, OASIS
  grid/partition definition), partly moved here from the removed `pyoasis_cpl.py`. Unrelated to
  the `cwatm/coupling/` package despite the name; nothing under `cwatm/` imports it. It imports
  `pyoasis` at module level, so it cannot be imported on Levante. `interp_rootzoneSM_2d` has no
  caller.
* `run_oasis_forcing_REMO.py`: the only user of that module (puts
  `cwatm/management_modules/` on `sys.path` and does `from coupling import ...`); started by the
  developers' `jobscript_ccwatm.sh`. The OASIS counterpart of `run_yac_forcing.py`.
* `run_oasis_dummy.py`: already broken before this work: it imports functions from `pyoasis_cpl`
  that module never had (it only contained the class `pyoasis_cpl`) and uses `MeteoForc2Var` and
  `read_modelrun_info` without importing them.

They were kept because they are the C-CWatM developers' OASIS test path; they can be removed
together if that path is replaced by the OASIS implementation of the new layer.

Fixed on the way: the grid sent to OASIS was shifted by half a cell (`grid_tools`
treated the upper-left corner as a cell centre); the new `RegularGrid` uses corners correctly.

### One land partner for ICON and Remo

`partner_land.py` serves every land surface model that forces C-CWatM (ICON-Land via YAC, Remo
via OASIS3-MCT, the offline forcing components) and does not name it. This is deliberate and
follows YAC's coupling interface design: a component declares what it needs and provides, the
coupling configuration (YAC YAML file, OASIS `namcouple`) connects it to whoever provides it.
The field names (`ccwatm_recv_*`, `ccwatm_send_IrrConsumpt`) and the grid name (`ccwatm_grid`)
are those of Remo's existing `namcouple` (`reference/oasis_remo/namcouple`).

Neither a separate module per model nor a `partner = icon | remo` switch was introduced: the
exchanged fields are the same, and every difference between the two models is either a
setting or a property of the partner model and its coupling configuration:

| difference | where it is handled |
|---|---|
| units of the received fields | `[METEO]` conversion factors (`runoff_conversion`, ...) |
| open-water evaporation (Remo `EVAPW`) or air temperature (ICON, Hamon) | `OWE_meth = OWE \| T` |
| irrigation as grid-cell mean or per irrigated area | `coupl_irri = send_irri \| send_irri_frac` |
| which model provides a field, regridding | YAC YAML file / OASIS `namcouple` |
| day alignment | YAC: `lag` in the YAML file; OASIS: `LAG=` in the `namcouple` or the partner's time labels |

Branching on the partner inside C-CWatM would make it depend on the internals of the other
model (e.g. how Remo labels its days) and require changes in C-CWatM for every new partner. A
separate partner module is only warranted if a model exchanges *different* data (e.g.
irrigation per JSBACH crop tile); the layer already supports several partners
(`CouplingConfig`/`Partners`).

Known differences in the Remo path (from the Remo sources in `reference/oasis_remo/`, not run):

* Remo sends no air temperature (no `ccwatm_recv_Temp` in its `namcouple`), so it needs
  `OWE_meth = OWE`.
* Day alignment: with ICON (YAC lag 1) C-CWatM's day d receives ICON's day d. Remo labels its
  daily accumulations with the end of the day (`Coupler_dynamic.f90` shifts `seconds_passed`
  by one time step), while C-CWatM gets at the start of the day; so C-CWatM's day d apparently
  receives Remo's day d−1, and day 1 only Remo's first time step. This was already so with the
  former interface. If unwanted, it is to be fixed on the Remo side or with `LAG=` in the
  `namcouple`, not in C-CWatM.
* The date check in `LandSurface.receive()` cannot detect such an offset with OASIS:
  `coupler_oasis.field_datetime()` derives the date from its own exchange counter, because
  OASIS does not report the time of an exchange.
* The unit Remo expects for the irrigation (written directly into `irrwr`) is not confirmed;
  C-CWatM sends m day⁻¹.
* `coupler_oasis` runs C-CWatM on one process, as the former interface did.

Per-model settings (ICON: `OWE_meth = T`, JSBACH unit factors, `experiments/settings_indus.ini`;
Remo: `OWE_meth = OWE`, Remo unit factors, `reference/oasis_remo/namcouple`) are therefore
configuration, not code.

## 3. ICON side: Python ComIn plugin

`comin_plugin/ccwatm_comin_plugin.py` (c-cwatm repository), loaded by ComIn's `python_adapter`
following ComIn's YAC example (`externals/comin/plugins/python_adapter/examples/yac_example.py`):

* at load time: `YAC.from_id(<ICON's YAC instance>)`, `predef_comp("icon_land")`;
* `EP_SECONDARY_CONSTRUCTOR`: access to the JSBACH/AES variables (names are options);
* `EP_ATM_CPL_DEFCOMP_AFTER`: fields on ICON's grid `icon_atmos_grid` with a land mask;
* `EP_ATM_TIMELOOP_END`: put all fields, then get the irrigation;
* `EP_ATM_MICROPHYSICS_AFTER` / `EP_ATM_PHYSICS_AFTER`: add the irrigation rate (per m² of land)
  to `prlr`, the liquid precipitation JSBACH takes its rain from, and remove it again after the
  physics. JSBACH has no irrigation input; this is the least invasive way to feed water into its
  soil water budget. It acts on the whole land part of a cell (not only the irrigated fraction).

ICON settings needed (no code change): `coupling_mode_nml: coupled_to_output = .true.`, which makes
ICON initialise YAC and call ComIn's coupling entry points without any coupled partner;
`comin_plugin_nml` for the plugin.

## 4. Build and environment issues solved

* **Python inside ICON and YAC.** YAC is linked statically into ICON. ComIn's design document
  (section YAC) describes how a plugin shares the host's YAC: the host exports `yac_*`, and the
  plugin's YAC symbols, left global, resolve to the host's copy. With the YAC Python bindings
  built by ICON this failed (`invalid yac_instance_id`) although `icon` exported its symbols:
  the uv Python of the venv (as recommended by YAC's Levante instructions) links every extension
  module with `-Wl,--exclude-libs,ALL`, which turned all YAC symbols in the bindings into local
  ones, so the bindings kept their own YAC. Solution without source changes: the `icon` binary
  exports all `yac_*`/`YAC_*` symbols (linker dynamic list; the system linker is too old for
  `--export-dynamic-symbol`) and a second variant of the bindings is linked *without* YAC
  (`setup/build_yac_python_host.sh`), so every YAC call of the plugin goes to ICON's YAC.
  Linking the regular bindings without `--exclude-libs` should work as well (their YAC symbols
  are then global) but was not tested in a run. C-CWatM (own process) uses the regular bindings
  of the same YAC version. The ComIn documentation was extended with this pitfall (ComIn branch
  `doc-yac-host-requirements`).
* **Build flags.** Passing `LDFLAGS` a second time to ICON's configure wrapper emptied the flags
  for the bundled CMake projects; the build script therefore patches a copy of
  `config/dkrz/levante.gcc` instead.
* **Python environment** per YAC's Levante instructions (uv Python 3.11, mpi4py/netCDF4/GDAL built
  against Levante's OpenMPI/netCDF/GDAL); the conda-based `python3` module has an MPICH-based
  mpi4py. The spack GDAL has no PCRaster driver, so the Indus mask was converted to GeoTIFF once.
* **Process failures** before YAC is initialised would leave the partner waiting forever; runs use
  `srun --kill-on-bad-exit=1` (ICON's mkexp default) and the coupling layer aborts the whole MPI
  job on any error after initialisation.

## 5. Experiment design and choices

* **Setup.** No ICON test case was provided, and ICON initial data at R2B4 exist only for
  1 January (and one August date without matching SST). January in the **Indus** basin has strong
  winter (Rabi) irrigation, so a signal is expected: ICON-AES/JSBACH R2B4 (`amip-aes-R2B4`,
  ~160 km), 1–31 January 2020; C-CWatM 5′ on the Indus mask of the CWatM input data
  (195×157 cells, 11,852 in the catchment). C-CWatM's water-use data end in 2010; it uses 2010
  (warning in the log).
* **Variants.** `ctrl` (ICON only), `oneway` (ICON → C-CWatM), `twoway` (with irrigation fed back),
  all with identical ICON configuration and decomposition (127 ranks).
* **Time step 2 min** instead of the standard 40 s: the 4 min of ICON's R2B4 checksuite (tested
  there for 6 h) blew up on day 2, also without coupling; 2 min was stable in 2-day tests and is
  2.3 times cheaper than 40 s (~2 h per 31-day run on one node).
* **Open-water evaporation from temperature.** JSBACH's potential evaporation — the first choice
  as open-water evaporation — averaged ~25 mm/day over the Indus in January (extremes beyond
  100 mm/day; realistic: 1–2 mm/day), because it is evaporation without any surface resistance
  over hot, dry land. C-CWatM therefore receives ICON's 2 m temperature and derives the
  open-water evaporation with its existing Hamon formula (`OWE_meth = T`), as it does for
  temperature read from files: ~1 mm/day (max. 3 mm/day) in the test run.
* **Groundwater recharge** is JSBACH's drainage from the bottom of the soil column (JSBACH has no
  groundwater store).

## Results

All three 31-day runs (1–31 January 2020) completed without problems (~1 h 40 min each on one
node; the coupled runs are only ~3 % slower than ICON alone). Figures and numbers are produced by
`analysis/analyse_coupling.py` (`docs/figures/`).

**The plugin is non-intrusive.** ICON's output of `ctrl` (no plugin, no C-CWatM) and `oneway`
(plugin sending to C-CWatM) is **bit-identical** for all 21 output variables.

**Two-way coupling** (C-CWatM's irrigation fed back into JSBACH) against one-way, averaged over
the 33 ICON cells lying mostly inside the Indus catchment (ICON: daily means 1–30 January;
C-CWatM: catchment totals 1–31 January):

| quantity | one-way | two-way | difference |
|---|---|---|---|
| root-zone soil water [mm] (Jan mean) | 160.6 | 168.9 | +8.24 |
| evapotranspiration [mm/day] (Jan mean) | 1.241 | 1.998 | +0.757 |
| latent heat flux, upward [W/m2] (Jan mean) | 38.22 | 59.95 | +21.7 |
| sensible heat flux, upward [W/m2] (Jan mean) | -25.03 | -32.04 | -7 |
| 2 m temperature [K] (Jan mean) | 283.7 | 281.6 | -2.09 |
| surface temperature [K] (Jan mean) | 282.9 | 280.5 | -2.41 |
| precipitation [mm/day] (Jan mean) | 2.677 | 3.009 | +0.332 |
| irrigation demand [km3/day] (Jan mean) | 4.253 | 1.596 | -2.66 |
| irrigation consumption [km3/day] (Jan mean) | 3.402 | 1.276 | -2.13 |
| irrigation withdrawal [km3/day] (Jan mean) | 4.253 | 1.596 | -2.66 |
| groundwater storage [km3] (Jan mean) | 1.561 | 1.731 | +0.169 |
| root-zone soil moisture received [-] (Jan mean) | 0.652 | 0.6768 | +0.0247 |
| outlet discharge [m3/s] (Jan mean) | 3772 | 4796 | +1.02e+03 |

![ICON time series](figures/icon_indus_timeseries.png)

![Difference maps](figures/icon_indus_difference_maps.png)

![C-CWatM time series](figures/ccwatm_indus_timeseries.png)

Interpretation:

* **Land–atmosphere response.** On average ~1.3 mm/day of irrigation water reaches the ICON
  catchment cells (up to ~5 mm/day in the irrigated plains of Punjab and Sindh; first days
  ~2.8 mm/day). The root-zone soil water rises by ~8 mm on average (up to 40 mm locally) instead
  of drying out as in the one-way run; evapotranspiration increases by 60 % (+0.76 mm/day,
  locally +3 mm/day), the latent heat flux by ~22 W/m², the sensible heat flux decreases, and the
  surface and 2 m temperatures fall by ~2 K on average and by up to 8 K in the most irrigated
  cells. This is the expected irrigation cooling; its magnitude reflects the large water amounts
  (see below) and the coarse grid.
* **Feedback on C-CWatM.** With wetter soils from ICON, C-CWatM's irrigation demand falls from
  4.3 to 1.6 km³/day (−62 %): the two-way coupling closes a strongly negative feedback loop. In
  the one-way run the demand keeps growing because ICON's soils keep drying (no irrigation in
  ICON). Less withdrawal and more runoff/drainage from the irrigated soils raise groundwater
  storage (+11 %) and river discharge (outlet: +27 % on average, +170 % at the end of January).
* **Precipitation** changes mostly outside the catchment (e.g. near 80° E, 25° N); with one
  realisation of one month these are dominated by internal variability and should not be
  interpreted.

Caveats of this first analysis:

* Single realisation, one month, R2B4 (~160 km): differences of single cells and days are not
  significant; the catchment-mean signals above are large compared with the day-to-day variability.
* The irrigation amounts are high: one-way C-CWatM consumes 3.4 km³/day (~105 km³ in January),
  two-way 1.3 km³/day (40 km³), whereas the irrigation water use of the Indus basin is of the
  order of 150–200 km³ per *year*. Reasons to check with the C-CWatM developers: the conversion of
  JSBACH's relative root-zone soil moisture to C-CWatM's relative saturation, January crop
  coefficients, and `limitAbstraction = False` (withdrawal equals demand; water availability does
  not limit irrigation). The irrigation routine being developed in parallel will change this.
* Irrigation is applied as rain on the entire land part of an ICON cell.
* The first ICON day is spin-up for both models (C-CWatM starts without initial state).

## Limitations and next steps

* OASIS path of the new layer is untested (no `pyoasis` available). The old offline OASIS
  scripts (`run_oasis_forcing_REMO.py` with `management_modules/coupling.py`,
  `run_oasis_dummy.py`, see section 2) are untested as well, and `run_oasis_dummy.py` does not
  run; they should be reconciled with `coupler_oasis` or removed.
* Remo coupling through the new layer: the one-day offset (C-CWatM's day d receives Remo's day
  d−1, see section 2) and the unit of the irrigation Remo expects need to be confirmed with the
  Remo/C-CWatM developers; an example settings block for Remo should be added once tested.
* **Where the irrigation enters ICON.** Exporting the land variables and receiving the irrigation at
  `EP_ATM_TIMELOOP_END` is appropriate: it comes after `jsbach_finish_timestep`, so the JSBACH
  values of the step are final. Applying the irrigation is a workaround, because AES has no entry
  point next to the land surface. The plugin adds it to `prlr` at `EP_ATM_MICROPHYSICS_AFTER` and
  removes it at `EP_ATM_PHYSICS_AFTER`, which causes three problems:
  1. The bracket covers much more than the land surface: radiation, TMX/VDF with JSBACH, carbon,
     ART and diagnostics (`src/atm_phy_aes/mo_aes_phy_main.f90`). Today only TMX/VDF reads `rsfl`
     in that interval, so the results are correct, but any future reader would silently see the
     irrigation.
  2. TMX passes `rsfl` to all surfaces (`tmx/mo_tmx_surface.f90`, `tmx/mo_vdf_sfc.f90`), so in
     coastal cells the irrigation also falls on the ocean and sea-ice parts; dividing by the land
     fraction in the plugin only approximates this.
  3. Inside JSBACH it is rain, not irrigation: it reaches all tiles equally (glacier, bare soil,
     every PFT) and passes through canopy interception and the Horton/Dunne runoff split
     (`update_surface_hydrology` in `externals/jsbach/src/hydrology/mo_hydro_interface.f90`).
     Real irrigation goes to the crop tiles and mostly infiltrates.

  Better locations, all of which need ICON or JSBACH source changes (out of scope for the sprint):
  * **Short term (small ICON change):** call ComIn's existing `EP_ATM_SURFACE_BEFORE`/`_AFTER`
    (and `EP_ATM_TURBULENCE_*`) in AES too, around the TMX/VDF block in `mo_aes_phy_main.f90`, as
    NWP already does (`src/atm_phy_nwp/mo_nh_interface_nwp.f90`). The plugin would then bracket
    only the surface scheme by changing two entry-point names; this solves problems 1 and 2.
  * **Physically correct (JSBACH change):** an explicit irrigation input in JSBACH (e.g.
    `hydro_irrigation`, kg m⁻² s⁻¹) that the hydrology adds as infiltration to the irrigated or
    crop tiles before `update_soil_hydrology`, bypassing interception. ComIn already exposes
    JSBACH variables, so the plugin would only write that variable (e.g. at `EP_ATM_PHYSICS_BEFORE`)
    and the add-and-remove trick on `prlr` would disappear. This solves all three problems and fits
    the irrigation routine the C-CWatM team develops; it should be agreed with the JSBACH/QUINCY
    developers.
  * **Generic alternative (ComIn and JSBACH change):** land entry points inside JSBACH, e.g.
    `EP_LND_HYDROLOGY_ENTER`/`_LEAVE` around the soil-hydrology task. JSBACH runs per block inside
    OpenMP loops, so these would be block-level entry points like ComIn's
    `EP_ATM_CONVECTION_ENTER`. More flexible for other land plugins, but more work than the
    irrigation input for this purpose alone.
* ICON R2B4 cells (~160 km) are coarse compared with the irrigated area; the target setup (R2B6,
  global C-CWatM) needs more ranks for C-CWatM or a parallel C-CWatM.
* C-CWatM's irrigation demand forced by ICON's soil moisture is high (see results); the
  conversion of ICON's root-zone soil moisture to C-CWatM's relative saturation should be checked
  with the C-CWatM developers.
* The C-CWatM developers' newer version (with `coupl_irri`) and the irrigation routine developed
  in parallel need to be merged with the `yac-coupling` branch.

## Licence

This repository follows the [REUSE](https://reuse.software) specification; every file states its
licence in an SPDX header or in `REUSE.toml`, and the licence texts are in `LICENSES/`:

* scripts, configurations, analysis code: BSD-3-Clause (as ICON and YAC);
* `experiments/settings_indus.ini`: GPL-3.0-or-later, because it is derived from C-CWatM's
  example settings file;
* documentation and figures: CC-BY-4.0.

The C-CWatM code including the coupling layer and the ComIn plugin is GPL-3.0-or-later (licence of
C-CWatM). Check with `reuse lint` (installed in the venv by `setup/make_venv.sh`).
