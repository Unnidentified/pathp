# <img src="assets/icon-light.png" width="85" height="85" align="absmiddle" alt="pathp light icon" /> &nbsp;/&nbsp; <img src="assets/icon.png" width="85" height="85" align="absmiddle" alt="pathp dark icon" /> &nbsp;pathp

[![Build](https://github.com/Unnidentified/pathp/actions/workflows/build.yml/badge.svg)](https://github.com/Unnidentified/pathp/actions/workflows/build.yml)
[![CI](https://github.com/Unnidentified/pathp/actions/workflows/ci.yml/badge.svg)](https://github.com/Unnidentified/pathp/actions/workflows/ci.yml)

**pathp** (`path, paste`: copy from a place, paste in another) is a minimal native macOS utility combining eight isolated tools inside one menu bar app (seven on Intel):

- **adbpull**: pulls folders or files from a connected Android device over `adb` with a Finder-style expandable list file explorer and optional SHA-256 verification (chunked on Android, sequential single-stream on destination).
- **adbpush**: pushes local files or folders to a connected Android device over `adb` with free-space, overwrite, and filename checks, never deleting anything on the device, and optional SHA-256 verification.
- **pathcop**: adds four Finder right-click actions (Copy Path, Copy Tree, Copy Contents, Copy Filename) with collapsible per-action behavior toggles across your startup disk, Desktop, and external drives (`/Volumes/`).
- **dnsgate**: runs an embedded Cloudflare WARP MASQUE (`usque`) tunnel and encrypted DoH resolver (`NextDNS` or `1.1.1.1`) via a one-time `cfwarpd` LaunchDaemon, remembering active tunnel/DNS state across `Quit module` and `Quit all`, with live profile/device config, titlebar progress bar, probe controls, and status details.
- **squares** (formerly `paper`): keeps a compact clipboard history grid (up to 100 plain-text entries in a 5-column sunk square grid) with zoom-to-fill card inspection, configurable retention and click/copy modes, Pause/Resume, and `0600` local persistence (`squares.json`, auto-migrated from `paper.json`).
- **papers**: a blank grey live-Markdown scratchpad with real-time inline formatting, compact `15x10.5 pt` titlebar `save` (`.md` export) and settings buttons, `Hide from screen capture`, and `0600` local auto-save (`papers.json`).
- **textext**: screen-to-text OCR triggered by a global shortcut (default `Shift+Cmd+2`) or manual capture button, running interactive region capture and macOS `Vision` OCR straight to the clipboard with a quick preview.
- **byper** (Apple Silicon only): vendored from `Unnidentified/byper` (`3.3.2`), adding charge bypass, Low Power Mode, caffeinate conditions, lid-sleep control, automations, and battery telemetry with its own separate menu bar battery pill and popover.

`adbpull`, `adbpush`, `pathcop`, `dnsgate`, `squares`, `papers`, `textext`, and `Config` open from pathp's menu bar dropdown (with draggable row order, running indicator checkmarks, and `Quit all` at the bottom). `byper` appears in **Config > Modules** and uses its own separate battery pill on the menu bar (disabled as `Apple Silicon only` on Intel Macs). Each module window has a titlebar stay-on-top pin icon and its own quit button (`Quit adbpull` / `Quit adbpush` / `Quit pathcop` / `Quit module`), while the power button inside `byper`'s popover disables only `byper`. The app icon defaults to `Light` (with `Auto` and `Dark` options), and the narrow single-column `Config` window includes `Modules` (`open`/`close` and `hide`/`show` controls), a `15x10.5 pt` titlebar toggle for standalone `#1`/`#2`/`#3` menubar icons, `App icon`, and `Start on login`.

Minimum requirements: macOS 11.0+ on Apple Silicon (`arm64`) or Intel (`x86_64`). Use the `.pkg` installer/uninstaller from [Releases](https://github.com/Unnidentified/pathp/releases/latest) for one-shot setup of `dnsgate`, `byper`, Finder integration, and quarantine removal (or clean full uninstall), or install from `.dmg` / Homebrew below.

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
