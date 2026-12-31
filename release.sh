#!/bin/bash
# Build + package + publish unified pathp (pathcop + adbpull). No Xcode GUI.
#
#   ./release.sh              build, test, package DMGs and sha256sums.txt only
#   ./release.sh --publish    also tag, push, and create the GitHub release
#
# Needs: Command Line Tools, Python 3, and for --publish a working `gh auth login`.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="2.6"
PUBLISH=0
[ "${1:-}" = "--publish" ] && PUBLISH=1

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

echo "==> checks"
python3 scripts/check-style.py
SDK=$(xcrun --show-sdk-path)
mkdir -p build
swiftc -sdk "$SDK" -o build/run-tests Sources/App/Core/CoordinatorMenuLogic.swift Sources/App/Shared/Adb/CoreLogic.swift Sources/App/Shared/Adb/AdbClient.swift Sources/App/Modules/DnsGate/DnsGateLogic.swift Sources/App/Modules/Squares/SquaresStore.swift Sources/App/Modules/Papers/PapersStore.swift Sources/App/Modules/TextExt/TextExtLogic.swift Sources/App/Modules/Pathcop/PathcopPrefs.swift Tests/run-tests.swift
./build/run-tests

echo "==> build (arm64 + x86_64)"
./build-split.sh

# Package each app into a DMG with the usual drag-to-Applications target.
package() {
  local app=$1 out=$2
  echo "==> dmg ${out}"
  local stage
  stage=$(mktemp -d)
  cp -R "${app}" "${stage}/pathp.app"
  ln -s /Applications "${stage}/Applications"
  rm -f "${out}"
  hdiutil create -volname "pathp" -srcfolder "${stage}" \
    -fs HFS+ -format UDZO -ov -quiet "${out}"
  rm -rf "${stage}"
  du -h "${out}"

  local mnt
  mnt=$(mktemp -d)
  hdiutil attach "${out}" -mountpoint "${mnt}" -nobrowse -quiet
  if codesign -v --deep --strict "${mnt}/pathp.app" 2>/dev/null; then
    echo "    signature ok"
  else
    echo "    WARNING: signature check failed" >&2
    hdiutil detach "${mnt}" -quiet
    rmdir "${mnt}"
    exit 1
  fi
  lipo -info "${mnt}/pathp.app/Contents/MacOS/pathp"
  lipo -info "${mnt}/pathp.app/Contents/PlugIns/pathp.appex/Contents/MacOS/pathext"
  hdiutil detach "${mnt}" -quiet
  rmdir "${mnt}"
}

ARM_DMG="pathp-${VERSION}-arm64.dmg"
INTEL_DMG="pathp-${VERSION}-intel.dmg"
ARM_PKG="pathp-${VERSION}-arm64.pkg"
INTEL_PKG="pathp-${VERSION}-intel.pkg"
CHECKSUMS="sha256sums.txt"

package pathp-arm.app   "${ARM_DMG}"
package pathp-intel.app "${INTEL_DMG}"

./scripts/build-pkg.sh pathp-arm.app   "${ARM_PKG}"   "${VERSION}"
./scripts/build-pkg.sh pathp-intel.app "${INTEL_PKG}" "${VERSION}"

echo "==> checksums (${CHECKSUMS})"
shasum -a 256 "${ARM_DMG}" "${INTEL_DMG}" "${ARM_PKG}" "${INTEL_PKG}" > "${CHECKSUMS}"
cat "${CHECKSUMS}"

echo "==> homebrew cask (Casks/pathp.rb)"
./scripts/render-cask.sh --write "${VERSION}"
cat Casks/pathp.rb

echo "==> done"
ls -lh "${ARM_DMG}" "${INTEL_DMG}" "${ARM_PKG}" "${INTEL_PKG}" "${CHECKSUMS}"

if [ "$PUBLISH" -eq 0 ]; then
  cat <<EOF

Built only. To publish:
  ./release.sh --publish

Or manually:
  git tag ${VERSION} && git push origin ${VERSION}
  python3 scripts/extract-changelog.py ${VERSION} > /tmp/pathp-notes.md
  gh release create ${VERSION} \\
    "${ARM_DMG}" "${INTEL_DMG}" "${ARM_PKG}" "${INTEL_PKG}" "${CHECKSUMS}" \\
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
notes_file=$(mktemp)
if python3 scripts/extract-changelog.py "${VERSION}" > "${notes_file}" 2>/dev/null; then
  if grep -qE "What's Changed|repo-changes:|^#### repo:" "${notes_file}"; then
    gh release create "${VERSION}" \
      "${ARM_DMG}" "${INTEL_DMG}" "${ARM_PKG}" "${INTEL_PKG}" "${CHECKSUMS}" \
      --title "${VERSION}" --notes-file "${notes_file}"
  else
    gh release create "${VERSION}" \
      "${ARM_DMG}" "${INTEL_DMG}" "${ARM_PKG}" "${INTEL_PKG}" "${CHECKSUMS}" \
      --title "${VERSION}" --notes-file "${notes_file}" --generate-notes
  fi
else
  gh release create "${VERSION}" \
    "${ARM_DMG}" "${INTEL_DMG}" "${ARM_PKG}" "${INTEL_PKG}" "${CHECKSUMS}" \
    --title "${VERSION}" --generate-notes
fi
rm -f "${notes_file}"

echo "==> released"
gh release view "${VERSION}"
