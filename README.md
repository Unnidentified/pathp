# <img src="assets/icon-light.png" width="85" height="85" align="absmiddle" alt="pathp light icon" /> &nbsp;/&nbsp; <img src="assets/icon.png" width="85" height="85" align="absmiddle" alt="pathp dark icon" /> &nbsp;pathp

[![Build](https://github.com/Unnidentified/pathp/actions/workflows/build.yml/badge.svg)](https://github.com/Unnidentified/pathp/actions/workflows/build.yml)
[![CI](https://github.com/Unnidentified/pathp/actions/workflows/ci.yml/badge.svg)](https://github.com/Unnidentified/pathp/actions/workflows/ci.yml)

**pathp** (`path, paste`: copy from a place, paste in another) is a minimal native macOS utility combining six isolated tools inside one menu bar app (five on Intel):

- **adbpull**: pulls folders or files from a connected Android device over `adb` with a Finder-style expandable list file explorer and optional SHA-256 verification (chunked on Android, sequential single-stream on destination).
- **adbpush**: pushes local files or folders to a connected Android device over `adb` with free-space, overwrite, and filename checks, never deleting anything on the device, and optional SHA-256 verification.
- **pathcop**: adds four Finder right-click actions (Copy Path, Copy Tree, Copy Contents, Copy Filename) with collapsible per-action behavior toggles across your startup disk, Desktop, and external drives (`/Volumes/`).
- **dnsgate**: runs an embedded Cloudflare WARP MASQUE (`usque`) tunnel and encrypted DoH resolver (`NextDNS` or `1.1.1.1`) via a one-time `cfwarpd` LaunchDaemon, with live profile/device config, titlebar progress bar, probe controls, and status details.
- **paper**: keeps a compact clipboard history grid (up to 100 plain-text entries in a 5-column sunk square grid) with zoom-to-fill card inspection, configurable retention and click/copy modes, Pause/Resume, and `0600` local persistence.
- **byper** (Apple Silicon only): vendored from `Unnidentified/byper` (`3.3.2`), adding charge bypass, Low Power Mode, caffeinate conditions, slow charge, and battery telemetry with its own separate menu bar battery pill and popover.

`adbpull`, `adbpush`, `pathcop`, `dnsgate`, `paper`, and `Config` open from pathp's menu bar dropdown (with running indicator checkmarks and `Quit all` at the bottom). `byper` appears in **Config > Modules** and uses its own separate battery pill on the menu bar (disabled as `Apple Silicon only` on Intel Macs). Each module window has a titlebar stay-on-top pin icon and its own quit button (`Quit adbpull` / `Quit adbpush` / `Quit pathcop` / `Quit module`), while the power button inside `byper`'s popover disables only `byper`. The app icon switches automatically between Dark and Light mode, and the standalone `Config` window includes the `Modules` selector (with quick `open` actions), `App icon` (`Auto` / `Dark` / `Light`) selector, and `Start on login` option.

Minimum requirements: macOS 11.0+ on Apple Silicon (`arm64`) or Intel (`x86_64`).

### Install with Homebrew

```bash
brew tap Unnidentified/pathp https://github.com/Unnidentified/pathp.git
brew install --cask Unnidentified/pathp/pathp
```

If you use `adbpull` or `adbpush` and do not have `adb` installed yet:

```bash
brew install --cask android-platform-tools
```
> Released under the [MIT License](LICENSE). Includes vendored [cfwarpd](https://github.com/surendrajat/cfwarpd) (MIT), [byper](https://github.com/Unnidentified/byper) (MIT), and [FiraCode](https://github.com/tonsky/FiraCode) by Nikita Prokopov on Apple Silicon builds (see `Vendor/byper/THIRD_PARTY.md`).
