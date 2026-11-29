#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only WITH Classpath-exception-2.0

# Cross build of OpenJ9 + OpenJDK 21 for iOS, interpreter only (no JIT, no AOT).
# Usage: build.sh iphonesimulator|iphoneos
# Output: $MB_JVM_WORK/build/<platform>  (needs the macOS build from build-macos.sh)
#
# How it works (Moonbite: docs/runtime/jvm-build.md):
# - OpenJDK is configured as a cross build to aarch64-apple-darwin (OpenJDK and OMR think the
#   target is macOS) with the iOS SDK as sysroot. toolchain/<platform>-clang[++] force the iOS
#   target triple and drop macOS-only flags.
# - Build tools (hookgen, tracegen, tracemerge, constgen) run as macOS binaries from a small
#   host-tools CMake build of OpenJ9 ($BUILD/hosttools) configured with exactly the target's VM
#   options (constgen's output depends on them: J9VMThread offsets differ with JFR off, for
#   example). The target build imports them (OMR_TOOLS_IMPORTFILE=toolchain/ImportHostTools.cmake)
#   and runs them through toolchain/run-build-tool.sh (OMR_EXE_LAUNCHER).
# - The macOS build (build-macos.sh) is the build JDK (javac, jlink and friends).
# - JIT/AOT off: OMR_COMPILER/OMR_JIT off (patch openj9-no-jit-option), the JIT glue modules off.
# - Only the modules the runtime needs are built (MB_MODULES), then packed as jmods into
#   $BUILD/mb-jmods; package.sh jlinks them.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
: "${MB_JVM_WORK:?source scripts/env.sh first}"
source "$HERE/versions.env"
JOBS="${JOBS:-4}"

PLATFORM="${1:-}"
case "$PLATFORM" in
  iphonesimulator|iphoneos) ;;
  *) echo "usage: $0 iphonesimulator|iphoneos" >&2; exit 2 ;;
esac

SRC="$MB_JVM_WORK/src"; OJDK="$SRC/openj9-openjdk-jdk21"
BOOT="$SRC/bootjdk/Contents/Home"
HOSTBUILD="$MB_JVM_WORK/build/macos"
BUILD_JDK="$HOSTBUILD/images/jdk"
BUILD="$MB_JVM_WORK/build/$PLATFORM"
TC="$HERE/toolchain"
HOST_TOOLS="$BUILD/hosttools/runtime"

# The compiler wrapper sets the target triple (and with it the minimum iOS version), but make doesn't see it
# as a dependency: when the wrapper or MB_IOS_MIN changes, start this platform's build over.
TOOLCHAIN_ID="$(cat "$TC/ios-cc.sh" | shasum -a 256 | cut -d' ' -f1) ${MB_IOS_MIN:-}"
if [ -d "$BUILD" ] && [ "$(cat "$BUILD/.toolchain-id" 2>/dev/null)" != "$TOOLCHAIN_ID" ]; then
  echo "build.sh: the toolchain changed, rebuilding $PLATFORM from scratch"
  rm -rf "$BUILD"
fi
mkdir -p "$BUILD"
echo "$TOOLCHAIN_ID" > "$BUILD/.toolchain-id"

"$HERE/fetch.sh" >/dev/null
[ -x "$BOOT/bin/java" ] || { echo "boot JDK missing at $BOOT" >&2; exit 1; }
[ -x "$BUILD_JDK/bin/java" ] && [ -f "$HOSTBUILD/toolchain.cmake" ] || {
  echo "macOS build missing or incomplete in $HOSTBUILD: run build-macos.sh first" >&2; exit 1; }

"$HERE/apply-patches.sh"
ln -sfn "$SRC/openj9" "$OJDK/openj9"
ln -sfn "$SRC/omr" "$OJDK/omr"
export FREEMARKER_JAR="$MB_JVM_WORK/downloads/freemarker-$FREEMARKER_VERSION.jar"

SYSROOT="$(xcrun --sdk "$PLATFORM" --show-sdk-path)"
export "MB_SYSROOT_$PLATFORM=$SYSROOT"

# The modules of the minimal java.home (docs/architecture.md).
MB_MODULES="${MB_MODULES:-java.base java.logging java.management java.net.http java.prefs java.sql java.transaction.xa java.xml jdk.charsets jdk.crypto.ec jdk.localedata jdk.net jdk.unsupported jdk.zipfs}"

# OpenJ9/OMR CMake options shared by the target and the host-tools build. The first group mirrors
# what closed/OpenJ9.gmk passes for this configure; the second leaves out the JIT.
VM_CMAKE_ARGS=(
  -C "$SRC/openj9/runtime/cmake/caches/osx_aarch64.cmake"
  -DBOOT_JDK="$BOOT" -DBUILD_ID=000000 -DJ9VM_OMR_DIR="$SRC/omr" -DJAVA_SPEC_VERSION=21
  -DOMR_DDR=false -DOMR_LINK_OPT=false -DOPENJ9_BUILD=true
  -DJ9VM_OPT_JFR=OFF -DJ9VM_OPT_JITSERVER=OFF -DJ9VM_OPT_SNAPSHOTS=OFF -DJ9VM_OPT_CUDA=OFF
  -DJ9VM_OPT_CRAC_SUPPORT=OFF -DJ9VM_OPT_CRIU_SUPPORT=OFF
  -DJ9VM_OPT_METHOD_HANDLE=OFF -DJ9VM_OPT_OPENJDK_METHODHANDLE=ON
  -DJ9VM_PROF_CONTINUATION_ALLOCATION=OFF -DOMR_WARNINGS_AS_ERRORS=OFF -DJ9VM_WARNINGS_AS_ERRORS=OFF
)
NOJIT_CMAKE_ARGS="-DOMR_COMPILER=OFF -DOMR_JITBUILDER=OFF -DOMR_TEST_COMPILER=OFF -DJ9VM_MODULE_J9JIT_VM=OFF"

# Host tools: macOS-native, same VM options.
mkdir -p "$BUILD/hosttools"
(
  cd "$BUILD/hosttools"
  [ -f CMakeCache.txt ] || cmake "${VM_CMAKE_ARGS[@]}" $NOJIT_CMAKE_ARGS -DOPENJ9_SHA=0 \
    -DCMAKE_TOOLCHAIN_FILE="$HOSTBUILD/toolchain.cmake" "$SRC/openj9" > cmake.log
  gmake -j"$JOBS" constgen hookgen tracegen tracemerge > make.log
) || { echo "host tools build failed: see $BUILD/hosttools/*.log" >&2; exit 1; }

EXTRA_CMAKE_ARGS="$NOJIT_CMAKE_ARGS"
EXTRA_CMAKE_ARGS+=" -DOMR_TOOLS_IMPORTFILE=$TC/ImportHostTools.cmake -DMB_HOST_TOOLS_DIR=$HOST_TOOLS"
EXTRA_CMAKE_ARGS+=" -DOMR_EXE_LAUNCHER=$TC/run-build-tool.sh"
EXTRA_CMAKE_ARGS+=" -DCMAKE_OSX_DEPLOYMENT_TARGET="
export MB_HOST_TOOLS_DIR="$HOST_TOOLS"

# --with-cups-include: configure insists on cups headers for any non-Windows target; only
# java.desktop uses them, which isn't built. The iOS SDK has none, so point at the macOS SDK's.
cd "$BUILD"
if [ ! -f spec.gmk ]; then
  bash "$OJDK/configure" \
    --openjdk-target=aarch64-apple-darwin \
    --with-sysroot="$SYSROOT" \
    --with-boot-jdk="$BOOT" \
    --with-build-jdk="$BUILD_JDK" \
    --with-jvm-variants=server \
    --with-debug-level=release \
    --with-noncompressedrefs \
    --with-openssl=no \
    --disable-ddr \
    --disable-jfr \
    --disable-warnings-as-errors \
    --disable-warnings-as-errors-omr \
    --disable-warnings-as-errors-openj9 \
    --with-native-debug-symbols=none \
    --with-version-opt=moonbite \
    --with-cups-include="$(xcrun --sdk macosx --show-sdk-path)/usr/include" \
    CC="$TC/$PLATFORM-clang" CXX="$TC/$PLATFORM-clang++" \
    OBJC="$TC/$PLATFORM-clang" OBJCXX="$TC/$PLATFORM-clang++" \
    BUILD_CC=/usr/bin/clang BUILD_CXX=/usr/bin/clang++
fi
[ "${MB_CONFIGURE_ONLY:-0}" = 1 ] && exit 0

# Build only the parts of the modules we need. The <module>-jmod targets can't be used:
# java.base-jmod depends on every module's jmod (for module hashes), including java.desktop.
mod_targets() {
  local m="$1" t="$m-java" k
  for k in Lib:libs Gendata:gendata Copy:copy; do
    if [ -f "$OJDK/make/modules/$m/${k%%:*}.gmk" ] || [ -f "$OJDK/closed/custom/modules/$m/${k%%:*}.gmk" ]; then
      t+=" $m-${k##*:}"
    fi
  done
  echo "$t"
}
TARGETS="${MB_TARGETS:-$(for m in $MB_MODULES; do printf '%s ' "$(mod_targets "$m")"; done)}"
start=$(date +%s)
# NO_JIT_PLATFORMS (closed/custom/modules/java.base/Copy.gmk): don't copy libj9jit29, there is none.
gmake -C "$BUILD" $TARGETS JOBS="$JOBS" EXTRA_CMAKE_ARGS="$EXTRA_CMAKE_ARGS" \
  NO_JIT_PLATFORMS=macosx_aarch64
echo "build time: $(( $(date +%s) - start )) s"

# jmods for package.sh's jlink, made the way make/CreateJmods.gmk makes them (without hashes).
SUP="$BUILD/support"; JMODS="$BUILD/mb-jmods"
VERSION_SHORT="$(sed -n 's/^VERSION_SHORT *:= *//p' "$BUILD/spec.gmk")"
rm -rf "$JMODS"; mkdir -p "$JMODS"
for m in $MB_MODULES; do
  args=(--module-version "$VERSION_SHORT" --target-platform macos-aarch64 --compress zip-6
    --exclude '**{_the.*,_*.marker*,*.diz,*.debuginfo,*.dSYM/**,*.dSYM}'
    --class-path "$BUILD/jdk/modules/$m")
  [ -d "$SUP/modules_libs/$m" ] && args+=(--libs "$SUP/modules_libs/$m")
  [ -d "$SUP/modules_conf/$m" ] && args+=(--config "$SUP/modules_conf/$m")
  [ -d "$SUP/modules_include/$m" ] && args+=(--header-files "$SUP/modules_include/$m")
  legal="$SUP/modules_legal/common"
  if [ -d "$SUP/modules_legal/$m" ]; then legal+=":$SUP/modules_legal/$m"; else
    for d in "$OJDK/src/$m"/{share,unix,macosx}/legal; do [ -d "$d" ] && legal+=":$d"; done
  fi
  "$BUILD_JDK/bin/jmod" create "${args[@]}" --legal-notices "$legal" "$JMODS/$m.jmod"
done
echo "jmods: $JMODS"
"$HERE/check-build.sh" "$PLATFORM"
