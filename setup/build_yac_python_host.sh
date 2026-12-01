#!/bin/bash

# SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)
#
# SPDX-License-Identifier: BSD-3-Clause

# Build the "host" variant of YAC's Python bindings for use INSIDE the ICON process (the ComIn
# plugin). The regular bindings (externals/yac/python) contain a private, hidden copy of YAC,
# so they cannot see ICON's YAC instance (error "invalid yac_instance_id"). This variant links
# the same compiled bindings (yac_pyx.o) without the YAC libraries: all yac_*/YAC_* symbols are
# resolved at load time from the icon binary, which exports them (setup/yac_dynamic_list.txt).
# Outside ICON (e.g. C-CWatM's own process) the regular bindings must be used.
# Usage: setup/build_yac_python_host.sh   (after the ICON build)
set -euo pipefail
SPRINT_ROOT=${SPRINT_ROOT:-/work/k20200/k202077/natesm_sprint_ccwatm}
# shellcheck disable=SC1091
source "${SPRINT_ROOT}/setup/env.sh" > /dev/null
src="${ICON_BUILD}/externals/yac/python"
dst="${ICON_BUILD}/externals/yac/python_host"
ext=$(cd "${src}/yac" && ls _yac.*.so)
mkdir -p "${dst}/yac"
cp "${src}/yac/__init__.py" "${dst}/yac/"
mpicc -shared -o "${dst}/yac/${ext}" "${src}/yac_pyx.o"
# every YAC symbol the bindings need must be exported by icon
missing=$(comm -23 \
  <(nm -u "${dst}/yac/${ext}" | awk '{print $2}' | grep -i '^yac_' | sort -u) \
  <(nm -D --defined-only "${ICON_BUILD}/bin/icon" | awk '{print $3}' | grep -i '^yac_' | sort -u))
if [ -n "${missing}" ]; then
  echo "icon does not export: ${missing}" >&2
  exit 1
fi
echo "built ${dst}/yac/${ext}"
