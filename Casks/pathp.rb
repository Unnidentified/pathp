cask "pathp" do
  version "2.4"

  on_arm do
    sha256 "a4bac8120cac7bbc0816b89f8110c801c47f3bb52f23e45dd1d6201926de8106"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-arm64.dmg"
  end
  on_intel do
    sha256 "9be5d9fe81906f96e12624a63b88c8c9e7a11c6d488eaa26f78b5e92e9076f25"

    url "https://github.com/Unnidentified/pathp/releases/download/#{version}/pathp-#{version}-intel.dmg"
  end

  name "pathp"
  desc "Finder context menu utility (pathcop) bundled with adbpull Android transfer"
  homepage "https://github.com/Unnidentified/pathp"

  depends_on macos: :big_sur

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

    For the bundled adbpull window, install Android Platform Tools if you do not have adb yet:
      brew install --cask android-platform-tools
  EOS
end
