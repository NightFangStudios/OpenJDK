# OpenJ9 for iOS

This repository is the corresponding source of the Java runtime inside Moonbite, an iOS app. Moonbite ships a modified build of [Eclipse OpenJ9](https://github.com/eclipse-openj9/openj9) and the OpenJDK 21 class library, both licensed under the GPL v2 with the Classpath Exception. That licence requires the source of the modified build to be available, and this repository is where it is. Each app release is tagged `v<version>`.

It contains Moonbite's patches (`patches/`), the pinned upstream versions (`versions.env`), and the scripts that fetch, patch, build and package the runtime. The upstream sources are the public release archives `versions.env` pins by URL and SHA-256; `fetch.sh` downloads and checks them. Should one disappear upstream, its archive is attached to the release.

Licence: GPL-2.0-only WITH Classpath-exception-2.0 ([`LICENSE`](LICENSE)). The patches keep the licences of the files they change.

## Building

A Mac with Apple silicon and Xcode, plus `brew install cmake ninja autoconf make python@3`.

```sh
export MB_JVM_WORK="$PWD/work"   # downloads, sources and builds go here
./fetch.sh                       # the pinned sources and boot JDK, checked against versions.env
./build-macos.sh                 # a macOS build, the build JDK of the iOS builds
./build.sh iphoneos              # the runtime for iOS devices (or iphonesimulator)
```

The builds are in `$MB_JVM_WORK/build/<platform>`.
