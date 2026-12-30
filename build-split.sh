#!/bin/bash
# Split-arch builds for pathp (pathcop + adbpull + adbpush + dnsgate + arm64 byper).
# arm64 floor 11.0 = first macOS on Apple Silicon. x86_64 floor 11.0 =
# Big Sur runs Intel Macs back to 2013, and 11.0 is the lowest version
# with SF Symbols and UniformTypeIdentifiers.
set -euo pipefail
cd "$(dirname "$0")"
SDK=$(xcrun --show-sdk-path)

build_one() {
  ARCH=$1     # arm64 | x86_64
  MINVER=$2   # 11.0
  OUT=$3      # pathp-arm.app | pathp-intel.app
  TARGET="${ARCH}-apple-macos${MINVER}"
  echo "==> ${ARCH} (macOS ${MINVER}+) -> ${OUT}"
  rm -rf "build-${ARCH}" "${OUT}"
  mkdir -p "build-${ARCH}" "build-${ARCH}/src"

  cp Sources/Ext/FinderSync.swift "build-${ARCH}/src/"
  cp Sources/App/main.swift "build-${ARCH}/src/main.swift"
  mkdir -p "build-${ARCH}/src/Core" \
    "build-${ARCH}/src/Shared/Adb" \
    "build-${ARCH}/src/Modules/Pathcop" \
    "build-${ARCH}/src/Modules/AdbPull" \
    "build-${ARCH}/src/Modules/AdbPush" \
    "build-${ARCH}/src/Modules/Byper" \
    "build-${ARCH}/src/Modules/Config" \
    "build-${ARCH}/src/Modules/DnsGate" \
    "build-${ARCH}/src/Modules/Squares" \
    "build-${ARCH}/src/Modules/Papers" \
    "build-${ARCH}/src/Modules/TextExt"
  cp Sources/App/Core/*.swift "build-${ARCH}/src/Core/"
  cp Sources/App/Shared/Adb/*.swift "build-${ARCH}/src/Shared/Adb/"
  cp Sources/App/Modules/Pathcop/*.swift "build-${ARCH}/src/Modules/Pathcop/"
  cp Sources/App/Modules/AdbPull/*.swift "build-${ARCH}/src/Modules/AdbPull/"
  cp Sources/App/Modules/AdbPush/*.swift "build-${ARCH}/src/Modules/AdbPush/"
  cp Sources/App/Modules/Byper/*.swift "build-${ARCH}/src/Modules/Byper/"
  cp Sources/App/Modules/Config/*.swift "build-${ARCH}/src/Modules/Config/"
  cp Sources/App/Modules/DnsGate/*.swift "build-${ARCH}/src/Modules/DnsGate/"
  cp Sources/App/Modules/Squares/*.swift "build-${ARCH}/src/Modules/Squares/"
  cp Sources/App/Modules/Papers/*.swift "build-${ARCH}/src/Modules/Papers/"
  cp Sources/App/Modules/TextExt/*.swift "build-${ARCH}/src/Modules/TextExt/"

  swiftc -target "$TARGET" -sdk "$SDK" -O -parse-as-library -module-name pathpExtension \
    -emit-object -o "build-${ARCH}/FinderSync.o" \
    "build-${ARCH}/src/FinderSync.swift"

  clang -target "$TARGET" -isysroot "$SDK" -O2 -c \
    -o "build-${ARCH}/extmain.o" Sources/Ext/main.m

  swiftc -target "$TARGET" -sdk "$SDK" -O \
    -o "build-${ARCH}/pathext" \
    "build-${ARCH}/FinderSync.o" "build-${ARCH}/extmain.o" \
    -framework Cocoa -framework FinderSync

  EXTRA_SWIFT_SOURCES=()
  EXTRA_FRAMEWORKS=()
  if [ "$ARCH" = "arm64" ]; then
    BYPER_VERSION=$(python3 -c 'import json; print(json.load(open("Vendor/byper/UPSTREAM.json"))["tag"])')
    echo "==> byper CLI + helper (${TARGET}, ${BYPER_VERSION})"
    clang -target "$TARGET" -isysroot "$SDK" -O3 -std=c11 -fobjc-arc \
      -Wno-unguarded-availability-new \
      -DBYPER_VERSION="\"${BYPER_VERSION}\"" \
      -I Vendor/byper/src \
      Vendor/byper/src/*.c Vendor/byper/src/*.m \
      -framework IOKit -framework CoreFoundation -framework Foundation -framework CoreGraphics \
      -o "build-${ARCH}/byper"
    clang -target "$TARGET" -isysroot "$SDK" -O3 -std=c11 -fobjc-arc \
      Vendor/byper/src/app/install_helper.c \
      -o "build-${ARCH}/byper-cli-installer"
    mkdir -p "build-${ARCH}/src/VendorByper"
    for f in Vendor/byper/src/app/*.swift; do
      [ "$(basename "$f")" = "AppDelegate.swift" ] && continue
      cp "$f" "build-${ARCH}/src/VendorByper/"
    done
    for f in "build-${ARCH}/src/VendorByper/"*.swift; do
      EXTRA_SWIFT_SOURCES+=("$f")
    done
    EXTRA_FRAMEWORKS=(
      -framework SwiftUI
      -framework IOKit
      -Xlinker -weak_framework -Xlinker AppIntents
      -framework Security
      -framework Combine
    )
  fi


  GO_BIN=$(command -v go || echo /opt/homebrew/bin/go)
  if [ ! -x "$GO_BIN" ]; then
    echo "ERROR: go toolchain required to build cfwarpd" >&2
    exit 1
  fi
  GOARCH="arm64"
  [ "$ARCH" = "x86_64" ] && GOARCH="amd64"
  echo "==> cfwarpd daemon (darwin/${GOARCH})"
  (cd Vendor/cfwarpd && CGO_ENABLED=0 GOOS=darwin GOARCH="$GOARCH" "$GO_BIN" build -ldflags="-s -w" -o "../../build-${ARCH}/cfwarpd" ./cmd/cfwarpd)

  echo "==> dnsgate daemon installer (${TARGET})"
  clang -target "$TARGET" -isysroot "$SDK" -O2 -Wall -Wextra \
    Sources/App/Modules/DnsGate/dnsgate-daemon-installer.c \
    -o "build-${ARCH}/dnsgate-daemon-installer"

  swiftc -target "$TARGET" -sdk "$SDK" -O -module-name pathp \
    -o "build-${ARCH}/pathp" \
    "build-${ARCH}/src/main.swift" \
    "build-${ARCH}/src/Core/"*.swift \
    "build-${ARCH}/src/Shared/Adb/"*.swift \
    "build-${ARCH}/src/Modules/Pathcop/"*.swift \
    "build-${ARCH}/src/Modules/AdbPull/"*.swift \
    "build-${ARCH}/src/Modules/AdbPush/"*.swift \
    "build-${ARCH}/src/Modules/Byper/"*.swift \
    "build-${ARCH}/src/Modules/Config/"*.swift \
    "build-${ARCH}/src/Modules/DnsGate/"*.swift \
    "build-${ARCH}/src/Modules/Squares/"*.swift \
    "build-${ARCH}/src/Modules/Papers/"*.swift \
    "build-${ARCH}/src/Modules/TextExt/"*.swift \
    ${EXTRA_SWIFT_SOURCES[@]+"${EXTRA_SWIFT_SOURCES[@]}"} \
    -framework Cocoa -framework ServiceManagement -framework UniformTypeIdentifiers -framework Security -framework Carbon -framework Vision \
    ${EXTRA_FRAMEWORKS[@]+"${EXTRA_FRAMEWORKS[@]}"}

  mkdir -p "${OUT}/Contents/MacOS"
  mkdir -p "${OUT}/Contents/PlugIns/pathp.appex/Contents/MacOS"
  mkdir -p "${OUT}/Contents/PlugIns/pathp.appex/Contents/Resources"
  mkdir -p "${OUT}/Contents/Resources"
  cp "build-${ARCH}/pathp" "${OUT}/Contents/MacOS/"
  cp "build-${ARCH}/pathext" "${OUT}/Contents/PlugIns/pathp.appex/Contents/MacOS/pathext"
  cp Sources/Ext/Info.plist "${OUT}/Contents/PlugIns/pathp.appex/Contents/Info.plist"
  cp Sources/App/Info.plist "${OUT}/Contents/Info.plist"
  cp Resources/AppIcon*.icns "${OUT}/Contents/Resources/"
  cp Resources/MenuBarIcon*.png "${OUT}/Contents/Resources/"
  cp Resources/Assets.car "${OUT}/Contents/Resources/"
  printf 'APPL????' > "${OUT}/Contents/PkgInfo"

  cp "build-${ARCH}/cfwarpd" "${OUT}/Contents/Resources/cfwarpd"
  chmod 755 "${OUT}/Contents/Resources/cfwarpd"
  codesign -s - -f "${OUT}/Contents/Resources/cfwarpd"

  cp "build-${ARCH}/dnsgate-daemon-installer" "${OUT}/Contents/Resources/dnsgate-daemon-installer"
  chmod 755 "${OUT}/Contents/Resources/dnsgate-daemon-installer"
  codesign -s - -f "${OUT}/Contents/Resources/dnsgate-daemon-installer"

  if [ "$ARCH" = "arm64" ]; then
    cp "build-${ARCH}/byper" "${OUT}/Contents/Resources/byper"
    cp "build-${ARCH}/byper-cli-installer" "${OUT}/Contents/Resources/byper-cli-installer"
    chmod 755 "${OUT}/Contents/Resources/byper" "${OUT}/Contents/Resources/byper-cli-installer"
    mkdir -p "${OUT}/Contents/Resources/fonts"
    cp Vendor/byper/src/app/fonts/*.ttf "${OUT}/Contents/Resources/fonts/"
    codesign -s - -f "${OUT}/Contents/Resources/byper"
    codesign -s - -f "${OUT}/Contents/Resources/byper-cli-installer"
    if otool -L "${OUT}/Contents/MacOS/pathp" | grep -q "AppIntents.framework"; then
      if ! otool -L "${OUT}/Contents/MacOS/pathp" | grep "AppIntents.framework" | grep -q "weak"; then
        echo "ERROR: AppIntents must be weak-linked for macOS 11/12 compatibility" >&2
        exit 1
      fi
    fi
    if [ -u "${OUT}/Contents/MacOS/pathp" ] || [ -u "${OUT}/Contents/Resources/byper" ]; then
      echo "ERROR: app bundle binaries must never be SUID" >&2
      exit 1
    fi
  fi

  codesign -s - -f --entitlements "$(pwd)/Resources/ext.entitlements" "${OUT}/Contents/PlugIns/pathp.appex"
  codesign -s - -f "${OUT}"
  codesign -v --deep --strict "${OUT}"

  lipo -info "${OUT}/Contents/MacOS/pathp" "${OUT}/Contents/PlugIns/pathp.appex/Contents/MacOS/pathext"
  du -sh "${OUT}"
}

TARGET_FILTER="${1:-all}"
case "$TARGET_FILTER" in
  all)
    build_one arm64 11.0 pathp-arm.app
    build_one x86_64 11.0 pathp-intel.app
    ;;
  arm64)
    build_one arm64 11.0 pathp-arm.app
    ;;
  x86_64)
    build_one x86_64 11.0 pathp-intel.app
    ;;
  *)
    echo "Usage: $0 [all|arm64|x86_64]" >&2
    exit 2
    ;;
esac
echo "DONE"