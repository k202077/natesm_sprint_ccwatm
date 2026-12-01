<!--
SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)

SPDX-License-Identifier: CC-BY-4.0
-->

# NatESM sprint: coupling ICON-Land and C-CWatM with YAC

Set-up, experiments, tests, analysis and documentation of the NatESM sprint *Implementing a YAC
coupling between ICON-Land and C-CWatM for representing water management*.

The atmosphere model ICON-AES with the land component JSBACH is coupled through
[YAC](https://dkrz-sw.gitlab-pages.dkrz.de/yac/) to the socio-hydrological model
[C-CWatM](https://github.com/UWaRes/c-cwatm):

* **ICON → C-CWatM** (daily): runoff, drainage, root-zone soil moisture and 2 m air temperature
  (from which C-CWatM computes open-water evaporation);
* **C-CWatM → ICON**: irrigation water, applied by ICON as additional rain on land.

ICON's source code is not changed. Everything ICON needs is a Python
[ComIn](https://gitlab.dkrz.de/icon-comin/comin) plugin that lives in the C-CWatM repository,
next to C-CWatM's new coupling layer.

A 31-day run (January 2020; ICON-AES/JSBACH R2B4 with C-CWatM 5′ over the Indus basin) was
performed uncoupled, one-way and two-way. The results are in
[docs/implementation.md](docs/implementation.md#results).

## Repositories

| repository | content |
|---|---|
| this repository | environment, ICON build, experiment configuration, tests, analysis, documentation |
| [k202077/c-cwatm](https://github.com/k202077/c-cwatm/tree/yac-coupling), branch `yac-coupling` | C-CWatM coupling layer (`cwatm/coupling/`), ComIn plugin for ICON (`comin_plugin/`), offline YAC forcing component (`run_yac_forcing.py`); fork of [UWaRes/c-cwatm](https://github.com/UWaRes/c-cwatm) |
| [ICON](https://gitlab.dkrz.de/icon/icon) | unmodified; built with ComIn and YAC's Python bindings |

## Layout

| path | content |
|---|---|
| [`setup/`](setup) | `env.sh` (source first: modules, venv, paths), Python venv, ICON build, YAC Python bindings for use inside ICON, Indus mask preparation |
| [`experiments/`](experiments) | mkexp configuration (variants `ctrl`, `oneway`, `twoway`), YAC coupling configurations, C-CWatM settings and launcher |
| [`tests/`](tests) | standalone C-CWatM regression test, C-CWatM coupled via YAC to an offline forcing component, output comparison |
| [`analysis/`](analysis) | analysis of the coupled runs; writes figures and summary to `docs/figures/` |
| [`docs/`](docs) | [`implementation.md`](docs/implementation.md) (what was done, choices, results), [`reproduce.md`](docs/reproduce.md) (step-by-step guide) |

## Getting started

The runs were made on Levante (DKRZ). [docs/reproduce.md](docs/reproduce.md) gives the full
command sequence. In short:

```bash
git clone git@github.com:k202077/natesm_sprint_ccwatm.git
git clone -b yac-coupling git@github.com:k202077/c-cwatm.git
source natesm_sprint_ccwatm/setup/env.sh    # adjust the paths and the account first
```

After that come the venv (`setup/make_venv.sh`), the ICON build (`setup/build_icon.sbatch`), the
experiments (mkexp with `experiments/ccwatm_indus.config`) and the analysis
(`analysis/analyse_coupling.py`).

## Licence

The repository follows the [REUSE](https://reuse.software) specification. Each file states its
licence in an SPDX header or in [`REUSE.toml`](REUSE.toml); the licence texts are in
[`LICENSES/`](LICENSES).

* Scripts, configurations and analysis code: BSD-3-Clause.
* `experiments/settings_indus.ini`: GPL-3.0-or-later (derived from C-CWatM's example settings).
* Documentation and figures: CC-BY-4.0.

Copyright Deutsches Klimarechenzentrum GmbH (DKRZ). Check with `reuse lint`.
