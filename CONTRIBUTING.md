# Contributing to pathp

Thank you for helping improve pathp. Please read [docs/handoff.md](docs/handoff.md) before changing code.

## Requirements

- macOS 11.0 or newer (Apple Silicon or Intel).
- Xcode Command Line Tools (`xcode-select --install`). No full Xcode project is needed.
- Python 3 for the style check.
- Go 1.26 or newer (`Vendor/cfwarpd/go.mod`) for building the embedded `cfwarpd` daemon.

## Building and Checking Locally

```bash
bash -n build.sh build-split.sh release.sh scripts/render-cask.sh scripts/sync-byper.sh
python3 scripts/check-style.py
SDK=$(xcrun --show-sdk-path)
mkdir -p build
swiftc -sdk "$SDK" -o build/run-tests Sources/App/Core/CoordinatorMenuLogic.swift Sources/App/Shared/Adb/CoreLogic.swift Sources/App/Shared/Adb/AdbClient.swift Sources/App/Modules/DnsGate/DnsGateLogic.swift Sources/App/Modules/Squares/SquaresStore.swift Sources/App/Modules/Papers/PapersStore.swift Sources/App/Modules/TextExt/TextExtLogic.swift Sources/App/Modules/Pathcop/PathcopPrefs.swift Tests/run-tests.swift && ./build/run-tests
./build-split.sh
codesign -v --deep --strict pathp-arm.app pathp-intel.app
```

`./build-split.sh` produces `pathp-arm.app` and `pathp-intel.app`, both ad-hoc signed with `macOS 11.0` minimum deployment target. If GitHub's `macos-latest` runner for `CI/arm64` queues or times out, run these checks locally and post the results in the PR instead of waiting on the runner.

## Pull Requests and Commit Style

- Branch from `main` using `type/short-description` where `type` is one of `feat`, `fix`, `docs`, `chore`, `ci`, `refactor`, `test`.
- Keep one concern per branch and PR.
- Format commit messages and PR titles as `type: description` (lowercase, no scope, no trailing period, no `(#123)` suffix). GitHub appends the PR number on squash merge.
- Let commit and PR title lengths vary naturally with the change. Some short, some longer, more heterogeneous is fine and preferred over trimming or padding every title to the same length. The one hard limit is that the ` (#N)` GitHub appends on squash merge stays visible in the repository file list and commit list at a normal desktop width, so keep most titles in the 30 to 55 character range before ` (#N)` and only go a little past that when the description genuinely needs it.
- Keep PR descriptions short and plain, a few lines. No section headers.
- Do not use em dashes, en dashes, or emoji in commit messages, docs, comments, or UI strings (CI rejects them).
- For visual changes, include before and after screenshots in the PR description.
- State what macOS version and architecture you tested on, or note clearly what was not manually tested in Finder or with a phone.
- Open a separate GitHub issue for each distinct fix or feature item before implementing it, and link the closing keyword (for example `Fixes #123`) in the PR description so every landed change stays tracked and linked for future releases.

## Hard Constraints

- Keep the macOS 11.0 floor in `build.sh`, `build-split.sh`, `release.sh`, and both `Info.plist` files. Gate newer APIs (such as `SMAppService`) behind `#available`.
- Keep `pathp.app` free of third-party runtime package dependencies (only `dnsgate` probes Cloudflare trace / NextDNS / DoH when its window is open).
- Keep the FinderSync extension safe on right-click: no per-volume `stat()` or symlink resolution on the menu path, and never invoke `adb` inside the sandboxed extension.
- Never silently raise or remove the safety caps on tree depth, entry count, or clipboard content size.
- Never delete or modify source files on a connected Android device.
- Never silently rename NTFS-unfriendly filenames; warn the user and let them decide.
- Keep destination SHA-256 hashing single-stream sequential so external spinning HDDs do not thrash.
