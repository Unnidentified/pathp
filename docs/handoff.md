# Handoff

You are reading the briefing for whoever works on byper next. It is written for a person or a model with no prior context. Read it top to bottom before you touch a file. This page explains what's pathp, where things stand, and the rules. For more detail, read the other documentation at `/docs`, linked at the end.

## What is pathp

pathp ("path, paste": copy from a place, place in another) is a small native macOS menu bar app with isolated modules inside it:

- **adbpull** (`Sources/App/Modules/AdbPull/`) pulls files and folders from a connected Android device over `adb`. It has a Finder-style browser, checks free space and NTFS-unfriendly filenames before copying, and can verify the copy with SHA-256.
- **adbpush** (`Sources/App/Modules/AdbPush/`) pushes local files and folders to a connected Android device over `adb`. It checks device free space, warns before overwriting existing files, never deletes anything on the phone, reports exact state on cancel, and can verify the copy with SHA-256.
- **pathcop** adds Copy Path, Copy Tree, Copy Contents and Copy Filename to Finder's right-click menu. It is a sandboxed Finder Sync extension (`Sources/App/Modules/Pathcop/` for the settings window, `Sources/Ext/` for the extension itself).
- **dnsgate** (`Sources/App/Modules/DnsGate/`, `Vendor/cfwarpd/`) embeds the Go `cfwarpd` LaunchDaemon (`usque` MASQUE `utun` tunnel plus `dnsproxy` local DoH on `127.0.0.1:53`), paired with NextDNS profile/device config, titlebar loading bar, live Cloudflare trace and NextDNS probing, remembered active state auto-restore, and a `Details` status/log sheet.
- **squares** (`Sources/App/Modules/Squares/`, renamed from `paper`) keeps plain-text clipboard history in a compact 5-column sunk square grid (`squares.json`, `0600` permissions, auto-migrated from `paper.json`, up to 100 entries) with zoom-to-fill card inspection, retention windows, and copy/expand toggles.
- **paper** (`Sources/App/Modules/Paper/`) provides a minimal blank grey live-Markdown scratchpad with inline formatting, titlebar `save` text button (`.md` export) and settings controls, `Hide from screen capture`, and `0600` auto-save (`paper.json`, auto-migrated from `papers.json`).
- **textext** (`Sources/App/Modules/TextExt/`) registers a system-wide Carbon hotkey (default `Shift+Cmd+2`) to run interactive `screencapture -i` and macOS `Vision` OCR directly to the clipboard in a slim `252x250` window with shortcut recording, background `Vision` warm-up, and an editable extracted-text view.
- **Config** (`Sources/App/Modules/Config/`) is the narrow single-column settings window (`272 pt`): `Modules` (`adbpull`, `adbpush`, `pathcop`, `dnsgate`, `squares`, `paper`, `textext`, `byper`) with `open`/`close` and `hide`/`show` actions, a `15x10.5 pt` titlebar rectangle button to swap in place to the standalone `#N` **Menubar icons** configurator (stacked numbering dropdown, interactive `#` toggle slots, and row reorder arrows), stacked `App icon` (`Auto` default, or `Dark` and `Light`) dropdown, and `Start on login`. It also keeps the chosen Dock icon intact across `.accessory`/`.regular` transitions.
- **byper** (`Sources/App/Modules/Byper/`, Apple Silicon only) hosts the vendored `Unnidentified/byper` module (`Vendor/byper/`, `3.3.2`) with its own separate battery pill and popover. Intel builds compile a disabled `Apple Silicon only` placeholder stub.

The menu bar menu lists enabled, unhidden primary modules (`adbpull`, `adbpush`, `pathcop`, `dnsgate`, `squares`, `paper`, `textext`, drag-reorderable inside the popover), a separator, `Config`, then `Quit all`, with running indicator checkmarks next to active modules (`byper` stays out of the dropdown and uses its own battery pill, while eligible modules can also enable standalone `#N` menubar icons). Passing `--module <id>` (or `PATHP_MODULE=<id>`) opens a specific module directly on launch for local testing. Each module window includes a stay-on-top titlebar pin icon (`Sources/App/Core/WindowPinHelper.swift`), and closing one window does not stop the other tools. Shared `adb` helpers (device detection, remote browser, hashing, pure logic) live in `Sources/App/Shared/Adb/`.

The app is built directly with `swiftc`, `clang`, and `go` (for `Vendor/cfwarpd`). There is no Xcode project and there are no third-party runtime package managers. The bundle identifiers are `com.gefaass.pathp` for the app and `com.gefaass.pathp.ext` for the Finder extension.

## Where things stand

- Current release is 2.6 (`CFBundleVersion` 11). It runs on macOS 11.0 or newer, on both Apple Silicon (`arm64`) and Intel (`x86_64`).
- The app used to be called pathcop and only did the Finder menu. It was renamed to pathp when adbpull was merged in. Old preferences are migrated automatically, from `pathcop/prefs.json` and from the legacy `com.gefaass.pathcop` defaults.
- The app icon comes in a dark version (`04 Slate Minimal`, used for static Finder `AppIcon.icns`) and a light version (`08 03 slate screen`). Both are bundled in `Resources/`, and Config defaults to `Auto` (`Light` and `Dark` also selectable). See [icons.md](icons.md) for the design story.
- Installs come from the dual-mode `.pkg` installers (Install + Uninstall/Purge, built by `scripts/build-pkg.sh`) on the Releases page or the Homebrew casks embedded in this repository (`Casks/pathp.rb` and `Casks/adbpull.rb`, tapped with `brew tap Unnidentified/pathp https://github.com/Unnidentified/pathp.git`). The old separate `Unnidentified/homebrew-tap` repository is retired and deleted. See [install.md](install.md) for details.
- Opening the app itself shows the Config window. Starting on login does not pop a window open. The menu bar item is a native Bauhaus template glyph made from the app icon, not a stock SF Symbol.

## Rules that matter

These are the ones that protect users or keep the app working. Please do not relax them quietly in a cleanup PR.

**Safety for the user's files**

- `adbpull` never modifies or deletes source files on the phone. `adbpush` writes only what its preflight listed and the user confirmed, never deletes anything on the device, and never overwrites silently.
- Never silently rename NTFS-unfriendly or destination-unfriendly filenames. Warn the user and let them decide.
- Keep Mac/destination SHA-256 hashing single-stream and sequential, so external spinning hard drives do not thrash.

**Keeping the app fast and contained**

- Keep the Finder right-click menu fast and non-blocking. No per-volume `stat()` or symlink resolution on the menu path, and keep the safety caps in `FinderSync.swift`.
- Keep all `adb` subprocess work inside the host app (`Sources/App/Shared/Adb/`, `Sources/App/Modules/AdbPull/`, `Sources/App/Modules/AdbPush/`). The sandboxed Finder extension (`Sources/Ext/`) must never run `adb`.
- Keep the modules under `Sources/App/Modules/` isolated behind `AppModule` in `Sources/App/Core/`. Modules should not reach into each other directly; `AppCoordinator` owns which modules are enabled (`module.<id>.enabled`) and shared `adb` code lives in `Sources/App/Shared/Adb/`.

- Every time vendored `byper` is updated in `pathp` (`Vendor/byper/`), apply the exact same changes to the `Unnidentified/byper` repo as well, tag/release them there, and re-sync with `./scripts/sync-byper.sh <tag>` so `Vendor/byper/` never drifts from upstream.

**Compatibility**

- Keep macOS 11.0 compatibility in `build.sh`, `build-split.sh`, `release.sh` and both `Info.plist` files. Gate newer APIs with `#available`.
- Keep pure `adb` logic in `Sources/App/Shared/Adb/CoreLogic.swift`, coordinator/menu logic in `Sources/App/Core/CoordinatorMenuLogic.swift`, pure `dnsgate` logic in `Sources/App/Modules/DnsGate/DnsGateLogic.swift`, `pathcop` defaults in `Sources/App/Modules/Pathcop/PathcopPrefs.swift`, `squares` store logic in `Sources/App/Modules/Squares/SquaresStore.swift`, `paper` store/Markdown analysis in `Sources/App/Modules/Paper/PaperStore.swift`, and `textext` logic in `Sources/App/Modules/TextExt/TextExtLogic.swift`, all covered by `Tests/run-tests.swift`.

**How changes land**

- Follow [CONTRIBUTING.md](../CONTRIBUTING.md): conventional commits with naturally varying title lengths, some short and some longer, as long as the ` (#N)` stays visible in GitHub lists, squash merge, no em dashes, en dashes or emoji anywhere.
- Open a separate GitHub issue for each distinct fix or feature item before starting work, and close each one from its PR using `Fixes #N` so future releases automatically track all resolved issues.
- For every stable release, bump `CFBundleShortVersionString`, `CFBundleVersion`, `release.sh` and `Casks/pathp.rb` together, and write the changelog entry in the release description template (balanced 2- or 3-column visual rows with no solo image row, cumulative `-rc` notes, and verbatim carry-over when graduating from `rc`). See [releasing.md](releasing.md).
- Keep the numbering and naming conventions: versions are plain `X.Y` / `X.Y-rcN` numbers with no `v` prefix and never `.Z` patch suffixes (`2.7-rc1`, `2.7`) in tags, titles, headings and filenames, `CFBundleVersion` is an integer that only goes up, and release asset filenames are lowercase (`pathp-<version>-arm64.pkg`, `pathp-<version>-intel.pkg`, `sha256sums.txt`).

## Releasing, in short

Run `./release.sh --publish` on a Mac, or run the Build workflow on GitHub with `release` ticked. The cask in `Casks/pathp.rb` is updated in this repository by `./scripts/render-cask.sh --write` as part of packaging, and that change gets committed like any other. The full steps, including the release description template, are in [releasing.md](releasing.md).

## The rest of the docs

- [install.md](install.md): installing, first launch, building from source, uninstalling.
- [troubleshooting.md](troubleshooting.md): fixes for the problems people actually hit.
- [limitations.md](limitations.md): known limits, and why some of them are deliberate.
- [architecture.md](architecture.md): how the app is put together, in technical detail.
- [icons.md](icons.md): the app icon design and the full exploration archive.
- [releasing.md](releasing.md): versioning, checks, publishing and the release description template.
- [changelog.md](changelog.md): what changed in each release.
