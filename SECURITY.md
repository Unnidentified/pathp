# Security Policy

## Supported Versions

Security fixes are released on the latest `2.x` version on `main`.

| Version | Supported |
|---|---|
| `2.x` | Yes |
| `< 2.0` | No |

## Privilege Model and Trust Boundaries

`pathp` ships an unprivileged macOS host app (`com.gefaass.pathp`) and a sandboxed Finder Sync extension (`com.gefaass.pathp.ext`). The extension runs under App Sandbox with read-only access to user-selected files plus temporary read-only exceptions for `/` and `/Volumes/` so context menus work across internal and external drives.

The host app and extension share settings through a local JSON file at `~/Library/Application Support/pathp/prefs.json` (with automatic migration from legacy `pathcop/prefs.json` and `CopyPath/prefs.json`). All `adb` subprocess execution for the bundled `adbpull` and `adbpush` windows runs strictly inside the unprivileged host app, never inside the sandboxed Finder extension. Neither binary makes network requests or requests elevated privileges. `adbpull` never modifies or deletes files on connected Android devices, and `adbpush` writes only the confirmed preflight files without ever deleting anything on the device.

Security-sensitive areas include:

- Path quoting in Copy Path when pasting paths into a shell
- File reading, symlink handling, and size limits in Copy Contents and Copy Tree
- Entitlements in `Resources/ext.entitlements`
- Shell quoting of remote Android paths and `adb` binary lookup in `Sources/App/Shared/Adb/`, `Sources/App/Modules/AdbPull/`, and `Sources/App/Modules/AdbPush/`
- Destination path handling during pull and push, overwrite checks, and SHA-256 verification
- Packaging and ad-hoc code signing in `build.sh`, `build-split.sh`, and `release.sh`

## Reporting a Vulnerability

Please do not open a public GitHub issue for security vulnerabilities.

Instead, report vulnerabilities privately through [GitHub Security Advisories](https://github.com/Unnidentified/pathp/security/advisories/new) on this repository. Include:

- A description of the issue and affected file
- Steps to reproduce
- Your macOS version and architecture (arm64 or x86_64)

You should expect an initial response acknowledging receipt, followed by investigation and a fix in a new release.
