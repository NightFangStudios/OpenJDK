#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only WITH Classpath-exception-2.0

# OMR_EXE_LAUNCHER for the iOS cross builds.
# Usage: run-build-tool.sh <path of the tool as built for the target> [args...]
# The host tools are taken from $MB_HOST_TOOLS_DIR, exported by build.sh. (An argument in
# OMR_EXE_LAUNCHER isn't possible: OpenJ9.gmk passes CMake options through a shell, which splits
# CMake lists at the ";".)
#
# OMR and OpenJ9 run tools they build (hookgen, tracegen, tracemerge, constgen) during the build.
# The iOS-built copies can't run on the Mac, so run the macOS copy of the same tool from the
# host-tools build (build.sh), which uses the same sources and VM options as the target.
set -euo pipefail
dir="${MB_HOST_TOOLS_DIR:?set by build.sh}"
tool="$(basename "$1")"; shift
[ -x "$dir/$tool" ] || { echo "run-build-tool: no host build of $tool in $dir" >&2; exit 1; }
exec "$dir/$tool" "$@"
