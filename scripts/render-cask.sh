#!/bin/bash
# Render Casks/pathp.rb in this repository from sha256sums.txt
# or explicit arguments:
#   ./scripts/render-cask.sh [version] [arm64-sha256] [intel-sha256]
#   ./scripts/render-cask.sh --write [version] [arm64-sha256] [intel-sha256]
set -euo pipefail
cd "$(dirname "$0")/.."

WRITE=0
if [ "${1:-}" = "--write" ]; then
  WRITE=1
  shift
fi

VERSION="${1:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Sources/App/Info.plist)}"
ARM_SHA="${2:-}"
INTEL_SHA="${3:-}"

if [ -z "${ARM_SHA}" ] || [ -z "${INTEL_SHA}" ]; then
  if [ ! -f sha256sums.txt ]; then
    echo "sha256sums.txt not found. Run ./release.sh first or pass version, arm64 sha, and intel sha." >&2
    exit 1
  fi
  ARM_SHA=$(awk -v f="pathp-${VERSION}-arm64.dmg" '$2 == f { print $1 }' sha256sums.txt)
  INTEL_SHA=$(awk -v f="pathp-${VERSION}-intel.dmg" '$2 == f { print $1 }' sha256sums.txt)
fi

if [ -z "${ARM_SHA}" ] || [ -z "${INTEL_SHA}" ]; then
  echo "Could not resolve both arm64 and intel SHA-256 hashes for version ${VERSION}." >&2
  exit 1
fi

render() {
cat <<EOF
cask "pathp" do
  version "${VERSION}"

  on_arm do
    sha256 "${ARM_SHA}"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-arm64.dmg"
  end
  on_intel do
    sha256 "${INTEL_SHA}"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-intel.dmg"
  end

  name "pathp"
  desc "Finder menu, adb transfers, dnsgate, squares, papers, textext, and arm64 byper"
  homepage "https://github.com/Unnidentified/pathp"

  depends_on :macos

  app "pathp.app"

  uninstall quit: "com.gefaass.pathp"

  zap trash: [
    "~/Library/Application Support/pathp",
    "~/Library/Preferences/com.gefaass.pathp.plist",
  ]

  caveats <<~EOS
    pathp is ad-hoc signed (not notarized). If macOS blocks the first launch, run:
      xattr -cr /Applications/pathp.app

    To enable the Finder right-click menu:
      System Settings > General > Login Items & Extensions > Finder Extensions > pathp

    For the bundled adbpull and adbpush windows, install Android Platform Tools if you do not have adb yet:
      brew install --cask android-platform-tools
  EOS
end
EOF
}

if [ "${WRITE}" -eq 1 ]; then
  mkdir -p Casks
  render > Casks/pathp.rb
  echo "Updated Casks/pathp.rb (${VERSION})"
else
  render
fi
