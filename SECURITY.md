# Security Policy

## Supported Versions

Security fixes are released on the latest `2.x` version on `main`.

| Version | Supported |
|---|---|
| `2.x` | Yes |
| `< 2.0` | No |

## Privilege Model and Trust Boundaries

`pathp` ships an unprivileged macOS host app (`com.gefaass.pathp`) and a sandboxed Finder Sync extension (`com.gefaass.pathp.ext`). The extension runs under App Sandbox with read-only access to user-selected files plus temporary read-only exceptions for `/` and `/Volumes/` so context menus work across internal and external drives.

The host app and extension share settings through a local JSON file at `~/Library/Application Support/pathp/prefs.json` (with automatic migration from legacy `pathcop/prefs.json` and `CopyPath/prefs.json`). All `adb` subprocess execution for the bundled `adbpull` and `adbpush` windows runs strictly inside the unprivileged host app, never inside the sandboxed Finder extension. `pathp.app` itself is never SUID, never runs as root, and makes zero network requests. `adbpull` never modifies or deletes files on connected Android devices, and `adbpush` writes only the confirmed preflight files without ever deleting anything on the device.

On Apple Silicon (`arm64`) builds only, the optional vendored `byper` module (`3.3.2`, under `Vendor/byper/`) bundles non-SUID `Contents/Resources/byper` (`0755`) and `Contents/Resources/byper-cli-installer` (`0755`). Background status polls never prompt for admin rights. When an explicit user action requires charge bypass and `/usr/local/bin/byper` is missing or non-SUID, `AuthorizationExecuteWithPrivileges` invokes `byper-cli-installer install-cli-only <cli-src>` with a sanitized environment and absolute non-symlink regular-file checks, installing only `/usr/local/bin/byper` (`root:wheel`, `4755`) plus `byp` and `chbypass` symlinks without modifying `/Applications/byper.app`.

Security-sensitive areas include:

- Path quoting in Copy Path when pasting paths into a shell
- File reading, symlink handling, and size limits in Copy Contents and Copy Tree
- Entitlements in `Resources/ext.entitlements`
- Shell quoting of remote Android paths and `adb` binary lookup in `Sources/App/Shared/Adb/`, `Sources/App/Modules/AdbPull/`, and `Sources/App/Modules/AdbPush/`
- Destination path handling during pull and push, overwrite checks, and SHA-256 verification
- The `arm64`-only `byper` CLI-only privileged installer (`Vendor/byper/src/app/install_helper.c`), SUID detection (`isCliSuidRoot`), and per-uid lockfile handling (`/tmp/byp_gui.<uid>.lock`)
- The `dnsgate` root LaunchDaemon installer (`Sources/App/Modules/DnsGate/dnsgate-daemon-installer.c`) and vendored `cfwarpd` daemon (`Vendor/cfwarpd/`)
- Packaging, ad-hoc code signing, and dual-mode installer/uninstaller scripts in `build.sh`, `build-split.sh`, `release.sh`, and `scripts/build-pkg.sh`

## Reporting a Vulnerability

Please do not open a public GitHub issue for security vulnerabilities.

Instead, report vulnerabilities privately through [GitHub Security Advisories](https://github.com/Unnidentified/pathp/security/advisories/new) on this repository. Include:

- A description of the issue and affected file
- Steps to reproduce
- Your macOS version and architecture (arm64 or x86_64)

You should expect an initial response acknowledging receipt, followed by investigation and a fix in a new release.
