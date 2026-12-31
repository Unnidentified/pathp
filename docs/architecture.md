# How pathp is put together

This is the technical tour: what the pieces are, how they talk to each other, and why some of the odd-looking choices were made. If you just want to use or install the app, [install.md](install.md) is the page you want. If you are about to change code, read [handoff.md](handoff.md) first for the short rules, then come back here for the detail.

In one sentence: pathp ("path, paste": copy from a place, place in another) is one native macOS app (`com.gefaass.pathp`) with nine isolated modules inside it (eight on Intel), plus a sandboxed Finder extension (`com.gefaass.pathp.ext`). It is compiled directly with `swiftc`, `clang`, and `go` (for `Vendor/cfwarpd`). There is no Xcode project and there are no third-party runtime package managers.

The modules are adbpull, the pull-only Android transfer window; adbpush, the push-only Android transfer window; pathcop, the Finder right-click actions; dnsgate, the Cloudflare WARP MASQUE (`usque`) and encrypted DoH (`NextDNS` / `1.1.1.1`) controller; squares, the minimal clipboard history window; paper, the live-Markdown scratchpad window; textext, the global-shortcut screen-to-text OCR window; byper (Apple Silicon only, pinned from `Unnidentified/byper` `3.3.2`), the battery and charge bypass module with its own menu bar battery pill; and Config, the narrow settings window with single-column `Modules` (`open`/`close`, `hide`/`show`), Menubar icons configurator, stacked `App icon` control, and `Start on login`. None reaches into the others.

## The pieces

| File | What it does |
|---|---|
| `Sources/App/main.swift` | Starts the app, wires modules into `AppCoordinator`, and handles `--module <id>` / `PATHP_MODULE`. |
| `Sources/App/Core/AppModule.swift` | The small `AppModule` protocol every module follows, plus a helper for the activation policy. |
| `Sources/App/Core/AppCoordinator.swift` | Owns module enable state (`module.<id>.enabled`), the menu bar menu (`adbpull`, `adbpush`, `pathcop`, `dnsgate`, `squares`, `paper`, `textext`, separator, `Config`, `Quit all`), standalone `#N` menubar status item pool (`isVisible` slot preservation), main menu, window/icon policy, and safe quitting. |
| `Sources/App/Core/CoordinatorMenuLogic.swift` | Pure Foundation logic for popover row ordering (`menu.primaryModuleOrder`), menu `hide`/`show` visibility, and standalone `#N` menubar icon numbering/order (`menubarIcons.config`). |
| `Sources/App/Core/StatusMenuPopover.swift` | Borderless non-activating `.darkAqua` neutral frosted menu panel (`NSGlassEffectView` on macOS 26+, `NSVisualEffectView(.menu)` fallback on macOS 11 to 25) with click-hold-drag row reordering, running checkmarks, smooth fade-out dismissal, and a 1x1 `NSPopover` anchor for the native selection capsule. |
| `Sources/App/Core/WindowPinHelper.swift` | Titlebar stay-on-top pushpin accessory button shared across module windows, persisted per module as `module.<id>.pinned`. |
| `Sources/App/Core/TitlebarRectToggleButton.swift` | Shared sharp `15x10.5 pt` animated rectangle toggle button aligned with the pin icon for switching in-place views in `Config` and `paper`. |
| `Sources/App/Shared/Adb/AdbClient.swift` | Finds `adb`, runs it in a cancellable way, detects devices, lists remote files, checks `df -k` free space, checks existing files, and creates remote folders. |
| `Sources/App/Shared/Adb/CoreLogic.swift` | Pure functions with no side effects: parsing, `df -k` parsing, NTFS/Android scanning, pull planning, overwrite diffing, cancel reporting, comparing manifests, formatting. This is the part the unit tests cover. |
| `Sources/App/Shared/Adb/RemoteBrowserSheet.swift` | Shared Finder-style Android file browser sheet with Refresh and optional `directoriesOnly` mode. |
| `Sources/App/Shared/Adb/Verifier.swift` | SHA-256 verification for both pull and push: chunked on the phone, sequential on the Mac/destination. |
| `Sources/App/Modules/Pathcop/` | The pathcop settings window (`PathcopModule.swift`), `PathcopPrefs.swift` defaults/Codable model, preference migration, and starting and stopping the Finder extension (`Quit pathcop`). |
| `Sources/App/Modules/AdbPull/AdbPullWindowController.swift` | The pull-only adbpull window and `Quit adbpull`. |
| `Sources/App/Modules/AdbPull/TransferEngine.swift` | Checks before copying (does the origin exist, how big is it, is there room, are the filenames NTFS-safe), then runs the pull without nesting folders. |
| `Sources/App/Modules/AdbPush/AdbPushWindowController.swift` | The push-only adbpush window, overwrite and filename warnings, and `Quit adbpush`. |
| `Sources/App/Modules/AdbPush/PushEngine.swift` | Push preflight checks (size, device free space, existing overwrites, filename scan), per-file `adb push` with exact cancel state, and reverse SHA-256 verification. |
| `Sources/App/Modules/Byper/ByperModule.swift` | Isolated `arm64`-only wrapper around `ByperHostController` (with an `x86_64` stub reporting `Apple Silicon only`), standalone coexistence detection, and CLI-only admin setup. |
| `Sources/App/Modules/DnsGate/` | Isolated `dnsgate` module: compact `.darkAqua` UI with titlebar progress bar (`DnsGateWindowController.swift`), pure config/probe parsing (`DnsGateLogic.swift`), Unix-socket/probe client (`DnsGateProbeService.swift`), and root installer (`dnsgate-daemon-installer.c`). |
| `Vendor/cfwarpd/` | Vendored Go `cfwarpd` daemon (`usque` MASQUE `utun` + AdGuard `dnsproxy` DoH) compiled into `Contents/Resources/cfwarpd`. |
| `Sources/App/Modules/Squares/` | Isolated `squares` clipboard history module: compact `.darkAqua` tile-grid window (`SquaresModule.swift`) and `0600` JSON store (`SquaresStore.swift`). |
| `Sources/App/Modules/Paper/` | Isolated `paper` live-Markdown scratchpad module: `.darkAqua` editor/settings window with titlebar `save`/settings controls (`PaperModule.swift`) and `0600` JSON store + inline Markdown analyzer (`PaperStore.swift`, auto-migrating `papers.json`). |
| `Sources/App/Modules/TextExt/` | Isolated `textext` screen-to-text OCR module: `.darkAqua` shortcut/preview window (`TextExtModule.swift`) and Carbon hotkey validation / `Vision` OCR helpers (`TextExtLogic.swift`). |
| `Sources/App/Modules/Config/ConfigModule.swift` | The narrow single-column Config window (`Modules` with `open`/`close` and `hide`/`show` controls, `15x10.5 pt` animated titlebar toggle for standalone `#N` Menubar icons, stacked `App icon` dropdown defaulting to Auto, plus `Start on login`), appearance observers, and Dock icon rendering. |
| `Vendor/byper/` | Pinned upstream snapshot of `Unnidentified/byper` `3.3.2` (`UPSTREAM.json` SHA-256 manifest, `LICENSE`, `THIRD_PARTY.md` FiraCode attribution, CLI/helper C sources, SwiftUI sources, and FiraCode TTFs). Compiled on `arm64` only. |
| `scripts/sync-byper.sh` | Refreshes `Vendor/byper/` from a pinned upstream `Unnidentified/byper` tag via `git archive` and regenerates `Vendor/byper/UPSTREAM.json`. |
| `Sources/Ext/FinderSync.swift` | The sandboxed Finder extension that implements the four right-click actions. |
| `Sources/Ext/main.m` | The extension entry point. It just calls `NSExtensionMain`. |
| `Resources/AppIcon*.icns` and `Resources/Assets.car` | The dark and light app icons, with a full-bleed Light, Dark and Tintable asset catalog. `Auto` is the default runtime mode (`AppIcon.icns` stays dark when quit). See [icons.md](icons.md). |
| `Resources/MenuBarIcon.png` and `Resources/MenuBarIcon@2x.png` | The native menu bar glyph, a template image derived from the Bauhaus nested-square app icon. |
| `Resources/ext.entitlements` | The extension sandbox: read-only user-selected files, plus `/` and `/Volumes/` so the menu works on external drives. |
| `Tests/run-tests.swift` | Standalone offline unit tests for `CoreLogic.swift`, `AdbClient.swift`, `CoordinatorMenuLogic.swift`, `DnsGateLogic.swift`, `SquaresStore.swift`, `PaperStore.swift`, `TextExtLogic.swift`, and `PathcopPrefs.swift`. |
| `Casks/pathp.rb`, `Casks/adbpull.rb`, `cask_renames.json` | The embedded Homebrew tap: both casks and the `pathcop` to `pathp` rename mapping, living in this repository. |
| `scripts/render-cask.sh` | Renders `Casks/pathp.rb` from `sha256sums.txt`, or updates it in place with `--write`. |
| `scripts/extract-changelog.py` | Lifts one version's section out of `docs/changelog.md` to become the release description. |
| `build.sh` | Builds `pathp.app` for your own Mac's architecture, targeting macOS 11.0 or newer. |
| `build-split.sh` | Builds both release bundles, `arm64` and `x86_64`, targeting macOS 11.0 or newer. |
| `scripts/build-pkg.sh` | Builds the dual-mode `.pkg` (`Install pathp` and `Uninstall and Purge pathp`) around a split app bundle. |
| `release.sh` | Checks versions match, runs the style check and tests, builds, packages `.pkg` installers and `sha256sums.txt`, and can publish the release. |

## Windows, the menu bar, and quitting

One app process runs all modules, coordinated by `AppCoordinator`. The menu bar item is a native template glyph made from the app icon itself, the Bauhaus nested squares simplified to an 18 point template image with a 2x variant, so macOS tints it correctly in light and dark menu bars. If the bundled glyph ever fails to load, it falls back to the `doc.on.doc` SF Symbol. Its menu lists enabled, unhidden primary modules (`adbpull`, `adbpush`, `pathcop`, `dnsgate`, `squares`, `paper`, `textext`, reorderable by click-hold-drag inside the popover), a separator, `Config`, and `Quit all`, with right-aligned white `checkmark.circle.fill` running indicators next to active modules (`isModuleRunning`).

Opening pathp.app itself, or reopening it with no window visible, shows the Config window, which is the `defaultLaunchModuleId` wired in `main.swift`. Launching as a login item is detected from the open-application Apple event and shows no window at all, just the menu bar item.

The lifecycle rules are simple, and they are what make the two tools feel independent:

- Opening a module window brings only that window forward. The others are left alone.
- Closing a window only hides it. An `adb` transfer already running keeps going in the background, and reopening adbpull shows its live progress again.
- **Quit pathcop** disables and stops only the Finder extension and hides the pathcop window. adbpull and the app itself keep running. Reopening pathcop from the menu bar re-enables the extension.
- **Quit adbpull** cancels any active transfer, after asking first if one is running, resets adbpull, and hides only its window. pathcop and the Finder extension are unaffected.
- When every window is hidden, the app drops to accessory mode: no Dock icon, but the menu bar item and any background work stay alive.
- **Config** (`Modules`) shows a narrow single-column list (`272 pt` wide) to enable or disable `adbpull`, `adbpush`, `pathcop`, `dnsgate`, `squares`, `paper`, `textext` and `byper` individually, persisted as `module.<id>.enabled` (all default to `true`), with `open`/`close` and `hide`/`show` actions beside modules (`byper` has no menu entry so `hide`/`show` is omitted) and `App icon` + `Start on login` stacked below the separator. `Config` itself is always available. Disabling a module hides it from the menu bar and standalone `#N` slot, closes its window, cancels active work after asking, and stops its background activity without erasing its preferences. Clicking `hide` sets `module.<id>.hiddenInMenu` and removes only that module's entry from `pathp`'s popover and main menu while keeping the module running. For `pathcop`, `enabled: false` is written into `prefs.json` and the extension stops watching volumes immediately without restarting Finder.
- **Standalone `#N` menubar icons:** Clicking the sharp `15x10.5 pt` titlebar rectangle button (vertically aligned with the pin icon, animating stiff press-shrink separation, smooth ease-out settle, and solid close transition, or snapping under Reduce Motion) switches `Config` in place to **Menubar icons** (`Menubar icons` heading, stacked `Auto-number sequentially` / `Custom numbering` dropdown, and per-module rows with interactive `#` square toggle slots plus reorder arrows). Clicking the `#` square toggles the standalone `~10 pt` sharp `#N` menubar icon directly in sequential mode, or opens an inline `Off` / `#1`..`#9` menu in custom mode. `AppCoordinator` keeps a pre-allocated status item pool toggled via `isVisible` with explicit `autosaveName` keys (`com.gefaass.pathp.main` and `com.gefaass.pathp.badge.<idx>`) so toggling standalone icons or `byper` preserves menu bar slot order without mutating main icon visibility defaults.
- **Titlebar stay-on-top pin (`WindowPinHelper.swift`):** Every module window (`Config`, `pathcop`, `adbpull`, `adbpush`, `dnsgate`, `squares`, `paper`, `textext`) includes a minimal right-aligned titlebar pushpin button aligned with the traffic lights. Clicking it toggles `NSWindow.Level.floating` and persists `module.<id>.pinned` in `UserDefaults`.
- **byper** (`arm64` only) sets `hasOwnStatusItem = true` and `showInCoordinatorMenu = false`, so it stays out of pathp's dropdown menu and manages its own separate battery pill `NSStatusItem` and `.transient` popover. Disabling `byper` in `Config` (or clicking the power button inside its popover) saves `byp_resume_bypass_on_launch`, runs optional hold release, stops its `caffeinate` child, clears owned `SleepDisabled`, tears down timers/observers/hotkey/`napActivity`, releases `/tmp/byp_gui.<uid>.lock` and `.pid`, and removes only the battery pill while leaving `pathp` and all saved `com.gefaass.byper` preferences intact. `AppCoordinator` remains the sole owner of `NSApp.setActivationPolicy`. On `x86_64`, `ByperModule` compiles as an unsupported stub (`Apple Silicon only`).
- If standalone `byper.app` is already running, `ByperModule` skips creating a duplicate battery pill and shows `standalone app running` in **Config**. When active, `ByperHostController` holds `/tmp/byp_gui.<uid>.lock` so `byper auto run` sees the hosted session and refuses to race it.
- **AppIntents** is linked via `-Xlinker -weak_framework -Xlinker AppIntents` on `arm64` so macOS 11 and 12 still launch without `AppIntents.framework`. `build-split.sh` verifies both weak-linking and non-SUID `0755` permissions on every bundle executable.
- **Quit all**, or `Cmd+Q`, checks whether any module has active work. If a pull or push is running, it asks before cancelling anything. On termination, `byper` runs its full cleanup (stopping `caffeinate`, clearing owned `SleepDisabled`, optional hold release, releasing the GUI lockfile). On an explicit quit, as opposed to logout or reboot, pathcop disables and stops the Finder extension.

One boundary is absolute: all `adb` work runs in the host app, under `Sources/App/Shared/Adb/`, `Sources/App/Modules/AdbPull/` and `Sources/App/Modules/AdbPush/`, `dnsgate` lives under `Sources/App/Modules/DnsGate/` and `Vendor/cfwarpd/`, `squares` lives under `Sources/App/Modules/Squares/`, `paper` lives under `Sources/App/Modules/Paper/`, `textext` lives under `Sources/App/Modules/TextExt/`, and all `byper` code stays `arm64`-only under `Vendor/byper/` and `Sources/App/Modules/Byper/`. The sandboxed Finder extension never runs `adb`, `dnsgate`, `squares`, `paper`, `textext` or `byper`.

## Updating vendored byper

Every time `byper` is updated in `pathp`, apply those same changes to the `Unnidentified/byper` repository first (or in lockstep), tag the corresponding release or cumulative `-rc` there, and sync it back instead of leaving `Vendor/byper/` diverged.

To bump the pinned `Unnidentified/byper` release (currently `3.3.2`, commit `d94d193585af`):

```bash
./scripts/sync-byper.sh <tag>
python3 scripts/check-style.py
./build-split.sh
```

`BYPER_REPO_DIR=/path/to/byper` can be set for offline syncs. Keep `Vendor/byper/UPSTREAM.json` committed with the synced files. FiraCode fonts (`src/app/fonts/FiraCode-*.ttf`) are attributed to Nikita Prokopov (`https://github.com/tonsky/FiraCode`) in `Vendor/byper/THIRD_PARTY.md`.

## How dnsgate works

`dnsgate` controls a local root LaunchDaemon (`com.gefaass.pathp.dnsgate`, running `/usr/local/libexec/pathp-dnsgate` built from `Vendor/cfwarpd/`) over `/var/run/pathp-dnsgate.sock`:

- **One-time install:** On first open (or via **Setup** / **Setup / update daemon...**), `DnsGateProbeService` runs `Contents/Resources/dnsgate-daemon-installer` through `AuthorizationExecuteWithPrivileges` (so Touch ID or admin password approval is attributed to `pathp`), stops Cloudflare's official WARP daemon if active, waits for `launchctl bootout` teardown to finish before bootstrapping, installs `cfwarpd` plus a SHA-256 stamp, writes `~/.config/cfwarp/config.yml`, and loads the LaunchDaemon.
- **Tunnel and DNS control:** `cfwarpd` combines an embedded `usque` MASQUE `utun` tunnel and an AdGuard `dnsproxy` local DoH listener (`127.0.0.1:53`). Toggling WARP sends `start` / `stop` / `restart` over the Unix socket; toggling DNS or picking `NextDNS` / `1.1.1.1` sends `dns <nextdns|cloudflare|default>`, and editing the NextDNS profile ID or device label updates `config.yml` and triggers a live reload when `NextDNS` is active. A titlebar progress bar (`DnsGateTitlebarLoadingController`) animates while daemon toggles or setup operations run, deferring probe UI updates until completion while keeping the `NSSwitch` controls responsive and synchronized.
- **Remembered state auto-restore:** `dnsgate` persists its last active WARP/DNS target separately from temporary teardown (`DnsGateRememberedState`). Clicking **Quit module** stops `cfwarpd` and resets DNS cleanly while marking `stoppedByModuleQuit`; reopening `dnsgate` (or re-enabling it in `Config`) automatically restores the remembered active toggles. Similarly, if toggles were active before `Quit all`, launching `pathp` again restores them automatically; if nothing was active before quit, `pathp` does not autostart the daemon.
- **Live probing and details:** `DnsGateProbeService` checks Cloudflare trace (`cdn-cgi/trace`), `test.nextdns.io`, DoH filtering, and daemon `stats` on demand (clicking **Probe** shows `Probing...`, `Updated`, or `Failed` before returning to `Probe`) or on the `Auto` timer (`1s`, `2s`, `5s`). Hovering the WARP/DNS dots shows quick tooltips, and **Details** opens a `.darkAqua` sheet with full status, counters, **Open Log**, and **Copy**.

## How squares works

`squares` (`Sources/App/Modules/Squares/`, renamed from `paper`) is a minimal plain-text clipboard history module stored on disk in `~/Library/Application Support/pathp/squares.json` with `0600` atomic permissions (automatically migrating any existing `paper.json` and `module.paper.*` `UserDefaults` keys to `module.squares.*`):

- **Pasteboard capture:** polls `NSPasteboard.general.changeCount` every `0.5s` while enabled and unpaused, skipping concealed/auto-generated pasteboard items (`org.nspasteboard.ConcealedType`, `org.nspasteboard.AutoGeneratedType`) and file URLs (`public.file-url`, `NSFilenamesPboardType`). Entries are capped at `32,768` characters and deduplicated (re-copied text moves back to slot `#1` with a refreshed timestamp), up to `100` stored entries.
- **Grid and zoom expansion:** shows numbered white `28x28` tiles inside a `190x190` `#0b0b0c` 5-column sunk square grid (`222x342` window). Clicking a tile copies directly or zooms the tile smoothly to fill the square (`SquaresZoomOverlayView`) with its slot number, relative age, preview snippet, and `Copy` button; clicking outside or pressing Escape collapses it back to its tile.
- **Retention and click controls:** supports `Keep` retention windows (`15 min`, `1 hour`, `6 hours`, `24 hours`, `7 days`, `30 days`, `Always`), `Click` mode (`Copy directly` or `Copy button only`), `Expand square on click` (automatically normalizing `Copy button only` back to `Copy directly` when expand is turned off), `Clear`, `Pause` / `Resume`, and `Quit module`.

## How paper works

`paper` (`Sources/App/Modules/Paper/`) is a minimal `.darkAqua` blank grey live-Markdown scratchpad (`360x420` window):

- **Live inline Markdown formatting:** `PaperStore` classifies headings (`#`-`######`), fenced code blocks, blockquotes, lists/task lists, horizontal rules, inline code, bold/italic/strikethrough, and links without altering the underlying plain Markdown text.
- **Titlebar controls and persistence:** places a sharp white-filled `save` text button (`28x10.5 pt`, matching the slim height of the settings button beside it and flashing `saved` on `.md` export via `NSSavePanel`) and the shared animated `15x10.5 pt` settings rectangle (`TitlebarRectToggleButton`) directly left of the titlebar pin button. Toggling the rectangle swaps in place to `paper settings` (**Hide from screen capture** via `NSWindow.sharingType = .none`, plus `Quit module`). Content and settings auto-save to `~/Library/Application Support/pathp/paper.json` (`0600` permissions, auto-migrated from `papers.json`).

## How textext works

`textext` (`Sources/App/Modules/TextExt/`) is a compact `.darkAqua` screen-to-text OCR utility (`252x250` window):

- **Global hotkey and capture pipeline:** registers a system-wide Carbon hotkey (`RegisterEventHotKey`, defaulting to `Shift+Cmd+2`) with conflict validation against `com.apple.symbolichotkeys` and reserved app keys (`TextExtLogic`), pre-warms `Vision` `VNRecognizeTextRequest` once at launch on `.userInitiated` QoS with a synthetic text bitmap (`warmUpIfNeeded`) so both text detection and Stage 2 recognition/language models compile early, launches interactive `screencapture -i` into a temporary file cleaned up immediately, displays a thin titlebar progress bar (`TitlebarLoadingController`) alongside `Reading text...` while `Vision` OCR runs, and writes the extracted text directly to `NSPasteboard.general`.
- **Window UI:** provides a click-to-record shortcut configurator, `Reset`, manual `Capture region`, `Copy text`, an editable text view of the extracted text (so edits copy straight back out with `Copy text`), and `Quit module`.

## The adaptive app icon

pathp ships three icon files and an asset catalog in `Contents/Resources/`: `AppIcon.icns` and `AppIconDark.icns` for dark, `AppIconLight.icns` for light, and `Assets.car` with explicit Light and Dark appearances, targeting macOS 11.0 or newer. The design story and the full archive are in [icons.md](icons.md).

How the switching works:

- The Config window's App icon control (`Auto`, `Dark`, `Light`) is stored in `UserDefaults` as `appIconMode`, defaulting to `auto` (`Auto`). Start on login lives in the same window.
- In `Auto`, `ConfigModule` watches for appearance changes through `AppleInterfaceThemeChangedNotification`, `AppleIconAppearanceThemeChangedNotification` and KVO on `NSApp.effectiveAppearance`, checking both `AppleInterfaceStyle` and `AppleIconAppearanceTheme`.
- The active icon is rendered straight into `NSApp.dockTile.contentView`, as well as set as `NSApp.applicationIconImage`, and `AppCoordinator` re-applies `ConfigModule`'s chosen icon whenever `NSApp` returns from `.accessory` (hidden Dock) to `.regular` (window open) so the Dock icon never reverts to Dark after closing all windows. Rendering into the Dock tile also preserves the exact slate color when macOS Dock force-dark-icons mode is active.
- **Window appearances:** `Config` and `pathcop` follow system appearance. `adbpull`, `adbpush`, `dnsgate` (and its `Details` sheet), `squares`, `paper`, `textext`, `RemoteBrowserSheet`, the status menu panel, and coordinator quit/disable alerts intentionally lock `.darkAqua` to match the dark palette and `byper`'s dark glass popover.

## Settings, and migrating old ones

Ad-hoc signed builds cannot use Apple App Groups, so the app and the Finder extension share settings through a plain JSON file:

```text
~/Library/Application Support/pathp/prefs.json
```

Because the Finder extension is sandboxed (`~/Library/Containers/com.gefaass.pathp.ext/Data`), `FinderSync.swift` resolves the real user home via `getpwuid(getuid())` so it reads the host app's `~/Library/Application Support/pathp/prefs.json` directly. If that file does not exist yet, it falls back to the container path, `~/Library/Application Support/pathcop/prefs.json`, and then `~/Library/Application Support/CopyPath/prefs.json`. The extension reads the file fresh on every right-click and listens to `com.gefaass.pathp.prefsChanged` distributed notifications, so toggling a checkbox applies immediately without restarting Finder.

Each action in the `pathcop` window (`Copy Path`, `Copy Tree`, `Copy Contents`, `Copy Filename`) also has a smooth disclosure arrow revealing per-action sub-options. The JSON keys are:

- `enabled` (`true`), `copyPath` (`true`), `copyContents` (`true`), `copyTree` (`false`), `copyFilename` (`false`)
- `pathQuoteSpaces` (`true`) and `pathMultiline` (`false`)
- `treeIncludeDates` (`false`) and `treeIncludeHidden` (`false`)
- `contentsMarkdownFences` (`true`) and `contentsIncludeHidden` (`false`)
- `filenameKeepExtension` (`false`) and `filenameMultiline` (`false`)

adbpull keeps its own preferences in `UserDefaults` under `adbpull.*` keys: `originPath`, `destinationPath`, `preserveTimestamps`, `maintainFolderStructure`, `skipNomedia` and `verifySha256`. On first launch they migrate once from the legacy `com.gefaass.pathcop` domain if needed. adbpush keeps separate preferences under `adbpush.*` keys: `originPath`, `destinationPath`, `maintainFolderStructure` and `verifySha256`.

## The four Finder actions

The menu appears when you right-click selected items, a folder background, or a sidebar item. Selected items win over the folder underneath them, which matters on the Desktop and in empty folders.

The menu icons are SF Symbols drawn centered on a shared 16x16 white canvas, with `isTemplate = false`. That keeps wide symbols like `textformat` aligned with the rest and readable whether the menu row is highlighted or not.

**Copy Path** copies the full path, joining multiple selections with spaces. Paths that are empty or contain whitespace or shell metacharacters outside a safe ASCII allowlist are wrapped in POSIX single quotes so the result pastes literally into a shell without variable or command expansion.

**Copy Filename** copies just the file name. If `filenameKeepExtension` is off, the extension is stripped, except for dotfiles, which are left intact. Multiple selections join with spaces.

**Copy Contents** adapts to what you selected. A single text file copies as its raw text. A folder, or several items, copies as a markdown-fenced tree grouped under their longest common folder, with the language tag guessed from the filename, like `Dockerfile` or `Makefile`, or from the extension. Binary files are skipped, first by extension, then by checking the first 8192 bytes for a NUL byte. Text is decoded as UTF-8, then UTF-16, then Mac OS Roman.

**Copy Tree** renders a folder as a box-drawing tree, folders first, then files, alphabetical ignoring case, with modification and creation dates in `d MMM yyyy HH:mm` format. A single file copies as its name plus a date suffix. Hidden files are skipped.

## Safety caps

Right-clicking a huge folder should never hang Finder, so the extension caps its work:

| Limit | Value | Where |
|---|---|---|
| Max tree entries | 5000 | `FinderSync.swift`, `maxTreeEntries` |
| Max tree depth | 8 | `FinderSync.swift`, `maxTreeDepth` |
| Max content files | 200 | `FinderSync.swift`, `maxContentFiles` |
| Max total content bytes | 1,000,000 | `FinderSync.swift`, `maxContentBytes` |
| Max characters per file in a tree | 50,000 | `FinderSync.swift`, `clip` |
| Max bytes read per file | 256,000 | `FinderSync.swift`, `maxSingleFileReadBytes` |

## External drives

Finder only calls a Finder Sync extension for paths under the folders it registered. Registering `/` covers the startup disk, but external drives live under `/Volumes/` and are separate filesystem roots, so they need registering too.

The obvious approach, registering each drive root, has a nasty side effect: macOS replaces that drive's sidebar icon with the app icon. That is Apple bug `FB16171915`, confirmed on macOS 27.3, where both the sidebar chunks in `AppIcon.icns` and extension-level icon keys are ignored.

So pathp registers `/` right away, then scans mounted volumes in the background, skipping `/System/Volumes/*`, and registers each volume's top-level visible folders instead of the root. Drive icons stay native. The trade-off is that loose files at a drive root do not get the menu, as noted in [limitations.md](limitations.md).

Mount, unmount and rename events are observed through `NSWorkspace` notifications, and the menu itself triggers a throttled refresh, at most once every 5 seconds, so a newly created top-level folder or a missed mount event is picked up without slowing the right-click down.

## How adbpull copies

### Browsing and the folder-structure option

The file browser sheet has its own Refresh button, which re-queries the device and reloads the listing in place. Because adbpull is pull-only, typing a Mac path in Origin or an Android path in Destination produces a clear status message instead of a confusing `adb` failure.

**Maintain folder-structure**, the checkbox under Preserve timestamps, decides where a copied folder lands. On, the default, keeps the origin folder itself inside the destination, so copying `Music/newones` into `Desktop` produces `Desktop/newones` with its structure intact. Off pulls the folder contents into the destination without nesting, as described below. Single files land directly in the destination either way, and the choice is persisted as `adbpull.maintainFolderStructure`. Both `adbpull` and `adbpush` use compact `296 pt` wide layouts and suppress initial text-field autofocus on window open.

### Planning the pull, without nesting

A naive `adb pull /src/Folder /dest/Folder` nests into `/dest/Folder/Folder` when the destination folder already exists. adbpull avoids that by planning the pull around the origin folder's children:

- Each planned item is pulled into its parent folder inside the destination, so `Origin/DataBackup` always lands at `Destination/DataBackup`.
- With **Skip `.nomedia`** on, folders with no `.nomedia` inside stay as single whole-folder pulls, which keeps full USB 3 throughput. Only folders that contain a `.nomedia` file are split into their clean children, so `.nomedia` never lands on the destination.
- A single selected file is pulled straight into the destination folder, and only that file is verified.

### Checks before copying

Before anything is copied, `TransferEngine.preflight` runs three checks:

1. The remote path exists and is a folder or a regular file, and its exact size in bytes is inventoried.
2. The destination has enough free space. If not, the transfer stops cleanly before writing anything.
3. Every relative path is scanned for NTFS-unfriendly names: `<>:"\|?*`, control characters (`0x00`-`0x1F`), reserved Windows device names (`CON`, `PRN`, `AUX`, `NUL`, `COM1`-`COM9`, `LPT1`-`LPT9`), trailing dots, and trailing spaces. If any are found, an alert shows examples and asks whether to continue or cancel. Nothing is renamed either way.

### Verifying with SHA-256

With **Verify SHA-256 after transfer** on, both sides are hashed at the same time, on background queues:

- On the phone, `sha256sum` runs sequentially in chunks capped at 40 files and 16 KB of quoted UTF-8 arguments per shell call, reporting live progress, speed, and ETA.
- On the destination, hashing is single-threaded with an 8 MB buffer, reading files in sorted order. That keeps reads sequential, so an external spinning hard drive does not thrash. This is a deliberate rule, not an oversight.
- Paths are normalized to Unicode NFC on both sides before comparing, so Android NFC names and macOS NFD names do not produce false mismatches. `.DS_Store` files on the destination are ignored.

## How adbpush copies

`adbpush` mirrors `adbpull` in reverse as its own isolated module under `Sources/App/Modules/AdbPush/`, with separate `adbpush.*` preferences and no shared state with `adbpull.*`:

- **Preflight checks:** scans the local Mac origin (skipping `.DS_Store`), checks Android free space via `df -k` (walking up to parent folders if the target does not exist yet), checks which destination paths already exist on the device, and flags Android/NTFS-unfriendly filenames without renaming them.
- **Explicit confirmations:** warns and lists existing files before overwriting anything on the device, and never deletes files on the phone (no sync-delete mode).
- **No fake flags:** `adb push` does not support `-a` (preserve timestamps), so `adbpush` only offers **Maintain folder-structure** (default on) and **Verify SHA-256 after transfer** (default on).
- **Per-file execution and cancel reporting:** pushes files one by one after creating directories with `mkdir -p`, so cancelling mid-transfer reports the exact count of written files, the single interrupted file (if any), and files that never started.
- **Verification:** hashes the Mac origin sequentially with `CC_SHA256` (avoiding HDD thrashing) while hashing only the pushed files on the device with chunked `sha256sum` (up to 40 files / 16 KB per call), comparing NFC-normalized paths so unrelated pre-existing phone files are ignored.

## Starting the app, and Start on login

`Sources/App/main.swift` sets `NSApplication.shared.delegate` directly instead of using `@main`. Without a main nib file, `@main` never calls `applicationDidFinishLaunching`, so the manual wiring is what makes the app start at all. A minimal App and Edit main menu is installed so `Cmd+Q` and `Cmd+C`, `Cmd+V`, `Cmd+X` and `Cmd+A` work in both windows.

Start on login uses the newest API each macOS version allows, gated behind `#available(macOS 13.0, *)`:

- macOS 13 and newer: `SMAppService.mainApp` register, unregister and status.
- macOS 11 and 12: the older `LSSharedFileList` session login items.
