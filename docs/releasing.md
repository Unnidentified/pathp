# Releasing pathp

How a release is cut, and the exact shape every release description must follow. The description template is the one used by the 2.2 release. Keep using it, so releases stay easy to scan and compare.

## Before you start

The version string lives in a few places, and `release.sh` refuses to build until the checked ones agree:

1. `VERSION` in `release.sh`
2. `CFBundleShortVersionString` in `Sources/App/Info.plist`, with `CFBundleVersion` bumped too
3. `CFBundleShortVersionString` in `Sources/Ext/Info.plist`, with `CFBundleVersion` bumped too
4. `version` in `Casks/pathp.rb`, with its SHA-256 hashes updated after packaging

Then add the new version at the top of [changelog.md](changelog.md), written in the release description template below. That changelog section is what becomes the GitHub Release description, so write it as the description, not as a rough draft of one.

## Numbering and naming conventions

These are the conventions already used across the repo and its releases. Keep them consistent, in the docs as much as in the artifacts:

- **Versions are plain `X.Y` / `X.Y-rcN` numbers, with no `v` prefix and no `.Z` patch suffixes.** Releases never use `.1` patch numbers: after `2.6`, the next pre-release line is `2.7-rc1`, `2.7-rc2`, graduating to `2.7`. The tag, the release title, the changelog heading, the `.pkg` names and the screenshot folder all use the same form (`2.7`, `pathp-2.7-arm64.pkg`, `assets/releases/2.7/`). Write `2.7`, not `v2.7`, in headings, titles and filenames.
- **`CFBundleVersion` is a plain integer that only goes up.** It is the build number behind the version, currently `11` for 2.6. Bump it on every stable release, even when the version number itself barely moves. Pre-releases (`-rc<N>`) keep `Info.plist`, `release.sh`, and `Casks/pathp.rb` on the latest stable version until the final release ships.
- **Release asset filenames are lowercase.** The checksum file is `sha256sums.txt`, always lowercase, never `SHA256SUMS.txt`. From `2.7-rc1` onward, releases ship only `.pkg` installers (`pathp-<version>-arm64.pkg` and `pathp-<version>-intel.pkg`, no DMGs), and release screenshots use lowercase names like `menubar.png` and `pathcop.png`. The one historical exception is the 2.0 changelog entry, which keeps the uppercase name that release actually shipped with.
- **Numbers in lists are written `1.`, `2.`, `3.`** in the docs, restarting at 1 for each separate list. Steps a person follows in order get numbers. Everything else gets bullets.
- **Design and archive numbers keep their original names.** The icon designs `04 Slate Minimal` and `08 03 slate screen`, and folders like `assets/icons/pure_combos_12/`, keep the numbering from the exploration rounds so the archive stays traceable. See [icons.md](icons.md).
- **Pre-releases (`-rc<N>`) are cumulative.** Each pre-release carries all user-visible changes, visual rows (when used), and merged PR entries from earlier `-rc` tags on that release line, plus everything added since the previous `-rc` (comparing from the last stable tag, for example `2.4...2.5-rc2`). If new feature work expands a patch pre-release into a minor release before shipping (for example `2.4.1-rc1` expanding into `2.5`), rename/re-tag the earlier pre-release onto the new minor line (`2.5-rc1` on the original commit with renamed `2.5-rc1` DMGs, removing `2.4.1-rc1`) before publishing `2.5-rc2`.

## The release description template

Every release description follows this shape, in this order:

````markdown
#### app:
- <user-visible change, in plain words> ([#<PR>](https://github.com/Unnidentified/pathp/pull/<PR>))
- <next user-visible change> ([#<PR>](https://github.com/Unnidentified/pathp/pull/<PR>))

</br>

| <screenshot caption> | <screenshot caption> |
| :---: | :---: |
| <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/<version>/<name>.png" width="440" alt="<what the screenshot shows>" /> | <img src="https://raw.githubusercontent.com/Unnidentified/pathp/main/assets/releases/<version>/<name>.png" width="440" alt="<what the screenshot shows>" /> |

#### repo:
* <PR title> by @Unnidentified in [#<PR>](https://github.com/Unnidentified/pathp/pull/<PR>)
* <PR title> by @Unnidentified in [#<PR>](https://github.com/Unnidentified/pathp/pull/<PR>)

> Full Changelog: [<previous>...<version>](https://github.com/Unnidentified/pathp/compare/<previous>...<version>)
````

How to fill it in:

- **app:** is what a user of the app would notice: features, fixes and behavior changes, in plain words, each linked to its PR. Leave out pure repo housekeeping here.
- **Visual evidence goes in the middle**, between `app:` and `repo:`, whenever a change is visual or a screenshot helps explain it. Put the screenshots in `assets/releases/<version>/` in this repo (or reuse an existing upstream cutout URL when one already lives there, such as `byper`'s `docs/ui/popover-cutout.png`) and link them with raw GitHub URLs. Keep the native macOS window drop shadow and breathing room around each window capture (do **not** pass `-o` to `screencapture`; capture frontmost with `screencapture -l <window-id>`, then trim outer transparent space around `alpha > 60` with `18px` padding on windows and `16px` on menu bar popups, giving roughly `34/18/34/70` px margin around the window edge).
- **Visual placement and balance:** never leave a single image alone in its own row. Pair images in 2-column rows, or group 3 related images into one balanced 3-column row with widths tuned so rendered heights match (for example `width="280"` for windows beside `width="215"` for a taller popover cutout, around `width="212"` for a menu bar dropdown, and `width="400"` to `440` for 2-column window comparisons). Put newer feature visuals above older before/after comparison rows, and remove unused image files from `assets/releases/<version>/`. If a release has nothing visual to show, drop the `</br>` and the table entirely rather than leaving an empty section.
- **Cumulative pre-releases and graduating from `rc`:** every pre-release (`-rc1`, `-rc2`, ...) and the final release carry the earlier pre-release's `app:` bullets, visual comparison tables (if any), and `repo:` entries verbatim first, then layer the new changes and new visual rows on top (with new visual rows placed above the older comparison rows).
- **repo:** is the complete list of merged PRs in the release, docs and chore PRs included, in the `* <title> by @Unnidentified in [#<PR>](...)` format GitHub generates.
- **Full Changelog** is the compare link from the previous version to this one, as a blockquote at the very end.

Because the changelog section is written in this template, `scripts/extract-changelog.py` can lift it straight into the release. The publishing scripts check for the `#### repo:` heading (or legacy `repo-changes:` / `What's Changed`) and, when it is there, use the notes as written instead of appending GitHub's generated notes on top.

## Checks before releasing

Run these on a Mac before publishing:

```bash
bash -n build.sh build-split.sh release.sh scripts/render-cask.sh scripts/sync-byper.sh scripts/build-pkg.sh
python3 scripts/check-style.py
SDK=$(xcrun --show-sdk-path)
mkdir -p build
swiftc -sdk "$SDK" -o build/run-tests Sources/App/Core/CoordinatorMenuLogic.swift Sources/App/Shared/Adb/CoreLogic.swift Sources/App/Shared/Adb/AdbClient.swift Sources/App/Modules/DnsGate/DnsGateLogic.swift Sources/App/Modules/Squares/SquaresStore.swift Sources/App/Modules/Paper/PaperStore.swift Sources/App/Modules/TextExt/TextExtLogic.swift Sources/App/Modules/Pathcop/PathcopPrefs.swift Tests/run-tests.swift
./build/run-tests
./build.sh
./build-split.sh
codesign -v --deep --strict pathp.app pathp-arm.app pathp-intel.app
```

Building `Vendor/cfwarpd` requires Go 1.26+ (`Vendor/cfwarpd/go.mod`). Every time `byper` is updated in `pathp`, apply the changes to `Unnidentified/byper` as well, tag/release them there, then run `./scripts/sync-byper.sh <tag>` and verify `Vendor/byper/UPSTREAM.json` and `python3 scripts/check-style.py`. On `arm64`, `build-split.sh` requires the macOS 26+ SDK (matching `macos-latest` in CI and `build.yml`) and verifies `AppIntents` is weak-linked and bundled executables remain non-SUID (`0755`).

## Publishing

There are two ways to publish. Both produce the two `.pkg` installers (`arm64` and `intel`), `sha256sums.txt`, and a GitHub Release whose description is the changelog section for that version.

**Locally, with release.sh:**

```bash
./release.sh                     # check, test, build stable PKGs + sha256sums.txt, update Casks/pathp.rb
./release.sh --publish           # also tag, push, and create the stable GitHub Release
./release.sh --rc 2.7-rc3        # check, test, build pre-release PKGs without editing Info.plist or Casks
./release.sh --rc 2.7-rc3 --publish
```

**On GitHub, with the Build workflow:**

1. For stable releases, merge the version bump to `main` first. For `-rcN` pre-releases, keep `Info.plist` and `Casks/pathp.rb` on the latest stable version.
2. Open **Actions > Build**.
3. For pre-releases, enter `version` (for example `2.7-rc3`) and tick `prerelease`; tick `release` to publish and run the workflow on `main`.
4. It runs the checks and tests, builds both `.pkg` installers and `sha256sums.txt` on `macos-latest`, uploads them as artifacts, and publishes the release using the changelog section.

After publishing, open the release page and check the description against the template, screenshots included. Fix the description on the release if anything drifted, and fix [changelog.md](changelog.md) to match.

## Updating the embedded Homebrew cask

The casks live in this repository, in `Casks/pathp.rb` and `Casks/adbpull.rb`. There is no separate tap repository anymore. `release.sh` updates `Casks/pathp.rb` directly from `sha256sums.txt` while packaging:

```bash
./scripts/render-cask.sh --write
brew style Casks/pathp.rb
```

Commit and push the updated `Casks/pathp.rb` on a branch and PR after publishing the GitHub Release, then verify it against the live release:

```bash
brew tap Unnidentified/pathp https://github.com/Unnidentified/pathp.git
brew update
brew audit --cask Unnidentified/pathp/pathp
```

## Branch and PR conventions

- Branch from `main` using `type/short-description`, for example `fix/volume-refresh`.
- Commit and PR titles are `type: description`: lowercase, no scope, no trailing period, no `(#123)` suffix. GitHub appends the PR number on squash merge.
- Let title lengths vary naturally, some short and some longer, instead of trimming every title to the same length. Most land in the 30 to 55 character range, a little past that is fine when needed, as long as the blue ` (#N)` PR number stays visible in the repository file list and commit list at a normal desktop width.
- Keep PR descriptions short and plain, with no section headers. Say what changed and what macOS version and architecture you tested on, or say clearly what was not tested.
- Squash merge only, with head branches auto-deleted.
- No em dashes, en dashes or emoji anywhere in commits, docs, comments or interface text. `scripts/check-style.py` enforces this in CI.
- For visual changes, include before and after screenshots in the PR description. Those same screenshots usually belong in the release description too.
- Open a separate GitHub issue for each distinct fix or feature item before changing code, and close it from the PR description with `Fixes #N` so every change stays linked to an issue for release tracking.
