cask "adbpull" do
  version "2.5"

  on_arm do
    sha256 "89459f3ec3b1e8b4e8fbde59188d92030be221f674213864300c39943172f3e9"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-arm64.dmg"
  end
  on_intel do
    sha256 "3f3c0bad6b4ae1d28494381bce2f99cc9b458be81475be62cacd7b7863308593"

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
