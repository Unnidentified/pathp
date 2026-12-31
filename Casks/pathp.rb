cask "pathp" do
  version "2.6"

  on_arm do
    sha256 "08f247572bd69c7d654c50d2121c1b78bc80309832dea4ae988a6f144d6742f7"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-arm64.dmg"
  end
  on_intel do
    sha256 "b7181f02c7880dcff6461594953245770b87f0eeec1feabe12b06cbfbc884d06"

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
