cask "adbpull" do
  version "2.6"

  on_arm do
    sha256 "6ac43504b06f3f259b4ef084dad8ce1656ff70fdafedf80d0239909535253e2b"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-arm64.dmg"
  end
  on_intel do
    sha256 "514741a4bb7f18360ef193fede1ff2a9af151562a4712da1fbf7b4bbdcdaeb29"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-intel.dmg"
  end

  name "adbpull"
  desc "Pull folders and files from Android over adb with SHA-256 verification"
  homepage "https://github.com/Unnidentified/pathp"

  deprecate! date: "2026-12-20", because: :discontinued, replacement_cask: "pathp"

  depends_on :macos

  app "pathp.app"

  uninstall quit: "com.gefaass.pathp"

  zap trash: [
    "~/.config/cfwarp",
    "~/Library/Application Support/pathp",
    "~/Library/Containers/com.gefaass.pathp.ext",
    "~/Library/Preferences/com.gefaass.pathp.plist",
  ]

  caveats <<~EOS
    The standalone adbpull repository was retired and merged into pathp.
    This cask now installs pathp.app. You can install it directly with:
      brew tap Unnidentified/pathp https://github.com/Unnidentified/pathp.git
      brew install --cask Unnidentified/pathp/pathp

    pathp is ad-hoc signed (not notarized). If macOS blocks the first launch, run:
      xattr -cr /Applications/pathp.app

    Install Android Platform Tools if you do not have adb yet:
      brew install --cask android-platform-tools
  EOS
end
