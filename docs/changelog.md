# Changelog

What changed in each release of pathp (formerly pathcop), newest first.

From 2.2 onwards, each entry is written in the release description template from [releasing.md](releasing.md): `app:` changes first, visual evidence in the middle when there is something to show, then the full `repo:` list and the compare link. That is deliberate. The entry here is the text that becomes the GitHub Release description, so the two never drift apart. Older entries keep the format they shipped with.

## 2.7-rc2

#### app:
- Renamed the live-Markdown scratchpad module from `papers` to `paper` (automatically migrating `papers.json`, `module.papers.*` preferences, popover order, and `#N` menubar config without colliding with `squares`), and restored its `save` titlebar text button (`28x10.5 pt`, matching the slim height of the animated settings toggle) ([#227](https://github.com/Unnidentified/pathp/pull/227))
- Switched the default `App icon` mode in `Config` back to `Auto` ([#227](https://github.com/Unnidentified/pathp/pull/227))
- Updated `.pkg` **Uninstall and Purge pathp** to unregister the bundle via `lsregister -u` and clear saved `pathp` and `pathp.ext` privacy entries (`ScreenCapture`, `Accessibility`, `ListenEvent`, `All`) for both the console user and system TCC databases ([#227](https://github.com/Unnidentified/pathp/pull/227))
- Switched release and cask packaging to `.pkg`-only installers (`arm64` and `intel`, no DMGs) ([#227](https://github.com/Unnidentified/pathp/pull/227))
- Removed the up-front Screen Recording capture prompt from the `.pkg` installer ([#226](https://github.com/Unnidentified/pathp/pull/226))
- Made `textext`'s extracted text preview field editable so manual edits copy straight out via `Copy text`, pre-warmed `Vision` `VNRecognizeTextRequest` in the background, moved `screencapture` onto a `.userInteractive` queue with null stdio, and updated status feedback to `Reading text...` after capture selection ([#226](https://github.com/Unnidentified/pathp/pull/226))
- Fixed `textext`'s first-capture stall by warming up `Vision` with a synthetic text bitmap at launch on `.userInitiated` QoS so both text detection and Stage 2 recognition/language models compile early, and added a `dnsgate`-style titlebar progress bar (`TitlebarLoadingController`) while `Reading text...` runs ([#230](https://github.com/Unnidentified/pathp/pull/230))
- Replaced `dnsgate` screenshots containing a personal NextDNS profile ID (`2.5` and `2.6`) with an active `abc123` / `MyMac` capture, copied the `2.5` `squares` (`paper`) grid screenshot onto `2.6`, recaptured `2.7` `Config` at 2x Retina (`614x786`), aligned `2.6` `menubar.png` height (`width="133"`), and cleaned stale documentation references ([#226](https://github.com/Unnidentified/pathp/pull/226), [#227](https://github.com/Unnidentified/pathp/pull/227), [#228](https://github.com/Unnidentified/pathp/pull/228), [#229](https://github.com/Unnidentified/pathp/pull/229))

</br>

| `paper` window | `Config` window |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.7/paper.png" width="260" alt="Renamed paper live-Markdown window with crisp white save text button and settings toggle" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.7/config.png" width="257" alt="Config window showing paper in Modules and App icon defaulting to Auto" /> |

#### repo:
* fix: remove pkg capture prompt, sanitize screenshots, and refine textext by @Unnidentified in [#226](https://github.com/Unnidentified/pathp/pull/226)
* feat: rename paper, auto icon, and pkg-only releases by @Unnidentified in [#227](https://github.com/Unnidentified/pathp/pull/227)
* fix: recapture retina config screenshot by @Unnidentified in [#228](https://github.com/Unnidentified/pathp/pull/228)
* docs: match 2.6 menubar image height to config by @Unnidentified in [#229](https://github.com/Unnidentified/pathp/pull/229)
* fix: warm up textext OCR and add loading bar by @Unnidentified in [#230](https://github.com/Unnidentified/pathp/pull/230)

> Full Changelog: [2.6...2.7-rc2](https://github.com/Unnidentified/pathp/compare/2.6...2.7-rc2)

## 2.7-rc1

#### app:
- Renamed the live-Markdown scratchpad module from `papers` to `paper` (automatically migrating `papers.json`, `module.papers.*` preferences, popover order, and `#N` menubar config without colliding with `squares`), and restored its `save` titlebar text button (`28x10.5 pt`, matching the slim height of the animated settings toggle) ([#227](https://github.com/Unnidentified/pathp/pull/227))
- Switched the default `App icon` mode in `Config` back to `Auto` ([#227](https://github.com/Unnidentified/pathp/pull/227))
- Updated `.pkg` **Uninstall and Purge pathp** to unregister the bundle via `lsregister -u` and clear saved `pathp` and `pathp.ext` privacy entries (`ScreenCapture`, `Accessibility`, `ListenEvent`, `All`) for both the console user and system TCC databases ([#227](https://github.com/Unnidentified/pathp/pull/227))
- Switched release and cask packaging to `.pkg`-only installers (`arm64` and `intel`, no DMGs) ([#227](https://github.com/Unnidentified/pathp/pull/227))
- Removed the up-front Screen Recording capture prompt from the `.pkg` installer ([#226](https://github.com/Unnidentified/pathp/pull/226))
- Made `textext`'s extracted text preview field editable so manual edits copy straight out via `Copy text`, pre-warmed `Vision` `VNRecognizeTextRequest` in the background, moved `screencapture` onto a `.userInteractive` queue with null stdio, and updated status feedback to `Reading text...` after capture selection ([#226](https://github.com/Unnidentified/pathp/pull/226))
- Replaced `dnsgate` screenshots containing a personal NextDNS profile ID (`2.5` and `2.6`) with an active `abc123` / `MyMac` capture, copied the `2.5` `squares` (`paper`) grid screenshot onto `2.6`, and cleaned stale documentation references ([#226](https://github.com/Unnidentified/pathp/pull/226), [#227](https://github.com/Unnidentified/pathp/pull/227))

</br>

| `paper` window | `Config` window |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.7/paper.png" width="260" alt="Renamed paper live-Markdown window with crisp white save text button and settings toggle" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.7/config.png" width="257" alt="Config window showing paper in Modules and App icon defaulting to Auto" /> |

#### repo:
* fix: remove pkg capture prompt, sanitize screenshots, and refine textext by @Unnidentified in [#226](https://github.com/Unnidentified/pathp/pull/226)
* feat: rename paper, auto icon, and pkg-only releases by @Unnidentified in [#227](https://github.com/Unnidentified/pathp/pull/227)

> Full Changelog: [2.6...2.7-rc1](https://github.com/Unnidentified/pathp/compare/2.6...2.7-rc1)

## 2.6

#### app:
- Fixed `Config` `open` / `hide` action button hover state staying highlighted after clicking ([#219](https://github.com/Unnidentified/pathp/pull/219))
- Replaced `papers`'s text `save` button with a compact `15x10.5 pt` vector export-tray titlebar button matching `TitlebarRectToggleButton` ([#220](https://github.com/Unnidentified/pathp/pull/220))
- Slimmed `textext` window width from `312 pt` to `252 pt` ([#221](https://github.com/Unnidentified/pathp/pull/221))
- Slimmed `adbpull` and `adbpush` window widths from `340 pt` to `296 pt` ([#222](https://github.com/Unnidentified/pathp/pull/222))
- Added dual-mode `.pkg` installers (`pathp-2.6-arm64.pkg` and `pathp-2.6-intel.pkg`) alongside the DMGs with one-shot setup (`dnsgate` daemon, `arm64` `byper` SUID CLI, Finder extension registration, and quarantine removal) plus a mutually exclusive **Uninstall and Purge pathp** mode that cleanly deactivates live daemons, holds, and extensions before removing files and receipts ([#223](https://github.com/Unnidentified/pathp/pull/223))
- Renamed `paper` to `squares`, preserving existing clipboard history and settings by migrating `paper.json` and `module.paper.*` preferences automatically ([#190](https://github.com/Unnidentified/pathp/pull/190))
- Added the `papers` live-Markdown scratchpad module with real-time inline formatting, titlebar `save` (`.md` export) and animated `15x10.5 pt` settings toggle (`TitlebarRectToggleButton`), `Hide from screen capture`, and `0600` local auto-save ([#192](https://github.com/Unnidentified/pathp/pull/192), [#211](https://github.com/Unnidentified/pathp/pull/211))
- Added the `textext` screen-to-text OCR module with a configurable global hotkey (default `Shift+Cmd+2`), interactive region capture, automatic `Vision` OCR clipboard copy, and extracted text preview ([#194](https://github.com/Unnidentified/pathp/pull/194))
- Updated `dnsgate` to remember active WARP and DNS toggles across `Quit module` and `Quit all` relaunches (without autostarting when nothing was active) and fixed `NSSwitch` sync on WARP/DNS toggles ([#196](https://github.com/Unnidentified/pathp/pull/196))
- Updated `pathcop` fresh-install defaults so only `Copy Path` (`Quote paths with spaces`) and `Copy Contents` (`Wrap in Markdown fences`) start enabled ([#198](https://github.com/Unnidentified/pathp/pull/198))
- Made `Light` the default app icon and fixed the bug where closing all windows and hiding the Dock icon reverted a chosen icon back to Dark ([#200](https://github.com/Unnidentified/pathp/pull/200))
- Updated `Config` to a narrow single-column module list with `open`/`close` and `hide`/`show` controls (excluding `byper`), stacked `App icon` and `Start on login` controls, click-hold-drag row reordering inside the `pathp` menu bar popover, a sharp `15x10.5 pt` titlebar toggle button aligned with the pin icon (animating press separation and smooth release settle), and a simplified **Menubar icons** configurator with stacked numbering dropdown, interactive `#` square toggle slots (`Off` / `#1`..`#9` menu in custom mode), and row reorder arrows ([#200](https://github.com/Unnidentified/pathp/pull/200), [#202](https://github.com/Unnidentified/pathp/pull/202), [#207](https://github.com/Unnidentified/pathp/pull/207), [#208](https://github.com/Unnidentified/pathp/pull/208))
- Assigned explicit `autosaveName` identifiers (`com.gefaass.pathp.main` and `com.gefaass.pathp.badge.<idx>`) to coordinator and standalone `NSStatusItem`s and cleared legacy `Item-*` visibility keys so the main `pathp` menu bar icon stays visible reliably ([#213](https://github.com/Unnidentified/pathp/pull/213))

</br>

| Menu bar | `Config` window | `Menubar icons` configurator |
| :---: | :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.6/menubar.png" width="133" alt="Menu bar popover showing modules and running checkmarks" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.6/config.png" width="265" alt="Config window with single-column module list and titlebar toggle" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.6/menubar-icons.png" width="285" alt="Menubar icons configurator with numbering dropdown and slot toggles" /> |

| `papers` window | `squares` window | `textext` window |
| :---: | :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.6/papers.png" width="260" alt="papers scratchpad with compact vector save and settings titlebar buttons" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.6/squares.png" width="201" alt="squares clipboard history grid window" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.6/textext.png" width="287" alt="Slim 252 pt textext screen-to-text OCR window" /> |

| `adbpull` window | `adbpush` window |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.6/adbpull.png" width="320" alt="Slim 296 pt adbpull window" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.6/adbpush.png" width="360" alt="Slim 296 pt adbpush window" /> |

| `dnsgate` window | `pathcop` window |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.6/dnsgate.png" width="350" alt="dnsgate window" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.6/pathcop.png" width="238" alt="pathcop window" /> |

#### repo:
* chore: prepare 2.6 release and documentation by @Unnidentified in [#224](https://github.com/Unnidentified/pathp/pull/224)
* feat: add installer and uninstaller pkg builds by @Unnidentified in [#223](https://github.com/Unnidentified/pathp/pull/223)
* feat: slim adbpull and adbpush windows to 296 pt by @Unnidentified in [#222](https://github.com/Unnidentified/pathp/pull/222)
* feat: slim textext window width to 252 pt by @Unnidentified in [#221](https://github.com/Unnidentified/pathp/pull/221)
* feat: match papers titlebar save button size to rectangle toggle by @Unnidentified in [#220](https://github.com/Unnidentified/pathp/pull/220)
* fix: reset config action button hover state after click by @Unnidentified in [#219](https://github.com/Unnidentified/pathp/pull/219)
* docs: update config layout and 2.6-rc1 changelog by @Unnidentified in [#209](https://github.com/Unnidentified/pathp/pull/209)
* fix: prevent main pathp menu icon from disappearing by @Unnidentified in [#213](https://github.com/Unnidentified/pathp/pull/213)
* feat: share animated titlebar rectangle button with papers by @Unnidentified in [#211](https://github.com/Unnidentified/pathp/pull/211)
* feat: restore narrow config layout and simplify menubar icons view by @Unnidentified in [#208](https://github.com/Unnidentified/pathp/pull/208)
* fix: match config titlebar button height and press animation by @Unnidentified in [#207](https://github.com/Unnidentified/pathp/pull/207)
* docs: sync documentation and add 2.6-rc1 changelog by @Unnidentified in [#204](https://github.com/Unnidentified/pathp/pull/204)
* fix: keep standalone menubar icon slots stable on toggle by @Unnidentified in [#202](https://github.com/Unnidentified/pathp/pull/202)
* feat: update config grid, popover order, and menubar icons by @Unnidentified in [#200](https://github.com/Unnidentified/pathp/pull/200)
* chore: update pathcop default menu preferences by @Unnidentified in [#198](https://github.com/Unnidentified/pathp/pull/198)
* fix: auto-restore dnsgate state and fix switch toggles by @Unnidentified in [#196](https://github.com/Unnidentified/pathp/pull/196)
* feat: add textext screen-to-text OCR module by @Unnidentified in [#194](https://github.com/Unnidentified/pathp/pull/194)
* feat: add papers live markdown scratchpad module by @Unnidentified in [#192](https://github.com/Unnidentified/pathp/pull/192)
* refactor: rename paper clipboard module to squares by @Unnidentified in [#190](https://github.com/Unnidentified/pathp/pull/190)

> Full Changelog: [2.5...2.6](https://github.com/Unnidentified/pathp/compare/2.5...2.6)

## 2.5

#### app:
- Removed the hardcoded NextDNS profile ID default in `dnsgate`, leaving the field empty with an `abc123` placeholder unless an existing `cfwarp` config or installed NextDNS profile is detected ([#187](https://github.com/Unnidentified/pathp/pull/187))
- Added the isolated `paper` minimal clipboard history module (`5`-column sunk square grid, zoom-to-fill card expansion, configurable `Keep` retention and `Click` copy behavior, `Pause`/`Resume`, and `0600` `paper.json` persistence skipping concealed/file pasteboard items) ([#154](https://github.com/Unnidentified/pathp/pull/154), [#164](https://github.com/Unnidentified/pathp/pull/164))
- Added a stay-on-top titlebar pushpin icon across all module windows (`Config`, `pathcop`, `adbpull`, `adbpush`, `dnsgate`, `paper`), persisted per module ([#155](https://github.com/Unnidentified/pathp/pull/155), [#162](https://github.com/Unnidentified/pathp/pull/162))
- Added collapsible per-action behavior submenus in a slimmer `pathcop` window (`pathQuoteSpaces`, `pathMultiline`, `treeIncludeDates`, `treeIncludeHidden`, `contentsMarkdownFences`, `contentsIncludeHidden`, `filenameKeepExtension`, `filenameMultiline`) with smooth chevron animation and fixed sandboxed `FinderSync` resolution of the host `prefs.json` ([#151](https://github.com/Unnidentified/pathp/pull/151), [#152](https://github.com/Unnidentified/pathp/pull/152), [#170](https://github.com/Unnidentified/pathp/pull/170), [#171](https://github.com/Unnidentified/pathp/pull/171))
- Switched `Config` to a single-column module list with faded grey `open` actions next to enabled modules and an `App icon` dropdown ([#153](https://github.com/Unnidentified/pathp/pull/153), [#165](https://github.com/Unnidentified/pathp/pull/165), [#173](https://github.com/Unnidentified/pathp/pull/173))
- Added the `dnsgate` titlebar loading progress bar with deferred UI state updates and waited for `launchctl bootout` teardown before bootstrapping the daemon ([#163](https://github.com/Unnidentified/pathp/pull/163), [#167](https://github.com/Unnidentified/pathp/pull/167))
- Simplified `adbpull` and `adbpush` layouts and prevented initial text-field autofocus on window open ([#149](https://github.com/Unnidentified/pathp/pull/149), [#150](https://github.com/Unnidentified/pathp/pull/150))
- Added smooth `0.14s` fade-out dismissal on the status menu panel and synced vendored `byper` to stable `3.3.2` (`d94d193585af`) with smooth popover fade and instant pill dismissal, bypassing fade-out on direct sibling switches between `pathp` and `byper` ([#146](https://github.com/Unnidentified/pathp/pull/146), [#148](https://github.com/Unnidentified/pathp/pull/148), [#161](https://github.com/Unnidentified/pathp/pull/161), [#175](https://github.com/Unnidentified/pathp/pull/175), [#183](https://github.com/Unnidentified/pathp/pull/183))
- Tinted the `pathp` menu dropdown and `byper` popover outer shell to neutral frosted grey (`NSGlassEffectView` with `NSVisualEffectView` fallback) and added right-aligned white `checkmark.circle.fill` running indicators next to active modules in the menu bar dropdown, including stopping `cfwarpd` tunnel and resetting DNS on `dnsgate` quit ([#134](https://github.com/Unnidentified/pathp/pull/134), [#135](https://github.com/Unnidentified/pathp/pull/135))
- Bumped vendored `byper` to `3.3.2-rc.3` (`4ed855a9a8f0`) to keep the standalone `byper` app and hosted popover aligned ([#135](https://github.com/Unnidentified/pathp/pull/135))
- Added the isolated `dnsgate` module with an embedded Go `cfwarpd` LaunchDaemon (`usque` MASQUE `utun` tunnel plus `dnsproxy` local DoH on `127.0.0.1:53`), Touch ID / admin installer, NextDNS profile ID and device name configuration, WARP and encrypted DNS (`NextDNS` / `1.1.1.1` / `Default`) toggles, `Auto` (`1s` / `2s` / `5s`) and manual `Probe` feedback (`Probing...` / `Updated`), live dot tooltips, and a `Details` sheet with daemon stats, `Open Log`, and `Copy` ([#132](https://github.com/Unnidentified/pathp/pull/132))
- Added `--module <id>` and `PATHP_MODULE=<id>` launch routing for opening a specific module window directly ([#132](https://github.com/Unnidentified/pathp/pull/132))
- Replaced the status bar `NSMenu` with a borderless `NSGlassEffectView` panel (with `NSVisualEffectView(.menu)` fallback on macOS 11 to 25) matching exact `NSMenu` size, position, and corner radius (`86x141 pt`, `10 pt` radius, arrowless) paired with a transparent 1x1 `NSPopover` anchor for the native selection pill, fixing menu dismissal and pill flicker when switching between `pathp` and `byper` ([#128](https://github.com/Unnidentified/pathp/pull/128))
- Kept open `pathp` windows (`adbpull`, `adbpush`, `Config`) focused with no traffic-light or default-button dimming while switching between the `pathp` menu and `byper` popover, using local key monitors for Escape, arrow keys, and Return ([#128](https://github.com/Unnidentified/pathp/pull/128))
- Fixed single-click and double-click closing on the `pathp` menu bar icon ([#128](https://github.com/Unnidentified/pathp/pull/128))
- Bumped vendored `byper` to `3.3.2-rc.2` (`f1da3c523354`), picking up the IEEE-754 battery percentage truncation fix, immediate pill percentage sync, and non-key popover focus handling ([#128](https://github.com/Unnidentified/pathp/pull/128))
- Relinked `Casks/adbpull.rb` from the retired `Unnidentified/adbpull` repository to live `pathp` releases ([#129](https://github.com/Unnidentified/pathp/pull/129))
- Fixed `Homebrew/OSDependsOn` (`depends_on :macos`) and updated cask text to mention `adbpush` and `arm64` `byper` ([#130](https://github.com/Unnidentified/pathp/pull/130))

</br>

| Menu bar | `Config` window | Hosted `byper` popover |
| :---: | :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.5/menubar.png" width="180" alt="Menu bar dropdown with running checkmarks, paper, and Config" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.5/config.png" width="240" alt="Config window with single-column module list, open links, and App icon dropdown" /> | <img src="https://raw.githubusercontent.com/Unnidentified/byper/main/docs/ui/popover-cutout.png" width="290" alt="Background-free cutout of the byper 3.3.2 Liquid Glass popover" /> |

| `dnsgate` window | `pathcop` window | `paper` window |
| :---: | :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.5/dnsgate.png" width="330" alt="dnsgate window with MASQUE tunnel, NextDNS, profile config, and pin icon" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.5/pathcop.png" width="240" alt="Slimmer pathcop window with collapsible submenus and pin icon" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.5/paper.png" width="180" alt="paper clipboard history window with sunk tile grid and retention controls" /> |

| `adbpull` window | `adbpush` window |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.5/adbpull.png" width="370" alt="Simplified adbpull window with titlebar pin icon" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.5/adbpush.png" width="410" alt="Simplified adbpush window with titlebar pin icon" /> |

#### repo:
* fix: remove hardcoded nextdns profile id default by @Unnidentified in [#187](https://github.com/Unnidentified/pathp/pull/187)
* fix: prevent menu overlap on sibling switch by @Unnidentified in [#183](https://github.com/Unnidentified/pathp/pull/183)
* chore: prepare 2.5 release and notes by @Unnidentified in [#181](https://github.com/Unnidentified/pathp/pull/181)
* docs: audit and update documentation for 2.5 by @Unnidentified in [#179](https://github.com/Unnidentified/pathp/pull/179)
* fix: include DnsGateLogic and PaperStore in release.sh tests by @Unnidentified in [#177](https://github.com/Unnidentified/pathp/pull/177)
* chore: sync vendored byper 3.3.2 by @Unnidentified in [#175](https://github.com/Unnidentified/pathp/pull/175)
* feat: add faded open action next to Config modules by @Unnidentified in [#173](https://github.com/Unnidentified/pathp/pull/173)
* feat: make pathcop window slimmer by @Unnidentified in [#171](https://github.com/Unnidentified/pathp/pull/171)
* fix: smooth pathcop expand arrow and instant subcontent by @Unnidentified in [#170](https://github.com/Unnidentified/pathp/pull/170)
* fix: wait for launchd teardown before dnsgate bootstrap by @Unnidentified in [#167](https://github.com/Unnidentified/pathp/pull/167)
* feat: switch Config to single-column list and icon dropdown by @Unnidentified in [#165](https://github.com/Unnidentified/pathp/pull/165)
* feat: shrink paper window and zoom tile expansion by @Unnidentified in [#164](https://github.com/Unnidentified/pathp/pull/164)
* feat: add dnsgate titlebar loading bar and defer state updates by @Unnidentified in [#163](https://github.com/Unnidentified/pathp/pull/163)
* fix: refine titlebar pin icon outline, tilt, and corner alignment by @Unnidentified in [#162](https://github.com/Unnidentified/pathp/pull/162)
* chore: sync vendored byper instant pill dismissal by @Unnidentified in [#161](https://github.com/Unnidentified/pathp/pull/161)
* feat: add stay-on-top pin icon to module windows by @Unnidentified in [#155](https://github.com/Unnidentified/pathp/pull/155)
* feat: add paper minimal clipboard history module by @Unnidentified in [#154](https://github.com/Unnidentified/pathp/pull/154)
* feat: lay out Config modules in a two-column grid by @Unnidentified in [#153](https://github.com/Unnidentified/pathp/pull/153)
* feat: add collapsible pathcop submenus and behavior toggles by @Unnidentified in [#152](https://github.com/Unnidentified/pathp/pull/152)
* fix: read host prefs.json from sandboxed FinderSync by @Unnidentified in [#151](https://github.com/Unnidentified/pathp/pull/151)
* fix: prevent initial text field focus in adbpull and adbpush by @Unnidentified in [#150](https://github.com/Unnidentified/pathp/pull/150)
* fix: simplify adbpull and adbpush window layouts by @Unnidentified in [#149](https://github.com/Unnidentified/pathp/pull/149)
* chore: sync vendored byper popover smooth fade by @Unnidentified in [#148](https://github.com/Unnidentified/pathp/pull/148)
* fix: fade out status menu popover smoothly on dismiss by @Unnidentified in [#146](https://github.com/Unnidentified/pathp/pull/146)
* docs: require per-item GitHub issues and Fixes links by @Unnidentified in [#145](https://github.com/Unnidentified/pathp/pull/145)
* chore: sync vendored byper 3.3.2-rc.3 and sync docs by @Unnidentified in [#135](https://github.com/Unnidentified/pathp/pull/135)
* feat: add menu running checkmarks and neutral shell tint by @Unnidentified in [#134](https://github.com/Unnidentified/pathp/pull/134)
* docs: document dnsgate and cumulative prereleases by @Unnidentified in [#133](https://github.com/Unnidentified/pathp/pull/133)
* feat: add dnsgate WARP and NextDNS module by @Unnidentified in [#132](https://github.com/Unnidentified/pathp/pull/132)
* docs: clarify darkAqua lock on Android windows by @Unnidentified in [#131](https://github.com/Unnidentified/pathp/pull/131)
* chore: fix cask depends_on and mention adbpush by @Unnidentified in [#130](https://github.com/Unnidentified/pathp/pull/130)
* fix: relink adbpull cask to pathp releases by @Unnidentified in [#129](https://github.com/Unnidentified/pathp/pull/129)
* fix: switch status menu to popover and bump byper by @Unnidentified in [#128](https://github.com/Unnidentified/pathp/pull/128)
* docs: record release visual placement and rc rules by @Unnidentified in [#126](https://github.com/Unnidentified/pathp/pull/126)

> Full Changelog: [2.4...2.5](https://github.com/Unnidentified/pathp/compare/2.4...2.5)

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

| `Config` window (`arm64`) | `Config` window (`x86_64`) | Hosted `byper` popover |
| :---: | :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.4/config.png" width="280" alt="Config window on arm64 with adbpull, adbpush, pathcop, and byper enabled" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/2.4/config-intel.png" width="280" alt="Config window on x86_64 with byper disabled as Apple Silicon only" /> | <img src="https://raw.githubusercontent.com/Unnidentified/byper/main/docs/ui/popover-cutout.png" width="215" alt="Background-free cutout of the byper Liquid Glass popover" /> |

| Offline status before | Offline status after |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/800f487b27ee102e1f705ac5536995bbb040c9d5/pr-78/before.png" width="400" alt="Offline status truncated mid-sentence" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/800f487b27ee102e1f705ac5536995bbb040c9d5/pr-78/after.png" width="400" alt="Shortened offline status fits on one line" /> |

| Browser fallback before | Browser fallback after |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/a99d7a26fb2ba3377f6274b3a7cd031117153845/pr-79/before.png" width="400" alt="Browser stopped after one missing parent folder" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/c75d4626b36b4e7d83004ecf4bc914f0be3c8c8e/pr-106/after.png" width="400" alt="Browser walked up to /storage/emulated/0 and says arrow" /> |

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
