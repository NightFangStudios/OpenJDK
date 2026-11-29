#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only WITH Classpath-exception-2.0

# Compiler wrapper for the OpenJ9/OpenJDK iOS cross build.
# Usage (through the per-platform links in this folder):
#   <platform>-clang|<platform>-clang++  [clang args...]
# where <platform> is iphoneos or iphonesimulator.
#
# The OpenJDK and OMR build systems think they target macOS. This wrapper:
# - forces the iOS target triple (arm64-apple-ios17.0 or ...-simulator) and the iOS SDK as sysroot,
# - drops the macOS-only flags those build systems add (-mmacosx-version-min, a macOS -isysroot
#   or -iframework, the MAC_OS_X_VERSION_* defines, -target/-arch for another platform).
set -euo pipefail
name="$(basename "$0")"
case "$name" in
  iphoneos-*) sdk=iphoneos; triple="arm64-apple-ios${MB_IOS_MIN:-17.0}" ;;
  iphonesimulator-*) sdk=iphonesimulator; triple="arm64-apple-ios${MB_IOS_MIN:-17.0}-simulator" ;;
  *) echo "ios-cc.sh: call through iphoneos-clang or iphonesimulator-clang, not $name" >&2; exit 2 ;;
esac
case "$name" in
  *-clang++) tool=clang++ ;;
  *) tool=clang ;;
esac
sysroot_var="MB_SYSROOT_$sdk"
sysroot="${!sysroot_var:-}"
[ -n "$sysroot" ] || sysroot="$(xcrun --sdk "$sdk" --show-sdk-path)"

args=()
skip=0
for a in "$@"; do
  if [ "$skip" = 1 ]; then skip=0; continue; fi
  case "$a" in
    -mmacosx-version-min=*|-mmacos-version-min=*|--target=*|-DMAC_OS_X_VERSION_MIN_REQUIRED=*|-DMAC_OS_X_VERSION_MAX_ALLOWED=*) ;;
    -Wl,-macosx_version_min,*|-Wl,-platform_version,*) ;;
    -target|-isysroot|-arch) skip=1 ;;
    -iframework*MacOSX*.sdk*) ;;
    -F*MacOSX*.sdk*|-I*MacOSX*.sdk*|-L*MacOSX*.sdk*) ;;
    *) args+=("$a") ;;
  esac
done
exec xcrun --sdk "$sdk" "$tool" -target "$triple" -isysroot "$sysroot" ${args[@]+"${args[@]}"}
