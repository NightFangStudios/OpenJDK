#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only WITH Classpath-exception-2.0

# Package the iOS builds for the app (docs/architecture.md).
# Usage: package.sh [iphonesimulator] [iphoneos]   (default: every platform that has been built)
# Output: third_party/embedded/ (gitignored)
#   jre/                     jlinked java.home without native libraries, legal/ kept
#   jre/lib/moonbite.options VM options
#   Frameworks/<name>.xcframework   one per native library (strategy b), with a slice per platform
#   runtime.xcconfig         settings for the Xcode target
#   include/                 jni.h and jni_md.h, for the shim
#   licenses/                OpenJ9, OMR, OpenJDK, libffi and zlib notices
#   host/moonbite-host.jar   the extension host (runtime/host :host-ios:hostJar, built here unless
#                            MB_HOST_JAR names a jar to use)
#
# Each lib<name>.dylib of java.home becomes <name>.framework/<name>, install name
# @rpath/<name>.framework/<name>, its dependencies rewritten the same way. The VM finds
# them through the omrmbframework.h hooks (patches omr-ios-framework-paths and
# openj9-ios-framework-paths): java.home stays <App>.app/jre.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
: "${MB_JVM_WORK:?source scripts/env.sh first}"
ROOT="$(cd "$HERE/../.." && pwd)"
OUT="${MB_EMBEDDED_DIR:-$ROOT/third_party/embedded}"
BUILD_JDK="$MB_JVM_WORK/build/macos/images/jdk"
SRC="$MB_JVM_WORK/src"
STAGE="$MB_JVM_WORK/package"
MODULES="java.base,java.logging,java.management,java.net.http,java.prefs,java.sql,java.transaction.xa,java.xml,jdk.charsets,jdk.crypto.ec,jdk.localedata,jdk.net,jdk.unsupported,jdk.zipfs"

platforms=("$@")
if [ ${#platforms[@]} = 0 ]; then
  for p in iphonesimulator iphoneos; do [ -d "$MB_JVM_WORK/build/$p/mb-jmods" ] && platforms+=("$p"); done
fi
[ ${#platforms[@]} -gt 0 ] || { echo "nothing built: run build.sh first" >&2; exit 1; }

rm -rf "$STAGE"; mkdir -p "$STAGE"
for p in "${platforms[@]}"; do
  jmods="$MB_JVM_WORK/build/$p/mb-jmods"
  [ -f "$jmods/java.base.jmod" ] || { echo "no jmods for $p: run build.sh $p" >&2; exit 1; }
  "$BUILD_JDK/bin/jlink" --module-path "$jmods" --add-modules "$MODULES" \
    --output "$STAGE/$p/jre" --no-header-files --no-man-pages --compress zip-0
  # Native libraries -> frameworks. lib/server and lib/j9vm hold the libjvm redirector and
  # copies of libjsig, which the app doesn't use (the shim loads lib/default/libjvm directly).
  jre="$STAGE/$p/jre"
  rm -rf "$jre/lib/server" "$jre/lib/j9vm" "$jre/lib/libjsig.dylib" "$jre/bin" "$jre/lib/jrt-fs.jar"
  fw="$STAGE/$p/Frameworks"; mkdir -p "$fw"
  libs=()
  while IFS= read -r f; do libs+=("$f"); done < <(find "$jre/lib" -name 'lib*.dylib' | sort)
  names=()
  for f in "${libs[@]}"; do
    b="$(basename "$f" .dylib)"; n="${b#lib}"
    [ -d "$fw/$n.framework" ] && { echo "duplicate library name $n ($f)" >&2; exit 1; }
    names+=("$n")
    mkdir -p "$fw/$n.framework"
    mv "$f" "$fw/$n.framework/$n"
  done
  case "$p" in iphoneos) plat=iPhoneOS ;; *) plat=iPhoneSimulator ;; esac
  for n in "${names[@]}"; do
    bin="$fw/$n.framework/$n"
    args=(-id "@rpath/$n.framework/$n")
    while IFS= read -r dep; do
      d="$(basename "$dep" .dylib)"; d="${d#lib}"
      args+=(-change "$dep" "@rpath/$d.framework/$d")
    done < <(otool -L "$bin" | awk 'NR>1 && $1 ~ /^@rpath\/lib.*\.dylib$/ {print $1}')
    install_name_tool "${args[@]}" "$bin" 2>/dev/null
    for r in $(otool -l "$bin" | awk '/cmd LC_RPATH/ {getline; getline; print $2}'); do
      install_name_tool -delete_rpath "$r" "$bin" 2>/dev/null
    done
    install_name_tool -add_rpath @loader_path/.. "$bin" 2>/dev/null
    cat > "$fw/$n.framework/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>$n</string>
  <key>CFBundleIdentifier</key><string>moonbite.runtime.$n</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$n</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>21.0.13</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>$plat</string></array>
  <key>MinimumOSVersion</key><string>17.0</string>
</dict>
</plist>
PLIST
    codesign --force --sign - --timestamp=none "$fw/$n.framework" >/dev/null 2>&1
  done
  echo "$p: ${#names[@]} frameworks"
done

# Assemble third_party/embedded.
rm -rf "$OUT"; mkdir -p "$OUT/Frameworks" "$OUT/licenses" "$OUT/host" "$OUT/include"
cp "$BUILD_JDK/include/jni.h" "$BUILD_JDK/include/darwin/jni_md.h" "$OUT/include/"
first="${platforms[0]}"
cp -R "$STAGE/$first/jre" "$OUT/jre"
for p in "${platforms[@]:1}"; do
  # Apart from the native libraries the jre must be the same for every platform (same files,
  # same class image; the .properties files differ only in a generated timestamp comment).
  if ! diff <(cd "$STAGE/$first/jre" && find . | sort) <(cd "$STAGE/$p/jre" && find . | sort) >&2 \
    || ! cmp "$STAGE/$first/jre/lib/modules" "$STAGE/$p/jre/lib/modules"; then
    echo "jre differs between $first and $p" >&2; exit 1
  fi
done
cp "$ROOT/runtime/jvm-ios/moonbite.options" "$OUT/jre/lib/moonbite.options"
for n in $(ls "$STAGE/$first/Frameworks" | sed 's/\.framework$//'); do
  args=()
  for p in "${platforms[@]}"; do args+=(-framework "$STAGE/$p/Frameworks/$n.framework"); done
  xcodebuild -create-xcframework "${args[@]}" -output "$OUT/Frameworks/$n.xcframework" >/dev/null
done
{
  echo "// Generated by third_party/openjdk/package.sh. Link and embed settings for Moonbite Runtime."
  echo "// Embed (and sign) every Frameworks/*.xcframework; nothing needs to link them: the shim"
  echo "// dlopen()s jvm.framework when the runtime starts. Copy jre/ into the app as \"jre\"."
  echo "LD_RUNPATH_SEARCH_PATHS = \$(inherited) @executable_path/Frameworks"
  echo "MB_RUNTIME_FRAMEWORKS = $(ls "$OUT/Frameworks" | tr '\n' ' ')"
} > "$OUT/runtime.xcconfig"
cp "$SRC/openj9/LICENSE" "$OUT/licenses/OpenJ9-LICENSE"
cp "$SRC/omr/LICENSE" "$OUT/licenses/OMR-LICENSE"
cp "$SRC/openj9-openjdk-jdk21/LICENSE" "$OUT/licenses/OpenJDK-LICENSE"
cp "$SRC/openj9-openjdk-jdk21/ASSEMBLY_EXCEPTION" "$OUT/licenses/OpenJDK-ASSEMBLY_EXCEPTION"
cp "$SRC/openj9/runtime/libffi/about.html" "$OUT/licenses/libffi-about.html"
z="$(find "$OUT/jre/legal" -name zlib.md | head -1)"; [ -n "$z" ] && cp "$z" "$OUT/licenses/zlib.md"
HOST_JAR="${MB_HOST_JAR:-}"
if [ -z "$HOST_JAR" ]; then
  (cd "$ROOT/runtime/host" && ./gradlew -q :host-ios:hostJar)
  HOST_JAR="$ROOT/runtime/host/host-ios/build/dist/moonbite-host.jar"
fi
cp "$HOST_JAR" "$OUT/host/moonbite-host.jar"
echo "packaged ${platforms[*]} into $OUT"
du -sh "$OUT/jre" "$OUT/Frameworks" "$OUT/host"
