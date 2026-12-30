#!/bin/bash
# Local unified pathp (pathcop + adbpull + adbpush + dnsgate + arm64 byper) build (macOS 11.0+). No Xcode required.
set -euo pipefail
cd "$(dirname "$0")"

SDK=$(xcrun --show-sdk-path 2>/dev/null || echo /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk)
ARCH=$(uname -m)
TARGET="${ARCH}-apple-macos11.0"

rm -rf build pathp.app
mkdir -p build pathp.app/Contents/MacOS pathp.app/Contents/PlugIns

echo "==> extension (${TARGET})"
swiftc -target "$TARGET" -sdk "$SDK" -O -parse-as-library -module-name pathpExtension \
  -emit-object -o build/FinderSync.o \
  Sources/Ext/FinderSync.swift

clang -target "$TARGET" -isysroot "$SDK" -O2 -c \
  -o build/extmain.o Sources/Ext/main.m

swiftc -target "$TARGET" -sdk "$SDK" -O \
  -o build/pathext \
  build/FinderSync.o build/extmain.o \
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
    -o build/byper
  clang -target "$TARGET" -isysroot "$SDK" -O3 -std=c11 -fobjc-arc \
    Vendor/byper/src/app/install_helper.c \
    -o build/byper-cli-installer
  for f in Vendor/byper/src/app/*.swift; do
    [ "$(basename "$f")" = "AppDelegate.swift" ] && continue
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
(cd Vendor/cfwarpd && CGO_ENABLED=0 GOOS=darwin GOARCH="$GOARCH" "$GO_BIN" build -ldflags="-s -w" -o "../../build/cfwarpd" ./cmd/cfwarpd)

echo "==> dnsgate daemon installer (${TARGET})"
clang -target "$TARGET" -isysroot "$SDK" -O2 -Wall -Wextra \
  Sources/App/Modules/DnsGate/dnsgate-daemon-installer.c \
  -o build/dnsgate-daemon-installer

echo "==> host app (${TARGET})"
swiftc -target "$TARGET" -sdk "$SDK" -O -module-name pathp \
  -o build/pathp \
  Sources/App/main.swift \
  Sources/App/Core/*.swift \
  Sources/App/Shared/Adb/*.swift \
  Sources/App/Modules/Pathcop/*.swift \
  Sources/App/Modules/AdbPull/*.swift \
  Sources/App/Modules/AdbPush/*.swift \
  Sources/App/Modules/Byper/*.swift \
  Sources/App/Modules/Config/*.swift \
  Sources/App/Modules/DnsGate/*.swift \
  Sources/App/Modules/Squares/*.swift \
  Sources/App/Modules/Papers/*.swift \
  Sources/App/Modules/TextExt/*.swift \
  ${EXTRA_SWIFT_SOURCES[@]+"${EXTRA_SWIFT_SOURCES[@]}"} \
  -framework Cocoa -framework ServiceManagement -framework UniformTypeIdentifiers -framework Security -framework Carbon -framework Vision \
  ${EXTRA_FRAMEWORKS[@]+"${EXTRA_FRAMEWORKS[@]}"}

echo "==> bundle"
mkdir -p pathp.app/Contents/PlugIns/pathp.appex/Contents/MacOS
mkdir -p pathp.app/Contents/PlugIns/pathp.appex/Contents/Resources
mkdir -p pathp.app/Contents/Resources
cp build/pathp pathp.app/Contents/MacOS/
cp build/pathext pathp.app/Contents/PlugIns/pathp.appex/Contents/MacOS/pathext
cp Sources/Ext/Info.plist pathp.app/Contents/PlugIns/pathp.appex/Contents/Info.plist
cp Sources/App/Info.plist pathp.app/Contents/Info.plist
cp Resources/AppIcon*.icns pathp.app/Contents/Resources/
cp Resources/MenuBarIcon*.png pathp.app/Contents/Resources/
cp Resources/Assets.car pathp.app/Contents/Resources/
cp PkgInfo pathp.app/Contents/ 2>/dev/null || printf 'APPL????' > pathp.app/Contents/PkgInfo

cp build/cfwarpd pathp.app/Contents/Resources/cfwarpd
chmod 755 pathp.app/Contents/Resources/cfwarpd
codesign -s - -f pathp.app/Contents/Resources/cfwarpd

cp build/dnsgate-daemon-installer pathp.app/Contents/Resources/dnsgate-daemon-installer
chmod 755 pathp.app/Contents/Resources/dnsgate-daemon-installer
codesign -s - -f pathp.app/Contents/Resources/dnsgate-daemon-installer

if [ "$ARCH" = "arm64" ]; then
  cp build/byper pathp.app/Contents/Resources/byper
  cp build/byper-cli-installer pathp.app/Contents/Resources/byper-cli-installer
  chmod 755 pathp.app/Contents/Resources/byper pathp.app/Contents/Resources/byper-cli-installer
  mkdir -p pathp.app/Contents/Resources/fonts
  cp Vendor/byper/src/app/fonts/*.ttf pathp.app/Contents/Resources/fonts/
  codesign -s - -f pathp.app/Contents/Resources/byper
  codesign -s - -f pathp.app/Contents/Resources/byper-cli-installer
fi

codesign -s - -f --entitlements "$(pwd)/Resources/ext.entitlements" pathp.app/Contents/PlugIns/pathp.appex
codesign -s - -f pathp.app
codesign -v --deep --strict pathp.app

du -sh pathp.app
echo "OK -> ./pathp.app"
echo "Install: cp -R pathp.app /Applications/ && open /Applications/pathp.app"
echo "Then: System Settings > General > Login Items & Extensions > Finder Extensions > enable pathp"
echo "Then: killall Finder"