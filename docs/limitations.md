# Limitations

The known limits of pathp, grouped by area. A few of these are deliberate trade-offs, and those say why. If something here looks like a bug you are hitting, [troubleshooting.md](troubleshooting.md) may have the fix.

## Finder menu

- **Loose files at the root of an external drive do not get the menu.** The menu works on and inside every folder on the drive, but not on files sitting directly at the drive root, and not on the empty root background. This is deliberate: registering the drive root itself makes macOS replace the drive's sidebar icon with the pathp icon (Apple bug `FB16171915`), so the extension registers each drive's top-level folders instead. One side effect: dragging one of those top-level folders into Sidebar Favorites shows the pathp icon on that folder.
- **Copy Tree and Copy Contents have safety caps.** Copy Tree stops at 5000 entries or a depth of 8. Copy Contents stops at 200 files, 1 MB in total, 256 KB read per file, or 50,000 characters per file in a tree. Hidden files are skipped while walking folders. The caps keep a right-click from hanging Finder on a huge folder.
- **The extension is sandboxed.** It has read-only access to user-selected files, `/` and `/Volumes/`. Special virtual filesystems outside those roots may not show the menu.
- **macOS 11.0 is the minimum.** The interface relies on SF Symbols and `UniformTypeIdentifiers`, so older macOS versions are unsupported.

## Signing and first launch

- **Builds are ad-hoc signed, not notarized.** They are signed locally with `codesign -s -`, so macOS may block the first launch until you run `xattr -cr /Applications/pathp.app` once.
- **The Finder extension may need a manual toggle.** Registering it with `pluginkit -e use` is not always enough. macOS may still ask you to enable pathp once under **System Settings > General > Login Items & Extensions > Finder Extensions**.
- **The Finder icon is static when pathp is not running.** While pathp runs, the app icon follows your Auto, Dark or Light setting. When it is not running, Finder shows the bundled `AppIcon.icns`, which is the dark version.

## adbpull, adbpush and Android

- **`adb` is not bundled.** Both modules look for `adb` on your `PATH` and in the usual install folders (`~/Downloads/platform-tools/adb`, `/opt/homebrew/bin/adb`, `/usr/local/bin/adb`, the Android SDK). Install Android Platform Tools separately if you do not have it.
- **Unfriendly filenames are never renamed for you.** If a path contains `<>:"\|?*` or control characters, uses a reserved Windows device name (`CON`, `PRN`, `AUX`, `NUL`, `COM1`-`COM9`, `LPT1`-`LPT9`), or ends with a dot or a space, pathp warns you before copying and lets you continue or cancel. Your filenames stay exactly as they are.
- **Direction safety:** `adbpull` never modifies or deletes anything on the Android device. `adbpush` writes only the files its preflight listed and you confirmed, never deletes anything on the phone, and does not offer **Preserve timestamps** because `adb push` has no `-a` flag.
- **macOS `.DS_Store` files are skipped on push.** Other dotfiles (such as `.nomedia`) are pushed if present so Android MediaStore behavior stays predictable.
- **Standalone cask:** `adbpush` is bundled inside `pathp` only (no separate standalone cask).

## Testing

- **Some things are only verified by hand.** The offline unit tests in `Tests/run-tests.swift` cover adbpull parsing, NTFS scanning, pull planning and manifest comparison, and CI verifies builds and signatures. The Finder right-click interface and real USB phone transfers still need manual testing on a Mac.
