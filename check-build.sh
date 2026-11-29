#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only WITH Classpath-exception-2.0

# Check an iOS build: VM components and JDK native libraries exist, are built for the right
# platform, and there is no JIT library. Usage: check-build.sh iphonesimulator|iphoneos
set -euo pipefail
: "${MB_JVM_WORK:?source scripts/env.sh first}"
PLATFORM="$1"
BUILD="$MB_JVM_WORK/build/$PLATFORM"
case "$PLATFORM" in
  iphoneos) want=IOS ;;
  iphonesimulator) want=IOSSIMULATOR ;;
  *) echo "usage: $0 iphonesimulator|iphoneos" >&2; exit 2 ;;
esac
LIB="$BUILD/support/modules_libs/java.base"
fail=0
need() { [ -f "$1" ] || { echo "MISSING $1"; fail=1; }; }
# OpenJ9 components (java.base/lib/default for non-compressed refs) and JDK libraries.
for c in j9vm29 j9gc29 j9thr29 j9prt29 j9hookable29 j9zlib29 j9dmp29 j9trc29 j9vrb29 omrsig jclse29 j9jnichk29 j9vmchk29 j9gcchk29 j9jvmti29; do
  need "$LIB/default/lib$c.dylib"
done
need "$LIB/default/libjvm.dylib"
for l in java zip jimage net nio jsig verify; do need "$LIB/lib$l.dylib"; done
for m in java.prefs:prefs java.management:management jdk.net:extnet; do
  mod="${m%%:*}"; l="${m##*:}"
  [ -d "$BUILD/support/modules_libs/$mod" ] && need "$BUILD/support/modules_libs/$mod/lib$l.dylib"
done
if find "$BUILD" -name 'libj9jit*' | grep -q .; then echo "FAIL: JIT library present"; find "$BUILD" -name 'libj9jit*'; fail=1; fi
# The host tools (constgen) must have been built with exactly the target's VM options.
flags() { grep -E '^(J9VM|OMR)_[A-Z0-9_]*:BOOL' "$1" | sort; }
if ! diff <(flags "$BUILD/hosttools/CMakeCache.txt") <(flags "$BUILD/vm/CMakeCache.txt"); then
  echo "FAIL: host tools and target VM options differ"; fail=1
fi
# The assembler constants the target was built with must match what the host constgen prints.
cg="$BUILD/constgen-check"; rm -rf "$cg"; mkdir -p "$cg/oti"
( cd "$cg" && "$BUILD/hosttools/runtime/constgen" >/dev/null )
for f in jilconsts.inc jilvalues.m4; do
  cmp -s "$cg/oti/$f" "$BUILD/vm/runtime/oti/$f" || { echo "FAIL: $f differs from the host constgen output"; fail=1; }
done
# Platform of every dylib.
while IFS= read -r f; do
  p="$(xcrun vtool -show-build "$f" 2>/dev/null | awk '/platform/ {print $2; exit}')"
  [ "$p" = "$want" ] || { echo "WRONG PLATFORM ($p) $f"; fail=1; }
done < <(find "$BUILD/support/modules_libs" -name '*.dylib' -not -path '*.dSYM/*')
n="$(find "$BUILD/support/modules_libs" -name '*.dylib' -not -path '*.dSYM/*' | wc -l | tr -d ' ')"
echo "dylibs: $n, total $(du -shc $(find "$BUILD/support/modules_libs" -name '*.dylib' -not -path '*.dSYM/*') | tail -1 | cut -f1)"
[ "$fail" = 0 ] && echo "check-build ok ($PLATFORM)" || { echo "check-build FAILED ($PLATFORM)"; exit 1; }
