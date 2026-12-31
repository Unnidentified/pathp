# Limitations

The known limits of pathp, grouped by area. A few of these are deliberate trade-offs, and those say why. If something here looks like a bug you are hitting, [troubleshooting.md](troubleshooting.md) may have the fix.

## Finder menu

- **Loose files at the root of an external drive do not get the menu.** The menu works on and inside every folder on the drive, but not on files sitting directly at the drive root, and not on the empty root background. This is deliberate: registering the drive root itself makes macOS replace the drive's sidebar icon with the pathp icon (Apple bug `FB16171915`), so the extension registers each drive's top-level folders instead. One side effect: dragging one of those top-level folders into Sidebar Favorites shows the pathp icon on that folder.
- **Copy Tree and Copy Contents have safety caps.** Copy Tree stops at 5000 entries or a depth of 8. Copy Contents stops at 200 files, 1 MB in total, 256 KB read per file, or 50,000 characters per file in a tree. Hidden files are skipped while walking folders. The caps keep a right-click from hanging Finder on a huge folder.
- **The extension is sandboxed.** It has read-only access to user-selected files, `/` and `/Volumes/`. Special virtual filesystems outside those roots may not show the menu.
- **macOS 11.0 is the minimum.** The interface relies on SF Symbols and `UniformTypeIdentifiers`, so older macOS versions are unsupported.

## Signing and first launch

- **Builds are ad-hoc signed, not notarized.** They are signed locally with `codesign -s -`, so DMG or Homebrew installs may be quarantined until you run `xattr -cr /Applications/pathp.app` once (the `.pkg` installer clears quarantine automatically).
- **The Finder extension may need a manual toggle.** Installing via `.pkg` registers and enables `com.gefaass.pathp.ext` with `pluginkit`, though macOS may still ask you to enable pathp once under **System Settings > General > Login Items & Extensions > Finder Extensions** after DMG/Homebrew installs.
- **The Finder icon is static when pathp is not running.** While pathp runs, the app icon follows your App icon setting (`Light` by default, or `Auto` and `Dark`). When it is not running, Finder shows the bundled `AppIcon.icns`, which is the dark version.

## adbpull, adbpush and Android

- **`adb` is not bundled.** Both modules look for `adb` on your `PATH` and in the usual install folders (`~/Downloads/platform-tools/adb`, `/opt/homebrew/bin/adb`, `/usr/local/bin/adb`, the Android SDK). Install Android Platform Tools separately if you do not have it.
- **Unfriendly filenames are never renamed for you.** If a path contains `<>:"\|?*` or control characters, uses a reserved Windows device name (`CON`, `PRN`, `AUX`, `NUL`, `COM1`-`COM9`, `LPT1`-`LPT9`), or ends with a dot or a space, pathp warns you before copying and lets you continue or cancel. Your filenames stay exactly as they are.
- **Direction safety:** `adbpull` never modifies or deletes anything on the Android device. `adbpush` writes only the files its preflight listed and you confirmed, never deletes anything on the phone, and does not offer **Preserve timestamps** because `adb push` has no `-a` flag.
- **macOS `.DS_Store` files are skipped on push.** Other dotfiles (such as `.nomedia`) are pushed if present so Android MediaStore behavior stays predictable.
- **Standalone cask:** `adbpush` is bundled inside `pathp` only (no separate standalone cask).
- **Dark-only windows:** `adbpull`, `adbpush`, `dnsgate`, `squares`, `papers`, `textext`, `RemoteBrowserSheet`, the status menu panel, and coordinator quit/disable alerts intentionally lock `.darkAqua` regardless of system Light mode, matching `byper`'s dark glass popover. `Config` and `pathcop` follow system appearance.

## byper module (Apple Silicon only)

- **Intel Macs are unsupported for `byper`.** Intel (`x86_64`) builds omit all `byper` code, helper binaries, FiraCode fonts, and extra frameworks, and display `byper` disabled with `Apple Silicon only` in **Config**.
- **Bypass requires SIP debug relaxation and a SUID CLI.** Charge bypass needs `csrutil enable --without debug` (set in Recovery) and `/usr/local/bin/byper` owned by `root:wheel` with mode `4755`. `pathp.app` itself stays unprivileged (`0755`) and never prompts on background polls.
- **Standalone coexistence.** Do not run standalone `byper.app` and pathp's `byper` module at the same time. If standalone `byper.app` is already running, `pathp` avoids a duplicate battery pill and shows `standalone app running` in **Config**. Running `brew uninstall --cask byper` removes `/usr/local/bin/byper`, after which pathp's module will show `CLI setup needed` until reinstalled.
- **Building `arm64` requires the macOS 26+ SDK.** `byper`'s Liquid Glass popover uses `.glassEffect(...)` (with a solid dark fallback at runtime on macOS 11 through 25). Building the `x86_64` bundle works on macOS 15+ SDKs.

## dnsgate module

- **Requires a one-time LaunchDaemon install.** Managing a `utun` interface and binding `127.0.0.1:53` requires root privileges, so `dnsgate` installs `cfwarpd` via `dnsgate-daemon-installer` on first setup (`AuthorizationExecuteWithPrivileges`, supporting Touch ID). After setup, toggling WARP or switching DNS runs over `/var/run/pathp-dnsgate.sock` with no prompts.
- **Official Cloudflare WARP coexistence.** If Cloudflare WARP's background daemon (`com.cloudflare.1dot1dot1dot1.macos.warp.daemon`) is loaded when installing `dnsgate`, the installer stops and unloads it so the two `utun` tunnels do not conflict.
- **Building requires Go.** Compiling `Vendor/cfwarpd` in `build.sh` and `build-split.sh` requires Go 1.26+ (`Vendor/cfwarpd/go.mod`).

## squares module

- **Plain text only, capped at 100 entries.** `squares` (renamed from `paper`) stores UTF-8 text snippets up to `32,768` characters in `~/Library/Application Support/pathp/squares.json` (`0600` permissions, automatically migrated from `paper.json`) and keeps up to `100` unique entries (oldest evicted past 100, or expired by the `Keep` retention setting).
- **Concealed, auto-generated, and file items are ignored.** Clipboard entries tagged with `org.nspasteboard.ConcealedType`, `org.nspasteboard.AutoGeneratedType`, `public.file-url`, or `NSFilenamesPboardType` are skipped intentionally so passwords and Finder file copies are not logged.

## papers module

- **Plain-text Markdown file backing.** `papers` stores your scratchpad text and settings locally in `~/Library/Application Support/pathp/papers.json` (`0600` permissions) and renders inline Markdown formatting dynamically without rewriting the underlying Markdown syntax.
- **Hide from screen capture.** Toggling **Hide from screen capture** sets `NSWindow.sharingType` to `.none` so macOS screenshots and screen recordings omit the `papers` window contents.

## textext module

- **System shortcut conflicts and Screen Recording.** `textext` registers a global hotkey via Carbon (`RegisterEventHotKey`, default `Shift+Cmd+2`) without Accessibility permissions, then runs `screencapture -i` and `Vision` (`VNRecognizeTextRequest`). If macOS already binds the chosen shortcut in System Settings (`com.apple.symbolichotkeys`) or another app owns it, pick another shortcut in `textext`; the `.pkg` installer requests Screen Recording access once up front, while DMG/Homebrew installs prompt on first capture.

## Testing

- **Some things are only verified by hand.** The offline unit tests in `Tests/run-tests.swift` cover `adbpull` parsing, NTFS scanning, pull planning, manifest comparison, `dnsgate` config/probe parsing/remembered state, `SquaresStore` migration/retention/dedup/normalization, `PapersStore` + inline Markdown analysis, `TextExtLogic` shortcut validation + `Vision` OCR, `PathcopPrefs` defaults, and `CoordinatorMenuLogic` ordering/menubar badge numbering, while CI verifies builds and signatures (`macos-15-intel` for `x86_64`, `macos-latest` for `arm64`). The Finder right-click interface, real USB phone transfers, macOS 11/12 runtime, native Intel Mac runtime, live `utun`/DoH daemon switching, and fresh SIP-enabled admin prompt flow still need manual testing on hardware.
