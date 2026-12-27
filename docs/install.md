# Installing pathp

pathp is a menu bar app with three tools: pathcop, which adds copy actions to Finder's right-click menu; adbpull, which pulls files from an Android device over `adb`; and adbpush, which pushes local files to an Android device over `adb`. This page covers installing it, the one-time first launch steps, building it yourself, and removing it.

## What you need

- macOS 11.0 Big Sur or newer.
- Apple Silicon (`arm64`) or Intel (`x86_64`).
- For adbpull and adbpush only: `adb` installed on the Mac, and an Android device with USB debugging enabled. pathcop does not need either.

## Install with Homebrew

The Homebrew casks live directly in this repository, in `Casks/pathp.rb` and `Casks/adbpull.rb`. Tap the repository itself, then install:

```bash
brew tap Unnidentified/pathp https://github.com/Unnidentified/pathp.git
brew install --cask Unnidentified/pathp/pathp
```

If you previously tapped the old `Unnidentified/tap`, that separate repository has been retired. Migrate with:

```bash
brew untap Unnidentified/tap
brew tap Unnidentified/pathp https://github.com/Unnidentified/pathp.git
brew install --cask Unnidentified/pathp/pathp
```

If you want to use adbpull or adbpush and do not have `adb` yet, install Android Platform Tools too:

```bash
brew install --cask android-platform-tools
```

If you only want standalone adbpull, without the Finder extension, it is in the same repository tap:

```bash
brew install --cask Unnidentified/pathp/adbpull
```

## Install from the DMG

1. Download the right installer from [Releases](https://github.com/Unnidentified/pathp/releases/latest):
   - Apple Silicon: `pathp-2.3-arm64.dmg`
   - Intel: `pathp-2.3-intel.dmg`
   - Checksums: `sha256sums.txt`
2. Open the DMG and drag `pathp.app` into `/Applications`.

## First launch

pathp is ad-hoc signed, not notarized with a paid Apple Developer account, so macOS may block the first launch. If it does, strip the quarantine flag once:

```bash
xattr -cr /Applications/pathp.app
```

Then open pathp once. Opening the app shows the Config window. On that first launch it migrates any old pathcop preferences into `~/Library/Application Support/pathp/prefs.json` and registers its Finder extension.

One manual step remains. Enable the right-click menu in **System Settings > General > Login Items & Extensions > Finder Extensions > pathp**. If the menu still does not appear, relaunch Finder, or run `killall Finder`.

## Using the menu bar icon

The menu bar menu has `adbpull`, `adbpush`, `pathcop`, `Config` and `Quit all`.

Closing a window only hides that window. The other tools keep working, and an Android pull or push already running keeps going in the background. To stop one tool, use **Quit adbpull**, **Quit adbpush** or **Quit pathcop** inside its window. **Quit all**, or `Cmd+Q`, quits the whole app.

Config is where the **Modules** selector (`adbpull`, `adbpush`, `pathcop`), the App icon setting (Auto, Dark or Light) and Start on login live. Every module is enabled by default; unchecking one removes it from the menu bar, closes its window and stops its background work immediately without resetting its saved paths or preferences. Opening pathp.app itself shows Config. Starting on login does not pop a window open, it just puts the icon in the menu bar.

In both Android windows, the file browser has its own Refresh button. **Maintain folder-structure** is on by default and keeps the origin folder inside the destination when copying a folder. Turn it off if you want the folder contents copied into the destination without nesting. `adbpush` warns before overwriting existing files on the device, never deletes anything on the phone, and does not offer Preserve timestamps because `adb push` has no `-a` flag.

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`). No full Xcode project is needed.

For the two release bundles, Apple Silicon and Intel, both targeting macOS 11.0 or newer:

```bash
./build-split.sh
```

That produces `pathp-arm.app` and `pathp-intel.app`, both ad-hoc signed.

For a single build for your own Mac's architecture:

```bash
./build.sh
```

That produces `pathp.app`. To install it:

```bash
cp -R pathp.app /Applications/ && open /Applications/pathp.app
killall Finder
```

You can also build on GitHub. Fork the repo, open the **Actions** tab and run the **Build** workflow. Leave `release` unticked to get the DMGs and `sha256sums.txt` as downloadable artifacts, or tick `release` to publish a GitHub Release on your fork.

## Uninstall

1. Click **Quit all** in the menu bar. If Start on login is on, turn it off first in the Config window.
2. Delete `/Applications/pathp.app`, or run `brew uninstall --cask pathp`.
3. Optionally delete the preferences in `~/Library/Application Support/pathp/` and `~/Library/Preferences/com.gefaass.pathp.plist`.
4. Run `killall Finder` so Finder drops the extension.
