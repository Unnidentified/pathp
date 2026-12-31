# Troubleshooting

Fixes for the problems people actually run into, roughly in the order they tend to appear: first launch, the Finder menu, then adbpull and adbpush. If your problem is a known trade-off rather than a fault, it will be listed in [limitations.md](limitations.md).

## macOS says pathp is damaged or cannot be opened

The app is ad-hoc signed without Apple notarization. Use the `.pkg` installer (which strips quarantine automatically), or clear the flag manually once on local builds or Homebrew installs:

```bash
xattr -cr /Applications/pathp.app
```

If macOS still blocks it or permissions get stuck after upgrading, run **Uninstall and Purge pathp** from the `.pkg` (which also clears saved TCC permissions), then reinstall via the `.pkg`.

## A module is missing from the menu bar

Open **Config** from the menu bar (or click `pathp.app` in Applications) and check the **Modules** list. Unchecking `adbpull`, `adbpush`, `pathcop`, `dnsgate`, `squares`, `paper` or `textext` removes it from the menu bar, closes its window and stops its background work (and for `pathcop`, removes the Finder right-click items immediately). If a module is checked but missing from the `pathp` popover, check whether it was toggled to `hide` in Config (click `show` to put it back in the popover), and click `open` beside its name to open the window directly (`close` hides the window without disabling the module). Check the box again if disabled to restore it with all saved paths and preferences intact.

## The right-click menu does not show up

Work through these in order:

1. Open **System Settings > General > Login Items & Extensions > Finder Extensions** and confirm **pathp** is toggled on.
2. Check that macOS has the extension registered:
   ```bash
   pluginkit -m -v -i com.gefaass.pathp.ext
   ```
   To force-enable it:
   ```bash
   pluginkit -e use -i com.gefaass.pathp.ext
   ```
3. Restart Finder:
   ```bash
   killall Finder
   ```
4. Make sure there is only one copy of `pathp.app` on disk. Remove build outputs, an old `pathcop.app`, or duplicates sitting in `Downloads`, since Finder may register the wrong copy.

## The menu does not appear on external drives or network shares

Update to 2.1 or newer, where external volumes are supported. Mounted drives are picked up live, with no relaunch needed.

One exception is deliberate: loose files at the very root of an external drive do not get the menu, because registering the drive root would replace the drive's sidebar icon with the pathp icon. Files inside folders on the drive work fine. See [limitations.md](limitations.md) for the full explanation.

## Settings changes do not apply

pathcop settings live in a small JSON file. Check that it exists and is readable:

```bash
cat "$HOME/Library/Application Support/pathp/prefs.json"
```

The extension reads this file fresh on every right-click, so toggling a checkbox in the pathcop window applies immediately. There is no need to restart pathp or Finder.

## Start on login unchecks itself

On macOS 13 and newer, registering a login item can fail if the app was launched from a translocated path outside `/Applications/pathp.app`. Install via the `.pkg` (or move `pathp.app` into `/Applications` and run `xattr -cr /Applications/pathp.app`), relaunch it, and toggle Start on login again in the Config window.

## Copy Contents prints "(no readable text files found)"

Everything you selected was skipped. That happens when files are filtered out as binary, contain a NUL byte in their first 8192 bytes, are hidden files inside a folder, or cannot be read because of permissions. Try selecting a plain text file directly to confirm Copy Contents itself is working.

## adbpull or adbpush says "adb not found"

Neither module bundles `adb`. Install Android Platform Tools with Homebrew:

```bash
brew install --cask android-platform-tools
```

Or extract Google's Platform Tools zip into `~/Downloads/platform-tools/`, so that `~/Downloads/platform-tools/adb` exists. Then click **Refresh** in the adbpull or adbpush window.

## adbpull or adbpush says the device is unauthorized or offline

1. Unlock the Android phone and accept the **Allow USB debugging** prompt.
2. Check the USB connection mode, and that the cable carries data, not just power. Replugging often clears an `offline` state.
3. Click **Refresh** in the adbpull window.

## adbpull says it is pull-only (or adbpush says it is push-only)

That message appears when typing or pasting paths by hand so the wrong side holds a Mac path or an Android path. `adbpull` only pulls from the phone to the Mac (Origin must be an Android path like `/storage/emulated/0/...`). `adbpush` only pushes from the Mac to the phone (Origin must be a Mac or drive path, Destination must be an Android path). Fix the fields and the message clears.

## adbpush warns about overwriting files

Before writing anything, `adbpush` checks which target paths already exist on the device and lists them for confirmation. Click **Cancel** to leave the device untouched, or **Overwrite and push** to replace only those listed files. Nothing else on the device is ever deleted.

## adbpull or adbpush warns about NTFS-unfriendly filenames

Some Android filenames are fine on the phone but illegal on Windows NTFS: paths containing `<>:"\|?*` or control characters, reserved device names (`CON`, `PRN`, `AUX`, `NUL`, `COM1`-`COM9`, `LPT1`-`LPT9`), or ending with a dot or a space, like `mp3.`. Both tools flag these before copying and never rename anything silently.

Click **Continue** if your destination filesystem accepts those names, as APFS and ext4 do. Click **Cancel** if you would rather rename the files on the phone first.

## byper shows "standalone app running" or "CLI setup needed"

- **`standalone app running`:** standalone `byper.app` is already open, so `pathp` skips creating a duplicate battery pill. Quit standalone `byper.app`, then toggle `byper` off and back on in **Config** to switch to the hosted pill.
- **`CLI setup needed`:** `/usr/local/bin/byper` is missing or not SUID root (for example after `brew uninstall --cask byper`). Click an action inside `byper`'s popover (such as enabling bypass) to run the CLI-only installer (`pathp` never prompts during background polls and never modifies `/Applications/byper.app`).
- **Bypass fails with "Not allowed to attach":** SIP's debug restriction is still enabled. Boot into Recovery, open Terminal, and run `csrutil enable --without debug`.
- **`byper` is greyed out as "Apple Silicon only":** expected on Intel (`x86_64`) Macs, because `byper`'s charge bypass only supports Apple Silicon.

## dnsgate says daemon missing, stopped, or tunnel fails

- **First-time setup or after an update:** Click **Setup** in the bottom-left corner (or choose **Setup / update daemon...** from the WARP selector) and approve the Touch ID or password prompt to install or update `/usr/local/libexec/pathp-dnsgate`.
- **Inspect live state and logs:** Click **Details** to inspect the Cloudflare trace, NextDNS/DoH probe result, and daemon counters, then click **Open Log** to open `~/.config/cfwarp/logs/dnsgate.log`.
- **Tunnel conflict with official WARP:** Installing `dnsgate` unloads `com.cloudflare.1dot1dot1dot1.macos.warp.daemon` if active. Use the **Uninstall daemon...** item in the WARP selector if you want to remove `/Library/LaunchDaemons/com.gefaass.pathp.dnsgate.plist` and restore your previous network DNS settings.

## squares skips passwords, files, or stops capturing

- **Passwords and files are filtered intentionally:** `squares` (formerly `paper`) ignores concealed/auto-generated pasteboard items (password managers) and file copies (`public.file-url`).
- **Paused or expired:** Check whether the **Pause** button reads **Resume**, or if **Keep** is set to a short window like `15 min`. History is stored locally in `~/Library/Application Support/pathp/squares.json` (`0600`, auto-migrated from `paper.json`).

## textext shortcut does not trigger or fails to capture

- **Shortcut conflict or unavailable code:** Open `textext` from the menu bar and check its status line. If `Shift+Cmd+2` or your custom shortcut is taken by macOS or another app, click the shortcut box to record a different modifier+key combination, or click **Reset** to restore `Shift+Cmd+2`.
- **Screen capture permission:** If interactive region selection fails or only captures the desktop wallpaper, ensure macOS Screen Recording access is allowed for `pathp.app` under **System Settings > Privacy & Security > Screen & System Audio Recording**. After upgrading an ad-hoc build, run the `.pkg` **Uninstall and Purge pathp** option (or toggle `pathp` out and back in under Privacy & Security) so TCC refreshes its code signature.

## SHA-256 verification reports missing, extra or mismatched files

- **Mismatched:** a file changed or was corrupted during the transfer. Re-run the transfer into an empty destination folder.
- **Extra:** unrelated files were already sitting in the destination folder before the pull. Pull into an empty folder for a clean verification.
- **Missing:** check whether the destination drive disconnected or ran out of space partway through.
