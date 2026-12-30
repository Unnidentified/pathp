cask "adbpull" do
  version "2.5"

  on_arm do
    sha256 "c80c5060f6e862d9908ffcd25626044d9cc1562232fc91f779b3f7330de304be"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-arm64.dmg"
  end
  on_intel do
    sha256 "be5b54865972f9c99993442e295ed6c33efa14ada0890d433508ed998dc3d62f"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-intel.dmg"
  end

  name "adbpull"
  desc "Pull folders and files from Android over adb with SHA-256 verification"
  homepage "https://github.com/Unnidentified/pathp"

  depends_on :macos

  app "pathp.app"

  uninstall quit: "com.gefaass.pathp"

  zap trash: [
    "~/Library/Application Support/pathp",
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
