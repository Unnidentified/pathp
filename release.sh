#!/bin/bash
# Build + package + publish unified pathp. No Xcode GUI.
#
#   ./release.sh                     build, test, package PKGs and sha256sums.txt only
#   ./release.sh --publish           also tag, push, and create the stable release
#   ./release.sh --rc 2.7-rc3        build pre-release PKGs without modifying Info.plist/Casks
#   ./release.sh --rc 2.7-rc3 --publish
#
# Needs: Command Line Tools, Python 3, and for --publish a working `gh auth login`.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="2.6"
PUBLISH=0
IS_RC=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --publish)
      PUBLISH=1
      shift
      ;;
    --rc)
      if [ "$#" -lt 2 ] || [ -z "${2:-}" ]; then
        echo "Usage: $0 [--rc <X.Y-rcN>] [--publish]" >&2
        exit 2
      fi
      IS_RC=1
      VERSION="$2"
      shift 2
      ;;
    *)
      echo "Usage: $0 [--rc <X.Y-rcN>] [--publish]" >&2
      exit 2
      ;;
  esac
done

if [ "$IS_RC" -eq 1 ]; then
  if ! printf '%s\n' "$VERSION" | grep -qE '^[0-9]+\.[0-9]+-rc[0-9]+$'; then
    echo "    invalid --rc version '${VERSION}' (expected X.Y-rcN, e.g. 2.7-rc3)" >&2
    exit 1
  fi
  echo "==> pre-release mode ($VERSION; keeping Info.plist and Casks/pathp.rb unchanged)"
else
  # The version lives in three places; refuse to build until they agree.
  echo "==> version check"
  for f in Sources/App/Info.plist Sources/Ext/Info.plist; do
    got=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$f")
    if [ "$got" != "$VERSION" ]; then
      echo "    $f says $got, expected $VERSION" >&2
      exit 1
    fi
  done
  if ! grep -q "version \"${VERSION}\"" Casks/pathp.rb; then
    echo "    Casks/pathp.rb does not match version ${VERSION}" >&2
    exit 1
  fi
  echo "    ok, $VERSION"
fi

echo "==> checks"
python3 scripts/check-style.py
SDK=$(xcrun --show-sdk-path)
mkdir -p build
swiftc -sdk "$SDK" -o build/run-tests Sources/App/Core/CoordinatorMenuLogic.swift Sources/App/Shared/Adb/CoreLogic.swift Sources/App/Shared/Adb/AdbClient.swift Sources/App/Modules/DnsGate/DnsGateLogic.swift Sources/App/Modules/Squares/SquaresStore.swift Sources/App/Modules/Paper/PaperStore.swift Sources/App/Modules/TextExt/TextExtLogic.swift Sources/App/Modules/Pathcop/PathcopPrefs.swift Tests/run-tests.swift
./build/run-tests

echo "==> build (arm64 + x86_64)"
./build-split.sh

verify_bundle() {
  local app=$1
  echo "==> verify ${app}"
  codesign -v --deep --strict "${app}"
  lipo -info "${app}/Contents/MacOS/pathp"
  lipo -info "${app}/Contents/PlugIns/pathp.appex/Contents/MacOS/pathext"
}

ARM_PKG="pathp-${VERSION}-arm64.pkg"
INTEL_PKG="pathp-${VERSION}-intel.pkg"
CHECKSUMS="sha256sums.txt"

verify_bundle pathp-arm.app
verify_bundle pathp-intel.app

./scripts/build-pkg.sh pathp-arm.app   "${ARM_PKG}"   "${VERSION}"
./scripts/build-pkg.sh pathp-intel.app "${INTEL_PKG}" "${VERSION}"

installer -pkg "${ARM_PKG}" -target / -showChoicesXML >/dev/null
installer -pkg "${INTEL_PKG}" -target / -showChoicesXML >/dev/null

echo "==> checksums (${CHECKSUMS})"
shasum -a 256 "${ARM_PKG}" "${INTEL_PKG}" > "${CHECKSUMS}"
cat "${CHECKSUMS}"

if [ "$IS_RC" -eq 0 ]; then
  echo "==> homebrew cask (Casks/pathp.rb)"
  ./scripts/render-cask.sh --write "${VERSION}"
  cat Casks/pathp.rb
fi

echo "==> done"
ls -lh "${ARM_PKG}" "${INTEL_PKG}" "${CHECKSUMS}"

if [ "$PUBLISH" -eq 0 ]; then
  RC_FLAG=""
  [ "$IS_RC" -eq 1 ] && RC_FLAG=" --prerelease"
  cat <<EOF

Built only. To publish:
  ./release.sh $([ "$IS_RC" -eq 1 ] && echo "--rc ${VERSION} ")--publish

Or manually:
  git tag ${VERSION} && git push origin ${VERSION}
  python3 scripts/extract-changelog.py ${VERSION} > /tmp/pathp-notes.md
  gh release create ${VERSION} \\
    "${ARM_PKG}" "${INTEL_PKG}" "${CHECKSUMS}" \\${RC_FLAG:+
   ${RC_FLAG} \\}
    --title "${VERSION}" --notes-file /tmp/pathp-notes.md
EOF
  exit 0
fi

echo "==> tag"
if git rev-parse -q --verify "refs/tags/${VERSION}" >/dev/null; then
  echo "    tag ${VERSION} already exists" >&2
  exit 1
fi
git tag "${VERSION}"
git push origin main
git push origin "${VERSION}"

echo "==> github release"
EXTRA_RELEASE_FLAGS=()
[ "$IS_RC" -eq 1 ] && EXTRA_RELEASE_FLAGS+=(--prerelease)

notes_file=$(mktemp)
if python3 scripts/extract-changelog.py "${VERSION}" > "${notes_file}" 2>/dev/null; then
  if grep -qE "What's Changed|repo-changes:|^#### repo:" "${notes_file}"; then
    gh release create "${VERSION}" \
      "${ARM_PKG}" "${INTEL_PKG}" "${CHECKSUMS}" \
      "${EXTRA_RELEASE_FLAGS[@]}" \
      --title "${VERSION}" --notes-file "${notes_file}"
  else
    gh release create "${VERSION}" \
      "${ARM_PKG}" "${INTEL_PKG}" "${CHECKSUMS}" \
      "${EXTRA_RELEASE_FLAGS[@]}" \
      --title "${VERSION}" --notes-file "${notes_file}" --generate-notes
  fi
else
  gh release create "${VERSION}" \
    "${ARM_PKG}" "${INTEL_PKG}" "${CHECKSUMS}" \
    "${EXTRA_RELEASE_FLAGS[@]}" \
    --title "${VERSION}" --generate-notes
fi
rm -f "${notes_file}"

echo "==> released"
gh release view "${VERSION}"
