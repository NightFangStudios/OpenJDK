#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only WITH Classpath-exception-2.0

# Download, verify (SHA-256) and extract the pinned OpenJ9 sources and boot JDK.
# Everything goes into $MB_JVM_WORK (tmp/jvm-ios). Idempotent.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
: "${MB_JVM_WORK:?source scripts/env.sh first}"
# shellcheck disable=SC1091
source "$HERE/versions.env"

DL="$MB_JVM_WORK/downloads"; SRC="$MB_JVM_WORK/src"
mkdir -p "$DL" "$SRC"

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

fetch() { # file url sha256
  local f="$DL/$1" url="$2" want="$3" i
  if [ -f "$f" ] && [ -n "$want" ] && [ "$(sha "$f")" = "$want" ]; then
    echo "ok (cached): $1"; return
  fi
  if [ -f "$f" ] && [ -n "$want" ]; then echo "bad hash, re-downloading: $1"; rm -f "$f"; fi
  for i in 1 2 3 4 5 6; do
    if curl -fL --retry 2 -sS -o "$f.part" "$url"; then mv "$f.part" "$f"; break; fi
    echo "download failed ($i/6): $url" >&2; rm -f "$f.part"; sleep $((i * 10))
  done
  [ -f "$f" ] || { echo "giving up on $url" >&2; exit 1; }
  local got; got="$(sha "$f")"
  if [ -z "$want" ]; then
    echo "RECORD in versions.env: $1 sha256=$got"; return
  fi
  [ "$got" = "$want" ] || { echo "SHA-256 mismatch for $1: got $got, want $want" >&2; exit 1; }
  echo "ok (downloaded): $1"
}

verify_only() { # file sha
  local got; got="$(sha "$DL/$1")"
  [ "$got" = "$2" ] || { echo "SHA-256 mismatch for $1: got $got, want $2" >&2; exit 1; }
}

fetch "$OPENJ9_FILE"  "$OPENJ9_URL"  "$OPENJ9_SHA256"
fetch "$OMR_FILE"     "$OMR_URL"     "$OMR_SHA256"
fetch "$OPENJDK_FILE" "$OPENJDK_URL" "$OPENJDK_SHA256"
fetch "$BOOTJDK_FILE" "$BOOTJDK_URL" "$BOOTJDK_SHA256"
JAR="freemarker-$FREEMARKER_VERSION.jar"
fetch "$JAR" "$FREEMARKER_URL" "$FREEMARKER_SHA256"

# extract <archive> <dest dir> <stamp>; the archive's top folder is stripped.
extract() {
  local file="$1" dest="$2" sha="$3"
  if [ -f "$dest/.extracted-$sha" ]; then echo "ok (extracted): $dest"; return; fi
  rm -rf "$dest"; mkdir -p "$dest"
  tar -xzf "$DL/$file" -C "$dest" --strip-components=1
  touch "$dest/.extracted-$sha"
  echo "extracted: $dest"
}
extract "$OPENJDK_FILE" "$SRC/openj9-openjdk-jdk21" "$OPENJDK_SHA256"
extract "$OPENJ9_FILE"  "$SRC/openj9"               "$OPENJ9_SHA256"
extract "$OMR_FILE"     "$SRC/omr"                  "$OMR_SHA256"

# Boot JDK: the Semeru tarball contains jdk-21.x.y+z/Contents/Home (macOS layout).
BOOT="$SRC/bootjdk"
if [ ! -f "$BOOT/.extracted-$BOOTJDK_SHA256" ]; then
  rm -rf "$BOOT"; mkdir -p "$BOOT"
  tar -xzf "$DL/$BOOTJDK_FILE" -C "$BOOT" --strip-components=1
  touch "$BOOT/.extracted-$BOOTJDK_SHA256"
fi
echo "boot JDK: $BOOT"; ls "$BOOT" | head
