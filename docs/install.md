# Installing pathp

pathp is a menu bar app with eight tools: pathcop, which adds copy actions to Finder's right-click menu; adbpull, which pulls files from an Android device over `adb`; adbpush, which pushes local files to an Android device over `adb`; dnsgate, which controls an embedded Cloudflare WARP MASQUE (`usque`) tunnel and encrypted DoH resolver (`NextDNS` or `1.1.1.1`); squares (formerly `paper`), which keeps a compact plain-text clipboard history grid; papers, a live-Markdown scratchpad; textext, a global-shortcut screen-to-text OCR tool; and byper (Apple Silicon only), which adds charge bypass and battery controls via its own menu bar battery pill. This page covers installing it, the one-time first launch steps, building it yourself, and removing it.

## What you need

- macOS 11.0 Big Sur or newer.
- Apple Silicon (`arm64`) or Intel (`x86_64`). Note that the `byper` module is Apple Silicon only; Intel builds show it disabled as `Apple Silicon only` and ship without `byper` (~25 MB Intel vs ~27 MB Apple Silicon, including the embedded `cfwarpd` daemon).
- For adbpull and adbpush only: `adb` installed on the Mac, and an Android device with USB debugging enabled. pathcop does not need either.
- For `byper` charge bypass on Apple Silicon: SIP's debug restriction relaxed (`csrutil enable --without debug` in Recovery) and `/usr/local/bin/byper` installed `root:wheel` with mode `4755` (pathp prompts via a CLI-only installer only on explicit bypass/control actions, never during background polls).
- For `dnsgate`: one-time Touch ID or administrator approval to install its `/Library/LaunchDaemons/com.gefaass.pathp.dnsgate.plist` daemon (`cfwarpd` at `/usr/local/libexec/pathp-dnsgate`). After installation, toggling WARP and DNS requires no further prompts.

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

## Install or uninstall with the PKG (recommended)

For one-shot setup without mid-session permission and password prompts, download the `.pkg` for your Mac from [Releases](https://github.com/Unnidentified/pathp/releases/latest):

- Apple Silicon: `pathp-2.6-arm64.pkg`
- Intel: `pathp-2.6-intel.pkg`

Opening the `.pkg` presents two mutually exclusive choices:

- **Install pathp** (default): installs `/Applications/pathp.app`, strips quarantine attributes, installs the `dnsgate` root LaunchDaemon and minimal config cleanly (keeping existing configs intact), installs the SUID `byper` CLI (`/usr/local/bin/byper`, `byp`, `chbypass`) on Apple Silicon, registers and enables the Finder extension, and requests Screen Recording access up front for `textext`.
- **Uninstall and Purge pathp**: gracefully quits running `pathp` modules, disables and unregisters the Finder extension, disarms `byper` holds/caffeinate/auto-run and owned `disablesleep` state (when standalone `byper.app` is absent), restores DNS and removes the `dnsgate` daemon, resets Screen Recording TCC, and removes app files, preferences, caches, logs, and installer receipts.

## Install from the DMG

1. Download the right installer from [Releases](https://github.com/Unnidentified/pathp/releases/latest):
   - Apple Silicon: `pathp-2.6-arm64.dmg`
   - Intel: `pathp-2.6-intel.dmg`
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

The menu bar menu has `adbpull`, `adbpush`, `pathcop`, `dnsgate`, `squares`, `papers`, `textext`, `Config` and `Quit all`, with a small white checkmark beside modules that are currently active. You can click, hold briefly, and drag primary module rows directly inside the menu bar popover to reorder them across restarts.

Closing a window only hides that window. The other tools keep working, and an Android pull, push, clipboard history capture, or global `textext` shortcut already running keeps going in the background. Each module window also has a pin button in its titlebar corner to stay on top of other windows. To stop one tool, use **Quit adbpull**, **Quit adbpush**, **Quit pathcop** or **Quit module** inside its window. **Quit all**, or `Cmd+Q`, quits the whole app.

Config is where the narrow single-column **Modules** list (`adbpull`, `adbpush`, `pathcop`, `dnsgate`, `squares`, `papers`, `textext`, `byper`, with `open`/`close` and `hide`/`show` actions beside modules), the stacked `App icon` setting (`Light` by default, or `Auto` and `Dark`), and `Start on login` live, alongside a `15x10.5 pt` titlebar rectangle button that switches Config in place to the standalone `#N` **Menubar icons** configurator (click the `#` square slot to toggle, or pick `#1` to `#9` in Custom numbering). Every supported module is enabled by default; unchecking one removes its menu bar entry, standalone `#N` icon, or battery pill, closes its window/popover and stops its background work immediately without resetting its saved paths or preferences (`com.gefaass.byper` stays intact for `byper`, `squares.json` for `squares`, and `papers.json` for `papers`). Clicking `hide` only hides that module from the `pathp` menu bar popover without disabling it. Opening pathp.app itself shows Config. Starting on login does not pop a window open, it just puts the icon in the menu bar.

If standalone `/Applications/byper.app` is already running on Apple Silicon, `pathp` detects it, skips creating a duplicate battery pill, and shows `standalone app running` next to `byper` in **Config**. Do not run both GUIs at once. Note that `brew uninstall --cask byper` removes `/usr/local/bin/byper` (which the hosted module shares), while `pathp`'s CLI-only installer never touches `/Applications/byper.app`.

In both Android windows, the file browser has its own Refresh button. **Maintain folder-structure** is on by default and keeps the origin folder inside the destination when copying a folder. Turn it off if you want the folder contents copied into the destination without nesting. `adbpush` warns before overwriting existing files on the device, never deletes anything on the phone, and does not offer Preserve timestamps because `adb push` has no `-a` flag.

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`) and Go 1.26 or newer (`brew install go`, matching `Vendor/cfwarpd/go.mod`). No full Xcode project is needed.

For the two release bundles, Apple Silicon and Intel, both targeting macOS 11.0 or newer (building `arm64` requires the macOS 26+ SDK for `byper`'s Liquid Glass popover; `x86_64` builds cleanly on macOS 15+):

```bash
./build-split.sh
```

That produces `pathp-arm.app` (~27 MB) and `pathp-intel.app` (~25 MB), both ad-hoc signed. You can also pass `arm64` or `x86_64` to build a single slice.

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

Recommended: open the matching `.pkg` installer, select **Uninstall and Purge pathp** on the installation screen, and run it to cleanly deactivate live daemons/helpers and purge everything.

If you installed via DMG or Homebrew instead:

1. Click **Quit all** in the menu bar. If Start on login is on, turn it off first in the Config window.
2. If you enabled `dnsgate`, open `dnsgate` first and run **Uninstall daemon...** (or `bootout` `/Library/LaunchDaemons/com.gefaass.pathp.dnsgate.plist`).
3. Delete `/Applications/pathp.app`, or run `brew uninstall --cask pathp`.
4. Optionally delete `~/Library/Application Support/pathp/`, `~/Library/Preferences/com.gefaass.pathp.plist`, `~/Library/Containers/com.gefaass.pathp.ext/`, and `~/.config/cfwarp/`.
5. Run `killall Finder` so Finder drops the extension.
