# <img src="assets/icon-light.png" width="85" height="85" align="absmiddle" alt="pathp light icon" /> &nbsp;/&nbsp; <img src="assets/icon.png" width="85" height="85" align="absmiddle" alt="pathp dark icon" /> &nbsp;pathp

[![Build](https://github.com/Unnidentified/pathp/actions/workflows/build.yml/badge.svg)](https://github.com/Unnidentified/pathp/actions/workflows/build.yml)
[![CI](https://github.com/Unnidentified/pathp/actions/workflows/ci.yml/badge.svg)](https://github.com/Unnidentified/pathp/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

pathp is a simple macOS utility which combines eight simple modules through one menu bar app:

- **adbpull:** allows easy and secure file/folder transfers from an android device to your macbook using `adb` underneath.
- **adbpush:** same as before, but instead of pulling, it pushes files onto android from macOS.
- **pathcop:** adds four right-click actions: `Copy Path`, `Copy Tree`, `Copy Contents`, `Copy Filename` to Finder.
- **dnsgate:** run [`Cloudflare WARP`](https://developers.cloudflare.com/warp-client/get-started/macos/) and [`NextDNS`](https://my.nextdns.io/) at the same time, using just two toggles.
- **squares:** keeps your clipboard history in an intuitive & friendly ui, with an option to pause.
- **paper**: a markdown scratchpad with inline formatting and useful features.
- **textext**: fully local screen-to-text OCR triggered by a global shortcut (default `Shift+Cmd+2`)
- **byper** (Apple Silicon only): vendored from [`Unnidentified/byper`](https://github.com/Unnidentified/byper), adds hardware charge bypass, caffeinate conditions, per-app macOS low-power mode, together with a small bunch of automations.

> 1. Each module window has it's own stay-on-top pin button on their top-right and their own quit button.
> 2. You can disable each module individually (closes background process / removed from menubar popover).
> 3. It's possible to allocate separate menu bar icons for each module, through the `config` window.
> 4. macOS 11.0+ required for both intel / silicon macs. `byper` does not work on intel.
> 5. Both, install or uninstall, using the same [`.pkg`](https://github.com/Unnidentified/pathp/releases/latest) installers.

### Install with Homebrew

```bash
brew tap Unnidentified/pathp https://github.com/Unnidentified/pathp.git
brew install --cask Unnidentified/pathp/pathp
```

If you use `adbpull` or `adbpush` and do not have `adb` installed yet:

```bash
brew install --cask android-platform-tools
```
> Released under the [MIT License](LICENSE). Includes vendored [cfwarpd](https://github.com/surendrajat/cfwarpd) (MIT), [byper](https://github.com/Unnidentified/byper) (MIT), and [FiraCode](https://github.com/tonsky/FiraCode).
