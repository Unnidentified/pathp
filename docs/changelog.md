# Changelog

What changed in each release of pathp (formerly pathcop), newest first.

From 2.2 onwards, each entry is written in the release description template from [releasing.md](releasing.md): `app:` changes first, visual evidence in the middle when there is something to show, then the full `repo:` list and the compare link. That is deliberate. The entry here is the text that becomes the GitHub Release description, so the two never drift apart. Older entries keep the format they shipped with.

## 2.4

#### app:
- Added the isolated, toggleable `byper` module on Apple Silicon (vendored from `Unnidentified/byper` `3.3.0`) with its own separate menu bar battery pill, Liquid Glass popover, FiraCode fonts, CLI-only admin installer, per-uid GUI presence lockfile, standalone `byper.app` coexistence detection (`standalone app running`), and a disabled `Apple Silicon only` placeholder stub on Intel builds (`~10 MB` Intel vs `~13 MB` arm64) ([#117](https://github.com/Unnidentified/pathp/pull/117), [#118](https://github.com/Unnidentified/pathp/pull/118), [#119](https://github.com/Unnidentified/pathp/pull/119), [#120](https://github.com/Unnidentified/pathp/pull/120))
- Fail SHA-256 verification if any expected file is omitted from either manifest or if duplicate normalized paths appear ([#92](https://github.com/Unnidentified/pathp/pull/92))
- Detect case-only overwrite collisions on case-insensitive Android storage in `adbpush` preflight ([#93](https://github.com/Unnidentified/pathp/pull/93))
- Guard `df -k` byte conversion and `formatEta` against integer overflow traps and negative values ([#94](https://github.com/Unnidentified/pathp/pull/94), [#95](https://github.com/Unnidentified/pathp/pull/95))
- Chunk remote `mkdir -p` and `sha256sum` shell calls by a 16 KB UTF-8 byte budget alongside the 40-item cap ([#96](https://github.com/Unnidentified/pathp/pull/96))
- Surface real device errors in `remotePathKind` instead of reporting missing path, and shorten offline status text to `Device <serial> is offline.` ([#98](https://github.com/Unnidentified/pathp/pull/98), [#104](https://github.com/Unnidentified/pathp/pull/104))
- Parse GNU/toybox backslash-escaped `sha256sum` lines and require whitespace or end of line after 64-hex digests ([#99](https://github.com/Unnidentified/pathp/pull/99))
- Close the cancel race between `register` and `proc.run()`, guard `pollTimer` against late updates, and fix `runProcess` pipe FD leak ([#59](https://github.com/Unnidentified/pathp/pull/59), [#100](https://github.com/Unnidentified/pathp/pull/100))
- Use POSIX single-quoting in Copy Path for special characters and whitespace, cap FinderSync `readText` at 256 KB, avoid double sniffing, and fix the false truncation line at exactly 200 files ([#101](https://github.com/Unnidentified/pathp/pull/101), [#102](https://github.com/Unnidentified/pathp/pull/102), [#112](https://github.com/Unnidentified/pathp/pull/112))
- Combine quit warnings across all busy modules and use verification wording when only SHA-256 verification is running ([#103](https://github.com/Unnidentified/pathp/pull/103))
- Walk up multiple missing ancestor folders when opening `RemoteBrowserSheet`, and update helper copy from `triangle` to `arrow` ([#105](https://github.com/Unnidentified/pathp/pull/105), [#107](https://github.com/Unnidentified/pathp/pull/107))
- Flag Windows reserved device names and control characters in the NTFS scanner, clamp negative sizes in `parseRemoteEntries`, and honor explicit `Light` in `AppleIconAppearanceTheme` ([#108](https://github.com/Unnidentified/pathp/pull/108), [#109](https://github.com/Unnidentified/pathp/pull/109), [#110](https://github.com/Unnidentified/pathp/pull/110))
- Drain `autoreleasepool` per transfer item, decode non-UTF8 process output lossily, and show sub-KB/s speeds in `B/s` ([#111](https://github.com/Unnidentified/pathp/pull/111), [#115](https://github.com/Unnidentified/pathp/pull/115), [#116](https://github.com/Unnidentified/pathp/pull/116))
- Also includes live chunked phone SHA-256 progress with `Stop verification` and two-line transfer status from after `2.3` ([#64](https://github.com/Unnidentified/pathp/pull/64), [#65](https://github.com/Unnidentified/pathp/pull/65))

</br>

| Offline status before | Offline status after |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/800f487b27ee102e1f705ac5536995bbb040c9d5/pr-78/before.png" width="400" alt="Offline status truncated mid-sentence" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/800f487b27ee102e1f705ac5536995bbb040c9d5/pr-78/after.png" width="400" alt="Shortened offline status fits on one line" /> |

| Browser fallback before | Browser fallback after |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/a99d7a26fb2ba3377f6274b3a7cd031117153845/pr-79/before.png" width="400" alt="Browser stopped after one missing parent folder" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/c75d4626b36b4e7d83004ecf4bc914f0be3c8c8e/pr-106/after.png" width="400" alt="Browser walked up to /storage/emulated/0 and says arrow" /> |

| Dual menu bar (`pathp` + `byper`) | Hosted `byper` popover |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.4/menubar-dual.png" width="240" alt="pathp icon and byper battery pill side by side in the menu bar" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.4/byper-popover.png" width="240" alt="Hosted byper Liquid Glass popover with FiraCode fonts and thermal sparkline" /> |

| `Config` window (`arm64`) | `Config` window (`x86_64`) |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.4/config.png" width="360" alt="Config window on arm64 with adbpull, adbpush, pathcop, and byper enabled" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.4/config-intel.png" width="360" alt="Config window on x86_64 with byper disabled as Apple Silicon only" /> |

#### repo:
* chore: prepare 2.4 release and notes by @Unnidentified in [#121](https://github.com/Unnidentified/pathp/pull/121)
* docs: document byper module and sync workflow by @Unnidentified in [#120](https://github.com/Unnidentified/pathp/pull/120)
* feat: integrate byper module for arm64 builds by @Unnidentified in [#119](https://github.com/Unnidentified/pathp/pull/119)
* feat: add module host flags and status notes by @Unnidentified in [#118](https://github.com/Unnidentified/pathp/pull/118)
* chore: vendor byper 3.3.0 upstream snapshot by @Unnidentified in [#117](https://github.com/Unnidentified/pathp/pull/117)
* fix: format sub-KB/s transfer speeds in B/s by @Unnidentified in [#116](https://github.com/Unnidentified/pathp/pull/116)
* fix: decode non-UTF8 process output lossily by @Unnidentified in [#115](https://github.com/Unnidentified/pathp/pull/115)
* refactor: drop unused skipNomedia parameter by @Unnidentified in [#114](https://github.com/Unnidentified/pathp/pull/114)
* docs: sync stale references with adbpush and Quit all by @Unnidentified in [#113](https://github.com/Unnidentified/pathp/pull/113)
* fix: avoid double sniff and false 200 truncation by @Unnidentified in [#112](https://github.com/Unnidentified/pathp/pull/112)
* fix: drain autoreleasepool per transfer item by @Unnidentified in [#111](https://github.com/Unnidentified/pathp/pull/111)
* fix: honor explicit light icon appearance theme by @Unnidentified in [#110](https://github.com/Unnidentified/pathp/pull/110)
* fix: clamp negative sizes in parseRemoteEntries by @Unnidentified in [#109](https://github.com/Unnidentified/pathp/pull/109)
* fix: flag NTFS reserved names and control chars by @Unnidentified in [#108](https://github.com/Unnidentified/pathp/pull/108)
* fix: say arrow instead of triangle in browser by @Unnidentified in [#107](https://github.com/Unnidentified/pathp/pull/107)
* fix: walk up multiple ancestors in browser sheet by @Unnidentified in [#105](https://github.com/Unnidentified/pathp/pull/105)
* fix: shorten offline device status message by @Unnidentified in [#104](https://github.com/Unnidentified/pathp/pull/104)
* fix: combine quit warnings across busy modules by @Unnidentified in [#103](https://github.com/Unnidentified/pathp/pull/103)
* fix: cap FinderSync readText file size by @Unnidentified in [#102](https://github.com/Unnidentified/pathp/pull/102)
* fix: shell-quote special chars in copy path by @Unnidentified in [#101](https://github.com/Unnidentified/pathp/pull/101)
* fix: close cancel race and guard poll timer by @Unnidentified in [#100](https://github.com/Unnidentified/pathp/pull/100)
* fix: parse escaped sha256 lines and delimiters by @Unnidentified in [#99](https://github.com/Unnidentified/pathp/pull/99)
* fix: surface device errors in remotePathKind by @Unnidentified in [#98](https://github.com/Unnidentified/pathp/pull/98)
* ci: switch check runner to macos-15-intel by @Unnidentified in [#97](https://github.com/Unnidentified/pathp/pull/97)
* fix: chunk remote shell calls by byte size by @Unnidentified in [#96](https://github.com/Unnidentified/pathp/pull/96)
* fix: clamp formatEta to avoid int overflow by @Unnidentified in [#95](https://github.com/Unnidentified/pathp/pull/95)
* fix: guard df byte conversion against overflow by @Unnidentified in [#94](https://github.com/Unnidentified/pathp/pull/94)
* fix: detect case-insensitive overwrites by @Unnidentified in [#93](https://github.com/Unnidentified/pathp/pull/93)
* fix: fail verification on missing expected hashes by @Unnidentified in [#92](https://github.com/Unnidentified/pathp/pull/92)
* test: pin CoreLogic edge case behavior by @Unnidentified in [#91](https://github.com/Unnidentified/pathp/pull/91)
* feat: live phone SHA-256 progress and stop by @Unnidentified in [#65](https://github.com/Unnidentified/pathp/pull/65)
* fix: format transfer status on two lines by @Unnidentified in [#64](https://github.com/Unnidentified/pathp/pull/64)
* docs: let commit and PR title lengths vary naturally by @Unnidentified in [#63](https://github.com/Unnidentified/pathp/pull/63)
* docs: use app and repo release headers by @Unnidentified in [#60](https://github.com/Unnidentified/pathp/pull/60)
* fix: close runProcess pipes and wrap errors by @Unnidentified in [#59](https://github.com/Unnidentified/pathp/pull/59)
* docs: match 2.2 screenshot framing in 2.3 by @Unnidentified in [#56](https://github.com/Unnidentified/pathp/pull/56)
* chore: update pathp cask hashes for 2.3 by @Unnidentified in [#55](https://github.com/Unnidentified/pathp/pull/55)

> Full Changelog: [2.3...2.4](https://github.com/Unnidentified/pathp/compare/2.3...2.4)

## 2.3

#### app:
- Added the isolated `adbpush` module for pushing Mac files or folders to Android with device free-space checks, explicit overwrite warnings, filename compatibility warnings, exact cancel state reporting, no deletion on the device, and reverse SHA-256 verification ([#48](https://github.com/Unnidentified/pathp/pull/48), [#49](https://github.com/Unnidentified/pathp/pull/49))
- Renamed `Theme` to `Config`, moved `Start on login` into `Config`, added per-module enable/disable checkboxes (`adbpull`, `adbpush`, `pathcop`) that stop background work immediately and update Finder without a restart, and renamed `Quit both` to `Quit all` ([#35](https://github.com/Unnidentified/pathp/pull/35), [#49](https://github.com/Unnidentified/pathp/pull/49), [#53](https://github.com/Unnidentified/pathp/pull/53))
- Clicking `pathp.app` now opens `Config` instead of `pathcop`, while login-item launches stay silently in the menu bar ([#36](https://github.com/Unnidentified/pathp/pull/36))
- Replaced the `doc.on.doc` menu bar icon with a native Bauhaus template glyph derived from the app icon ([#42](https://github.com/Unnidentified/pathp/pull/42))
- Fixed black side bars on the `pathp.app` icon preview in Finder by rebuilding `Resources/Assets.car` from a full-bleed Light/Dark/Tintable `AppIcon.icon` bundle ([#41](https://github.com/Unnidentified/pathp/pull/41))
- Added **Maintain folder-structure** (now on by default in both `adbpull` and `adbpush`) and added a **Refresh** button to the Android file browser sheet ([#38](https://github.com/Unnidentified/pathp/pull/38), [#39](https://github.com/Unnidentified/pathp/pull/39), [#52](https://github.com/Unnidentified/pathp/pull/52))
- Removed the pull-direction swap button from `adbpull` (keeping hand-typed wrong-direction validation) and shortened the unauthorized status text to `Device <serial> is unauthorized.` ([#34](https://github.com/Unnidentified/pathp/pull/34), [#47](https://github.com/Unnidentified/pathp/pull/47))
- Embedded `Casks/pathp.rb`, `Casks/adbpull.rb`, and `cask_renames.json` directly in this repository and retired `Unnidentified/homebrew-tap` ([#43](https://github.com/Unnidentified/pathp/pull/43))

</br>

| Menu bar | Native Bauhaus glyph |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.3/menubar.png" width="212" alt="Menu bar dropdown with adbpull, adbpush, pathcop, Config, and Quit all" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.3/menubar-icon.png" width="360" alt="Native Bauhaus template menu bar glyph on dark and light bars" /> |

| `Config` window | `pathcop` window |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.3/config.png" width="400" alt="Config window with Modules selector, App icon, and Start on login" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.3/pathcop.png" width="400" alt="pathcop window without Start on login" /> |

| `adbpull` window | `adbpush` window |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.3/adbpull.png" width="400" alt="adbpull window with Maintain folder-structure on by default and no swap button" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.3/adbpush.png" width="400" alt="adbpush window with Maintain folder-structure on by default and Verify SHA-256" /> |

#### repo:
* feat: add module enable selector to Config by @Unnidentified in [#53](https://github.com/Unnidentified/pathp/pull/53)
* feat: maintain folder-structure on by default by @Unnidentified in [#52](https://github.com/Unnidentified/pathp/pull/52)
* feat: add adbpush module and Quit all by @Unnidentified in [#49](https://github.com/Unnidentified/pathp/pull/49)
* refactor: extract shared adb helpers by @Unnidentified in [#48](https://github.com/Unnidentified/pathp/pull/48)
* chore: remove adbpull swap button by @Unnidentified in [#47](https://github.com/Unnidentified/pathp/pull/47)
* docs: friendlier docs, release template by @Unnidentified in [#44](https://github.com/Unnidentified/pathp/pull/44)
* feat: embed Homebrew cask in pathp repo by @Unnidentified in [#43](https://github.com/Unnidentified/pathp/pull/43)
* feat: add native Bauhaus menu bar icon by @Unnidentified in [#42](https://github.com/Unnidentified/pathp/pull/42)
* fix: fix app icon preview black side bars by @Unnidentified in [#41](https://github.com/Unnidentified/pathp/pull/41)
* feat: add origin and destination swap button by @Unnidentified in [#40](https://github.com/Unnidentified/pathp/pull/40)
* feat: add maintain folder-structure option by @Unnidentified in [#39](https://github.com/Unnidentified/pathp/pull/39)
* feat: add refresh button to browser sheet by @Unnidentified in [#38](https://github.com/Unnidentified/pathp/pull/38)
* fix: open Config window on app launch by @Unnidentified in [#36](https://github.com/Unnidentified/pathp/pull/36)
* feat: rename Theme to Config with login item by @Unnidentified in [#35](https://github.com/Unnidentified/pathp/pull/35)
* fix: shorten unauthorized device status by @Unnidentified in [#34](https://github.com/Unnidentified/pathp/pull/34)
* chore: lowercase sha256sums filename by @Unnidentified in [#24](https://github.com/Unnidentified/pathp/pull/24)

> Full Changelog: [2.2...2.3](https://github.com/Unnidentified/pathp/compare/2.2...2.3)

## 2.2

#### app:
- Split the host app into isolated modules under `Sources/App/Modules/` (`Pathcop`, `AdbPull`, `Theme`) wired through `AppCoordinator` in `Sources/App/Core/` ([#15](https://github.com/Unnidentified/pathp/pull/15))
- Added a dedicated `Theme` menu bar item and standalone window (`App icon`: `Auto` / `Dark` / `Light`), placed right above `Quit both` ([#15](https://github.com/Unnidentified/pathp/pull/15))
- Replaced `Quit both` inside the `pathcop` window with `Quit pathcop` (disables only the Finder extension and closes the window) and added `Quit adbpull` inside the `adbpull` window (cancels/resets only `adbpull`), keeping `Quit both` in the menu bar ([#15](https://github.com/Unnidentified/pathp/pull/15))
- Moved `Filenames keep extension` directly underneath and indented under `Copy Filename`, above `Start on login` ([#16](https://github.com/Unnidentified/pathp/pull/16))
- Shortened `adbpull` no-device status text to strictly `No Android device connected` and tightened the spacing below the `Android transfer` heading ([#16](https://github.com/Unnidentified/pathp/pull/16))
- Removed the parenthesized device serial from the single-device `Connected:` status line in `adbpull` ([#23](https://github.com/Unnidentified/pathp/pull/23))
- Fixed macOS Dock dark-icon / force-dark-icons crushing the dark `#3D5462` Slate icon by bundling an explicit Light/Dark `Assets.car` icon set alongside `NSDockTile` rendering ([#17](https://github.com/Unnidentified/pathp/pull/17))

</br>

| Menu bar | Standalone Theme window |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.2/menubar.png" width="212" alt="Menu bar dropdown with Theme item" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.2/theme.png" width="480" alt="Standalone Theme window" /> |

| `pathcop` window | `adbpull` window |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.2/pathcop.png" width="440" alt="pathcop window with indented Filenames keep extension and Quit pathcop" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.2/adbpull.png" width="440" alt="adbpull window with tightened heading, clean no-device text, and Quit adbpull" /> |


#### repo:
* refactor: split host app into modules by @Unnidentified in [#15](https://github.com/Unnidentified/pathp/pull/15)
* fix: polish adbpull and pathcop layouts by @Unnidentified in [#16](https://github.com/Unnidentified/pathp/pull/16)
* fix: preserve slate icon in dark dock by @Unnidentified in [#17](https://github.com/Unnidentified/pathp/pull/17)
* docs: unify changelogs into docs folder by @Unnidentified in [#18](https://github.com/Unnidentified/pathp/pull/18)
* docs: update readme icons and arch docs by @Unnidentified in [#19](https://github.com/Unnidentified/pathp/pull/19)
* docs: swap readme icons to light and dark by @Unnidentified in [#20](https://github.com/Unnidentified/pathp/pull/20)
* chore: prepare v2.2 release and notes by @Unnidentified in [#21](https://github.com/Unnidentified/pathp/pull/21)
* docs: link prs and resize v2.2 notes by @Unnidentified in [#22](https://github.com/Unnidentified/pathp/pull/22)
* fix: hide device serial when connected by @Unnidentified in [#23](https://github.com/Unnidentified/pathp/pull/23)

> Full Changelog: [2.1...2.2](https://github.com/Unnidentified/pathp/compare/2.1...2.2)

## 2.1

Renamed the unified app and repository from `pathcop` to `pathp` ("path, paste": copy from a place, place in another) and shipped adaptive Bauhaus dark and light app icons (`macOS 11.0+`, `arm64` and `x86_64`).

Changes:
- Renamed app bundle and identifiers to `pathp.app` (`com.gefaass.pathp` and `com.gefaass.pathp.ext`) with automatic migration from legacy `pathcop` prefs and `adbpull.*` UserDefaults
- Bundled the Bauhaus dark (`04 Slate Minimal`) and light (`08 03 slate screen`) app icons with automatic macOS Light/Dark switching (`Auto` default) plus an `Auto` / `Dark` / `Light` toggle
- Archived all Bauhaus icon design rounds, contact sheets, and Python generator scripts under `assets/icons/` with full documentation in `docs/icons.md`
- Updated Homebrew tap cask to `brew install --cask Unnidentified/tap/pathp`

## 2.0

First unified release bundling both `pathcop` (Finder context menu) and `adbpull` (Android `adb` folder/file transfer with SHA-256 verification) inside a single native macOS app (`macOS 11.0+`, `arm64` and `x86_64`).

Changes:
- Unified single-process app with independent windows for `adbpull` and `pathcop`
- Updated menu bar menu (`adbpull`, `pathcop`, separator, `Quit both`) keeping the existing icon
- Finder-style expandable list browser for Android folders and files, NTFS filename warnings, free-space checks, and sequential destination SHA-256 verification
- Sandboxed FinderSync extension preserved untouched with external volume support
- Added `SHA256SUMS.txt` checksums and Homebrew cask support

## 1.3

The Finder menu now works on external volumes: external drives, USB sticks, SD cards, disk images and network shares, not just the startup disk. Drives mounted or ejected while pathcop is running are picked up live, no relaunch needed.
