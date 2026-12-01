#!/bin/bash

# SPDX-FileCopyrightText: 2026 Deutsches Klimarechenzentrum GmbH (DKRZ)
#
# SPDX-License-Identifier: BSD-3-Clause

# Build the "host" variant of YAC's Python bindings for use INSIDE the ICON process (the ComIn
# plugin). ComIn's recipe for sharing the host's YAC (design document, section YAC) is to export
# yac_* from the host and keep the plugin's YAC symbols global, so that they resolve to the
# host's copy. The regular bindings (externals/yac/python) are linked with the interpreter's
# LDSHARED, which for the uv Python of the sprint venv contains -Wl,--exclude-libs,ALL: all
# symbols taken from the static YAC libraries become local, the bindings keep their own YAC and
# fail inside ICON with "invalid yac_instance_id". This variant links the same compiled bindings
# (yac_pyx.o) without the YAC libraries: all yac_*/YAC_* symbols are resolved at load time from
# the icon binary, which exports them (setup/yac_dynamic_list.txt). (Alternative, not tested in
# the sprint: link the regular bindings with an LDSHARED without --exclude-libs.)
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
