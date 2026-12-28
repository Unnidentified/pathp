cask "adbpull" do
  version "2.4"

  on_arm do
    sha256 "a4bac8120cac7bbc0816b89f8110c801c47f3bb52f23e45dd1d6201926de8106"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-arm64.dmg"
  end
  on_intel do
    sha256 "9be5d9fe81906f96e12624a63b88c8c9e7a11c6d488eaa26f78b5e92e9076f25"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-intel.dmg"
  end

  name "adbpull"
  desc "Pull folders and files from Android over adb with SHA-256 verification"
  homepage "https://github.com/Unnidentified/pathp"

  depends_on macos: :big_sur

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
