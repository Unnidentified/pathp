cask "pathp" do
  version "2.6"

  on_arm do
    sha256 "6ac43504b06f3f259b4ef084dad8ce1656ff70fdafedf80d0239909535253e2b"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-arm64.dmg"
  end
  on_intel do
    sha256 "514741a4bb7f18360ef193fede1ff2a9af151562a4712da1fbf7b4bbdcdaeb29"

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
