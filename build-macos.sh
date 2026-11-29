#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only WITH Classpath-exception-2.0

# Plain macOS arm64 build of the pinned OpenJ9 + OpenJDK 21 sources: the build JDK that the
# iOS cross builds (build.sh) use for javac, jmod and jlink.
# Output: $MB_JVM_WORK/build/macos
#
# OpenJ9 layout: openj9-openjdk-jdk21's configure expects the OpenJ9 and OMR sources at
# <openjdk>/openj9 and <openjdk>/omr. get_source.sh would git-clone them there; we symlink
# the extracted release archives instead (see fetch.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
: "${MB_JVM_WORK:?source scripts/env.sh first}"
source "$HERE/versions.env"
JOBS="${JOBS:-4}"

SRC="$MB_JVM_WORK/src"; OJDK="$SRC/openj9-openjdk-jdk21"
BOOT="$SRC/bootjdk/Contents/Home"
BUILD="$MB_JVM_WORK/build/macos"
"$HERE/fetch.sh" >/dev/null
[ -x "$BOOT/bin/java" ] || { echo "boot JDK missing at $BOOT" >&2; exit 1; }

[ -x "$HERE/apply-patches.sh" ] && "$HERE/apply-patches.sh"

ln -sfn "$SRC/openj9" "$OJDK/openj9"
ln -sfn "$SRC/omr" "$OJDK/omr"

# The build runs 'git rev-parse' for version strings; release archives have no .git.
# Those calls fail harmlessly (empty revision).
export FREEMARKER_JAR="$MB_JVM_WORK/downloads/freemarker-$FREEMARKER_VERSION.jar"

mkdir -p "$BUILD"
cd "$BUILD"
if [ ! -f spec.gmk ]; then
  # JIT stays on in this build: OpenJ9 has no configure switch for it.
  # Turning it off is done in the iOS build.
  bash "$OJDK/configure" \
    --with-boot-jdk="$BOOT" \
    --with-jvm-variants=server \
    --with-debug-level=release \
    --with-noncompressedrefs \
    --with-openssl=no \
    --disable-warnings-as-errors \
    --disable-warnings-as-errors-omr \
    --disable-warnings-as-errors-openj9 \
    --with-native-debug-symbols=none \
    --with-version-opt=moonbite
fi
start=$(date +%s)
gmake -C "$BUILD" images JOBS="$JOBS"
echo "build time: $(( $(date +%s) - start )) s"
"$BUILD/images/jdk/bin/java" -version
