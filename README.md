# <img src="assets/icon-light.png" width="85" height="85" align="absmiddle" alt="pathp light icon" /> &nbsp;/&nbsp; <img src="assets/icon.png" width="85" height="85" align="absmiddle" alt="pathp dark icon" /> &nbsp;pathp

[![Build](https://github.com/Unnidentified/pathp/actions/workflows/build.yml/badge.svg)](https://github.com/Unnidentified/pathp/actions/workflows/build.yml)
[![CI](https://github.com/Unnidentified/pathp/actions/workflows/ci.yml/badge.svg)](https://github.com/Unnidentified/pathp/actions/workflows/ci.yml)

**pathp** (`path, paste`: copy from a place, paste in another) is a minimal native macOS utility (~10 MB) combining three very simple tools inside one menu bar app with separate windows:

- **adbpull**: pulls folders or files from a connected Android device over `adb` with a Finder-style expandable list file explorer and optional SHA-256 verification (chunked on Android, sequential single-stream on destination).
- **adbpush**: pushes local files or folders to a connected Android device over `adb` with free-space, overwrite, and filename checks, never deleting anything on the device, and optional SHA-256 verification.
- **pathcop**: adds four Finder right-click actions (Copy Path, Copy Tree, Copy Contents, Copy Filename) across your startup disk, Desktop, and external drives (`/Volumes/`).

All tools open from the menu bar's dropdown (`adbpull`, `adbpush`, `pathcop`, `Config`, `Quit all`). Each window includes its own quit button (`Quit adbpull` / `Quit adbpush` / `Quit pathcop`) to stop only that module. The app icon switches automatically between Dark and Light mode, and the standalone `Config` window includes the `Auto` / `Dark` / `Light` toggle and `Start on login` option.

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
> Released under the [MIT License](LICENSE).
