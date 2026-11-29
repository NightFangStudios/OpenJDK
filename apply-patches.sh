#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only WITH Classpath-exception-2.0

# Apply patches/*.patch to the extracted sources in $MB_JVM_WORK/src. Idempotent.
#
# Patch naming: <tree>-<topic>.patch, where <tree> is one of
#   openjdk -> src/openj9-openjdk-jdk21
#   openj9  -> src/openj9
#   omr     -> src/omr
# Each patch is a unified diff with a/ b/ prefixes (applied with -p1), preceded by a header
# (lines before the first "diff"/"---") saying why it exists. A patch that is already applied
# (it reverses cleanly) is skipped; a patch that neither applies nor reverses fails the script.
# A copy of each applied patch is kept in <tree>/.mb-patches/, so a patch edited after it was applied
# is swapped in: the old version is reversed first, then the new one applied.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
: "${MB_JVM_WORK:?source scripts/env.sh first}"
SRC="$MB_JVM_WORK/src"
shopt -s nullglob
for p in "$HERE"/patches/*.patch; do
  base="$(basename "$p")"
  case "$base" in
    openjdk-*) dir="$SRC/openj9-openjdk-jdk21" ;;
    openj9-*) dir="$SRC/openj9" ;;
    omr-*) dir="$SRC/omr" ;;
    *) echo "apply-patches: unknown tree for $base" >&2; exit 1 ;;
  esac
  applied="$dir/.mb-patches/$base"
  if [ -f "$applied" ] && ! cmp -s "$applied" "$p" &&
    patch -d "$dir" -p1 -R -s -f --dry-run < "$applied" >/dev/null 2>&1; then
    patch -d "$dir" -p1 -R -s -f < "$applied"
    rm "$applied"
    echo "reversed the earlier version of $base"
  fi
  mkdir -p "$dir/.mb-patches"
  if patch -d "$dir" -p1 -R -s -f --dry-run < "$p" >/dev/null 2>&1; then
    cp "$p" "$applied"
    echo "already applied: $base"
  elif patch -d "$dir" -p1 -N -s -f --dry-run < "$p" >/dev/null 2>&1; then
    patch -d "$dir" -p1 -N -s -f < "$p"
    cp "$p" "$applied"
    echo "applied: $base"
  else
    echo "apply-patches: $base neither applies nor is already applied" >&2
    patch -d "$dir" -p1 -N -f --dry-run < "$p" >&2 || true
    exit 1
  fi
done
