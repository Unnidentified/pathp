#!/bin/bash
# Build a dual-mode macOS installer/uninstaller .pkg for pathp.
# Usage:
#   ./scripts/build-pkg.sh <app-path> <out-pkg> [version]
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "Usage: $0 <app-path> <out-pkg> [version]" >&2
  exit 2
fi

APP_PATH="$1"
OUT_PKG="$2"
VERSION="${3:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${APP_PATH}/Contents/Info.plist")}"

if [ ! -d "${APP_PATH}" ]; then
  echo "App bundle not found: ${APP_PATH}" >&2
  exit 1
fi

ARCH=$(/usr/bin/lipo -archs "${APP_PATH}/Contents/MacOS/pathp" | /usr/bin/awk '{print $1}')
HOST_ARCH_ATTR=""
ARCH_LABEL="Intel (x86_64)"
BYPER_WELCOME=""
BYPER_DESC=""
if [ "${ARCH}" = "arm64" ]; then
  HOST_ARCH_ATTR=' hostArchitectures="arm64"'
  ARCH_LABEL="Apple Silicon (arm64)"
  BYPER_WELCOME=" installs the SUID <code>byper</code> CLI (Apple Silicon),"
  BYPER_DESC=" arm64 byper SUID CLI,"
fi

WORK=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/pathp-pkg.XXXXXX")
trap 'rm -rf "${WORK}"' EXIT

STAGE_ROOT="${WORK}/root"
COMP_PLIST="${WORK}/components.plist"
INSTALL_SCRIPTS="${WORK}/scripts-install"
UNINSTALL_SCRIPTS="${WORK}/scripts-uninstall"
RESOURCES_DIR="${WORK}/resources"
DIST_XML="${WORK}/Distribution.xml"
INSTALL_PKG="${WORK}/pathp-install.pkg"
UNINSTALL_PKG="${WORK}/pathp-uninstall.pkg"

mkdir -p "${STAGE_ROOT}/Applications" \
         "${INSTALL_SCRIPTS}" \
         "${UNINSTALL_SCRIPTS}" \
         "${RESOURCES_DIR}"

/usr/bin/ditto "${APP_PATH}" "${STAGE_ROOT}/Applications/pathp.app"

cat > "${COMP_PLIST}" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<array>
  <dict>
    <key>BundleHasStrictIdentifier</key>
    <true/>
    <key>BundleIsRelocatable</key>
    <false/>
    <key>BundleIsVersionChecked</key>
    <false/>
    <key>BundleOverwriteAction</key>
    <string>upgrade</string>
    <key>RootRelativeBundlePath</key>
    <string>Applications/pathp.app</string>
  </dict>
</array>
</plist>
EOF

cat > "${INSTALL_SCRIPTS}/preinstall" <<'EOF'
#!/bin/bash
set -u

resolve_console_user() {
  CONSOLE_USER=$(/usr/bin/stat -f '%Su' /dev/console 2>/dev/null || echo "")
  case "${CONSOLE_USER}" in
    ""|"root"|"loginwindow"|"_mbsetupuser")
      CONSOLE_USER=""
      CONSOLE_UID=""
      CONSOLE_HOME=""
      return
      ;;
  esac
  CONSOLE_UID=$(/usr/bin/id -u "${CONSOLE_USER}" 2>/dev/null || echo "")
  CONSOLE_HOME=$(/usr/bin/dscl . -read "/Users/${CONSOLE_USER}" NFSHomeDirectory 2>/dev/null | /usr/bin/awk '{print $2}' | /usr/bin/head -n1)
  if [ -z "${CONSOLE_HOME}" ] || [ ! -d "${CONSOLE_HOME}" ]; then
    CONSOLE_HOME="/Users/${CONSOLE_USER}"
  fi
}

run_as_console_user() {
  if [ -n "${CONSOLE_USER}" ] && [ -n "${CONSOLE_UID}" ]; then
    /bin/launchctl asuser "${CONSOLE_UID}" /usr/bin/sudo -u "${CONSOLE_USER}" -H "$@"
  fi
}

resolve_console_user

# Quit existing pathp cleanly before swapping /Applications/pathp.app.
if /usr/bin/pgrep -x pathp >/dev/null 2>&1; then
  run_as_console_user /usr/bin/osascript -e 'tell application id "com.gefaass.pathp" to quit' >/dev/null 2>&1 || true
  for _ in $(/usr/bin/seq 1 15); do
    /usr/bin/pgrep -x pathp >/dev/null 2>&1 || break
    /bin/sleep 0.2
  done
  /usr/bin/pkill -TERM -x pathp >/dev/null 2>&1 || true
  /bin/sleep 0.4
  /usr/bin/pkill -KILL -x pathp >/dev/null 2>&1 || true
fi

if [ -n "${CONSOLE_USER}" ]; then
  run_as_console_user /usr/bin/pluginkit -e ignore -i com.gefaass.pathp.ext >/dev/null 2>&1 || true
fi
/usr/bin/pkill -TERM -x pathext >/dev/null 2>&1 || true
/bin/sleep 0.2
/usr/bin/pkill -KILL -x pathext >/dev/null 2>&1 || true

# Ensure a clean target directory without stale bundle leftovers.
if [ -e /Applications/pathp.app ]; then
  /bin/rm -rf /Applications/pathp.app
fi

exit 0
EOF

cat > "${INSTALL_SCRIPTS}/postinstall" <<'EOF'
#!/bin/bash
set -u

APP="/Applications/pathp.app"
RES="${APP}/Contents/Resources"
DAEMON_BIN="/usr/local/libexec/pathp-dnsgate"
DAEMON_PLIST="/Library/LaunchDaemons/com.gefaass.pathp.dnsgate.plist"
DAEMON_SOCK="/var/run/pathp-dnsgate.sock"

resolve_console_user() {
  CONSOLE_USER=$(/usr/bin/stat -f '%Su' /dev/console 2>/dev/null || echo "")
  case "${CONSOLE_USER}" in
    ""|"root"|"loginwindow"|"_mbsetupuser")
      CONSOLE_USER=""
      CONSOLE_UID=""
      CONSOLE_HOME=""
      return
      ;;
  esac
  CONSOLE_UID=$(/usr/bin/id -u "${CONSOLE_USER}" 2>/dev/null || echo "")
  CONSOLE_HOME=$(/usr/bin/dscl . -read "/Users/${CONSOLE_USER}" NFSHomeDirectory 2>/dev/null | /usr/bin/awk '{print $2}' | /usr/bin/head -n1)
  if [ -z "${CONSOLE_HOME}" ] || [ ! -d "${CONSOLE_HOME}" ]; then
    CONSOLE_HOME="/Users/${CONSOLE_USER}"
  fi
}

run_as_console_user() {
  if [ -n "${CONSOLE_USER}" ] && [ -n "${CONSOLE_UID}" ]; then
    /bin/launchctl asuser "${CONSOLE_UID}" /usr/bin/sudo -u "${CONSOLE_USER}" -H "$@"
  fi
}

resolve_console_user

# 1. Clear quarantine attributes, normalize ownership, and register bundle.
/usr/bin/xattr -cr "${APP}" >/dev/null 2>&1 || true
/usr/sbin/chown -R root:wheel "${APP}" >/dev/null 2>&1 || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${APP}" >/dev/null 2>&1 || true

# 2. Complete arm64 byper SUID CLI setup (only install when standalone byper.app
#    is absent or /usr/local/bin/byper is missing/non-SUID).
BYPER_CLI_SRC="${RES}/byper"
BYPER_HELPER="${RES}/byper-cli-installer"
if [ -x "${BYPER_CLI_SRC}" ] && [ -x "${BYPER_HELPER}" ]; then
  INSTALL_BYPER_CLI=1
  if [ -d /Applications/byper.app ] && [ -u /usr/local/bin/byper ]; then
    INSTALL_BYPER_CLI=0
  fi
  if [ "${INSTALL_BYPER_CLI}" -eq 1 ]; then
    "${BYPER_HELPER}" install-cli-only "${BYPER_CLI_SRC}" >/dev/null 2>&1 || true
  fi
fi

# 3. Complete dnsgate root daemon + user config setup so dnsgate never prompts mid-session.
CFWARPD_SRC="${RES}/cfwarpd"
DNSGATE_HELPER="${RES}/dnsgate-daemon-installer"
if [ -x "${CFWARPD_SRC}" ] && [ -x "${DNSGATE_HELPER}" ] && [ -n "${CONSOLE_USER}" ] && [ -d "${CONSOLE_HOME}" ]; then
  CFWARP_DIR="${CONSOLE_HOME}/.config/cfwarp"
  CFG_YML="${CFWARP_DIR}/config.yml"
  ID_JSON="${CFWARP_DIR}/config-native.json"
  LOG_DIR="${CFWARP_DIR}/logs"
  LOG_FILE="${LOG_DIR}/dnsgate.log"
  STARTUP_LOG="${LOG_DIR}/dnsgate.startup.log"

  FRESH_DNSGATE_CFG=0
  if [ ! -f "${CFG_YML}" ]; then
    FRESH_DNSGATE_CFG=1
  fi

  /bin/mkdir -p "${LOG_DIR}"
  if [ "${FRESH_DNSGATE_CFG}" -eq 1 ]; then
    cat > "${CFG_YML}" <<'YAML'
# pathp dnsgate config

nextdns: {}

dns:
  mode: default

excludes: []
YAML
    /bin/chmod 0644 "${CFG_YML}" || true
  fi
  /usr/sbin/chown -R "${CONSOLE_USER}:staff" "${CFWARP_DIR}" >/dev/null 2>&1 || true

  if [ ! -f "${ID_JSON}" ]; then
    run_as_console_user "${CFWARPD_SRC}" register "${ID_JSON}" >/dev/null 2>&1 || true
  fi

  STAGE_DNS=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/pathp-dnsgate-pkg.XXXXXX")
  STAGED_PLIST="${STAGE_DNS}/com.gefaass.pathp.dnsgate.plist"
  STAGED_SHA="${STAGE_DNS}/dnsgate.sha256"

  /usr/bin/shasum -a 256 "${CFWARPD_SRC}" | /usr/bin/awk '{print $1}' > "${STAGED_SHA}"
  cat > "${STAGED_PLIST}" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.gefaass.pathp.dnsgate</string>
    <key>ProgramArguments</key>
    <array>
        <string>${DAEMON_BIN}</string>
        <string>-config</string>
        <string>${CFG_YML}</string>
        <string>-log</string>
        <string>${LOG_FILE}</string>
        <string>-sock</string>
        <string>${DAEMON_SOCK}</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>EnvironmentVariables</key>
    <dict>
        <key>GOGC</key>
        <string>300</string>
    </dict>
    <key>ThrottleInterval</key>
    <integer>5</integer>
    <key>ExitTimeOut</key>
    <integer>8</integer>
    <key>StandardOutPath</key>
    <string>${STARTUP_LOG}</string>
    <key>StandardErrorPath</key>
    <string>${STARTUP_LOG}</string>
</dict>
</plist>
PLIST

  "${DNSGATE_HELPER}" install "${CFWARPD_SRC}" "${STAGED_PLIST}" "${STAGED_SHA}" "0" >/dev/null 2>&1 || true
  /bin/rm -rf "${STAGE_DNS}"

  # Wait briefly for socket readiness; on a brand-new install keep the tunnel
  # stopped so routing stays direct until the user enables dnsgate.
  if [ "${FRESH_DNSGATE_CFG}" -eq 1 ]; then
    for _ in $(/usr/bin/seq 1 40); do
      if CFWARP_SOCK="${DAEMON_SOCK}" "${CFWARPD_SRC}" ctl ping >/dev/null 2>&1; then
        CFWARP_SOCK="${DAEMON_SOCK}" "${CFWARPD_SRC}" ctl dns default >/dev/null 2>&1 || true
        CFWARP_SOCK="${DAEMON_SOCK}" "${CFWARPD_SRC}" ctl stop >/dev/null 2>&1 || true
        break
      fi
      /bin/sleep 0.2
    done
  fi
fi

# 4. Enable FinderSync extension in the active console user session.
if [ -n "${CONSOLE_USER}" ] && [ -n "${CONSOLE_UID}" ]; then
  run_as_console_user /usr/bin/pluginkit -a "${APP}/Contents/PlugIns/pathp.appex" >/dev/null 2>&1 || true
  run_as_console_user /usr/bin/pluginkit -e use -i com.gefaass.pathp.ext >/dev/null 2>&1 || true
fi

exit 0
EOF

cat > "${UNINSTALL_SCRIPTS}/postinstall" <<'EOF'
#!/bin/bash
set -u

APP="/Applications/pathp.app"
DAEMON_BIN="/usr/local/libexec/pathp-dnsgate"
DAEMON_SHA="/usr/local/libexec/pathp-dnsgate.sha256"
DAEMON_PLIST="/Library/LaunchDaemons/com.gefaass.pathp.dnsgate.plist"
DAEMON_SOCK="/var/run/pathp-dnsgate.sock"

resolve_console_user() {
  CONSOLE_USER=$(/usr/bin/stat -f '%Su' /dev/console 2>/dev/null || echo "")
  case "${CONSOLE_USER}" in
    ""|"root"|"loginwindow"|"_mbsetupuser")
      CONSOLE_USER=""
      CONSOLE_UID=""
      CONSOLE_HOME=""
      return
      ;;
  esac
  CONSOLE_UID=$(/usr/bin/id -u "${CONSOLE_USER}" 2>/dev/null || echo "")
  CONSOLE_HOME=$(/usr/bin/dscl . -read "/Users/${CONSOLE_USER}" NFSHomeDirectory 2>/dev/null | /usr/bin/awk '{print $2}' | /usr/bin/head -n1)
  if [ -z "${CONSOLE_HOME}" ] || [ ! -d "${CONSOLE_HOME}" ]; then
    CONSOLE_HOME="/Users/${CONSOLE_USER}"
  fi
}

run_as_console_user() {
  if [ -n "${CONSOLE_USER}" ] && [ -n "${CONSOLE_UID}" ]; then
    /bin/launchctl asuser "${CONSOLE_UID}" /usr/bin/sudo -u "${CONSOLE_USER}" -H "$@"
  fi
}

resolve_console_user

# 1. Gracefully quit pathp first so active modules run normal shutdown hooks.
if /usr/bin/pgrep -x pathp >/dev/null 2>&1; then
  run_as_console_user /usr/bin/osascript -e 'tell application id "com.gefaass.pathp" to quit' >/dev/null 2>&1 || true
  for _ in $(/usr/bin/seq 1 15); do
    /usr/bin/pgrep -x pathp >/dev/null 2>&1 || break
    /bin/sleep 0.2
  done
  /usr/bin/pkill -TERM -x pathp >/dev/null 2>&1 || true
  /bin/sleep 0.4
  /usr/bin/pkill -KILL -x pathp >/dev/null 2>&1 || true
fi

# 2. Deactivate and unregister FinderSync extension + hooked pathext worker.
if [ -n "${CONSOLE_USER}" ]; then
  run_as_console_user /usr/bin/pluginkit -e ignore -i com.gefaass.pathp.ext >/dev/null 2>&1 || true
  run_as_console_user /usr/bin/pluginkit -r "${APP}/Contents/PlugIns/pathp.appex" >/dev/null 2>&1 || true
fi
/usr/bin/pkill -TERM -x pathext >/dev/null 2>&1 || true
/bin/sleep 0.3
/usr/bin/pkill -KILL -x pathext >/dev/null 2>&1 || true

# 3. Cleanly disarm byper runtime holds, caffeinate, auto-run, and owned lid sleep
#    when standalone /Applications/byper.app is not installed.
if [ ! -d /Applications/byper.app ]; then
  if [ -x /usr/local/bin/byper ] && [ -n "${CONSOLE_USER}" ]; then
    run_as_console_user /usr/local/bin/byper auto stop >/dev/null 2>&1 || true
    run_as_console_user /usr/local/bin/byper off >/dev/null 2>&1 || true
    run_as_console_user /usr/local/bin/byper lid off >/dev/null 2>&1 || true
    run_as_console_user /usr/local/bin/byper caffeinate off >/dev/null 2>&1 || true
  fi

  if [ -n "${CONSOLE_USER}" ]; then
    LID_OWNED=$(run_as_console_user /usr/bin/defaults read com.gefaass.byper byp_lid_sleep_owned 2>/dev/null || echo "0")
    if [ "${LID_OWNED}" = "1" ] || [ "${LID_OWNED}" = "true" ]; then
      /usr/bin/pmset -a disablesleep 0 >/dev/null 2>&1 || true
    fi
  fi

  for pidfile in /tmp/byp_caffeine.*.pid /tmp/byp_auto_run.*.pid /tmp/byp_app_caffeine.* /tmp/byp_gui.*.pid; do
    [ -f "${pidfile}" ] || continue
    PID=$(/bin/cat "${pidfile}" 2>/dev/null | /usr/bin/tr -dc '0-9')
    if [ -n "${PID}" ] && [ "${PID}" -gt 1 ] 2>/dev/null; then
      /bin/kill -TERM "${PID}" >/dev/null 2>&1 || true
    fi
  done

  # Never unlink /tmp/byp_lldb.lock (flock invariant); clean pathp/byper pid/lock artifacts.
  /bin/rm -f \
    /tmp/byp_caffeine.*.pid \
    /tmp/byp_auto_run.*.pid \
    /tmp/byp_auto_run.*.lock \
    /tmp/byp_gui.*.lock \
    /tmp/byp_gui.*.pid \
    /tmp/byp_app_caffeine.* \
    /tmp/byp_cmd_*.lldb \
    /tmp/byp_lldb_debug.log \
    /usr/local/bin/byper \
    /usr/local/bin/byp \
    /usr/local/bin/chbypass

  if [ -n "${CONSOLE_USER}" ]; then
    run_as_console_user /usr/bin/defaults delete com.gefaass.byper >/dev/null 2>&1 || true
    if [ -d "${CONSOLE_HOME}" ]; then
      /bin/rm -f "${CONSOLE_HOME}/Library/Preferences/com.gefaass.byper.plist"
    fi
  fi
fi

# 4. Deactivate dnsgate tunnel + DNS failover and remove LaunchDaemon.
if [ -S "${DAEMON_SOCK}" ]; then
  CTRL_BIN=""
  if [ -x "${APP}/Contents/Resources/cfwarpd" ]; then
    CTRL_BIN="${APP}/Contents/Resources/cfwarpd"
  elif [ -x "${DAEMON_BIN}" ]; then
    CTRL_BIN="${DAEMON_BIN}"
  fi
  if [ -n "${CTRL_BIN}" ]; then
    CFWARP_SOCK="${DAEMON_SOCK}" "${CTRL_BIN}" ctl dns default >/dev/null 2>&1 || true
    CFWARP_SOCK="${DAEMON_SOCK}" "${CTRL_BIN}" ctl stop >/dev/null 2>&1 || true
  fi
fi

if [ -x "${APP}/Contents/Resources/dnsgate-daemon-installer" ]; then
  "${APP}/Contents/Resources/dnsgate-daemon-installer" uninstall >/dev/null 2>&1 || true
fi

/bin/launchctl bootout system/com.gefaass.pathp.dnsgate >/dev/null 2>&1 || true
/bin/launchctl bootout system/com.gefaass.cfwarpd >/dev/null 2>&1 || true
/usr/bin/pkill -TERM -f "${DAEMON_BIN}" >/dev/null 2>&1 || true
/bin/sleep 0.4
/usr/bin/pkill -KILL -f "${DAEMON_BIN}" >/dev/null 2>&1 || true
/bin/rm -f "${DAEMON_PLIST}" "${DAEMON_BIN}" "${DAEMON_SHA}" "${DAEMON_SOCK}"

# 5. Unregister bundle, purge app files, preferences, receipts, and saved TCC permissions.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "${APP}" >/dev/null 2>&1 || true

if [ -n "${CONSOLE_USER}" ]; then
  run_as_console_user /usr/bin/defaults delete com.gefaass.pathp >/dev/null 2>&1 || true
  run_as_console_user /usr/bin/defaults delete com.gefaass.pathp.ext >/dev/null 2>&1 || true
fi

if [ -n "${CONSOLE_HOME}" ] && [ -d "${CONSOLE_HOME}" ]; then
  /bin/rm -rf \
    "${CONSOLE_HOME}/.config/cfwarp" \
    "${CONSOLE_HOME}/Library/Application Support/pathp" \
    "${CONSOLE_HOME}/Library/Application Support/pathcop" \
    "${CONSOLE_HOME}/Library/Application Support/CopyPath" \
    "${CONSOLE_HOME}/Library/Containers/com.gefaass.pathp.ext" \
    "${CONSOLE_HOME}/Library/Group Containers/group.com.gefaass.pathp" \
    "${CONSOLE_HOME}/Library/Saved Application State/com.gefaass.pathp.savedState" \
    "${CONSOLE_HOME}/Library/Caches/com.gefaass.pathp" \
    "${CONSOLE_HOME}/Library/Preferences/com.gefaass.pathp.plist" \
    "${CONSOLE_HOME}/Library/Preferences/com.gefaass.pathp.ext.plist"
fi

/bin/rm -rf "${APP}"

for svc in ScreenCapture Accessibility ListenEvent All; do
  if [ -n "${CONSOLE_USER}" ]; then
    run_as_console_user /usr/bin/tccutil reset "${svc}" com.gefaass.pathp >/dev/null 2>&1 || true
    run_as_console_user /usr/bin/tccutil reset "${svc}" com.gefaass.pathp.ext >/dev/null 2>&1 || true
  fi
  /usr/bin/tccutil reset "${svc}" com.gefaass.pathp >/dev/null 2>&1 || true
  /usr/bin/tccutil reset "${svc}" com.gefaass.pathp.ext >/dev/null 2>&1 || true
done

/usr/sbin/pkgutil --forget com.gefaass.pathp.pkg.install >/dev/null 2>&1 || true
/usr/sbin/pkgutil --forget com.gefaass.pathp.pkg.uninstall >/dev/null 2>&1 || true
/usr/sbin/pkgutil --forget com.gefaass.pathp.pkg >/dev/null 2>&1 || true

exit 0
EOF

chmod 0755 "${INSTALL_SCRIPTS}/preinstall" \
           "${INSTALL_SCRIPTS}/postinstall" \
           "${UNINSTALL_SCRIPTS}/postinstall"

cat > "${RESOURCES_DIR}/welcome.html" <<EOF
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<style>
body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; font-size: 13px; line-height: 1.5; color: #1d1d1f; }
@media (prefers-color-scheme: dark) { body { color: #f5f5f7; } }
h2 { margin-top: 0; font-size: 16px; }
ul { padding-left: 18px; }
</style>
</head>
<body>
<h2>pathp ${VERSION} (${ARCH_LABEL})</h2>
<p>This installer includes two mutually exclusive actions on the next screen:</p>
<ul>
  <li><strong>Install pathp</strong>: Installs <code>/Applications/pathp.app</code>, clears quarantine, configures the <code>dnsgate</code> root daemon,${BYPER_WELCOME} and registers and enables the Finder extension.</li>
  <li><strong>Uninstall and Purge pathp</strong>: Cleanly deactivates running modules, disarms <code>byper</code> holds and owned lid-sleep state, unloads the <code>dnsgate</code> daemon and restores DNS, unregisters the Finder extension, clears saved privacy permissions (such as Screen Recording), and removes app files, preferences, and receipts.</li>
</ul>
</body>
</html>
EOF

/usr/bin/pkgbuild \
  --root "${STAGE_ROOT}" \
  --component-plist "${COMP_PLIST}" \
  --identifier "com.gefaass.pathp.pkg.install" \
  --version "${VERSION}" \
  --install-location "/" \
  --scripts "${INSTALL_SCRIPTS}" \
  "${INSTALL_PKG}" >/dev/null

/usr/bin/pkgbuild \
  --nopayload \
  --identifier "com.gefaass.pathp.pkg.uninstall" \
  --version "${VERSION}" \
  --scripts "${UNINSTALL_SCRIPTS}" \
  "${UNINSTALL_PKG}" >/dev/null

cat > "${DIST_XML}" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
  <title>pathp ${VERSION}</title>
  <welcome file="welcome.html" mime-type="text/html"/>
  <options customize="always" require-scripts="false" rootVolumeOnly="true"${HOST_ARCH_ATTR}/>
  <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
  <choices-outline>
    <line choice="choice.install"/>
    <line choice="choice.uninstall"/>
  </choices-outline>
  <choice
    id="choice.install"
    title="Install pathp"
    description="Installs pathp.app, dnsgate LaunchDaemon,${BYPER_DESC} and Finder extension."
    start_selected="true"
    selected="!choices['choice.uninstall'].selected"
    enabled="!choices['choice.uninstall'].selected">
    <pkg-ref id="com.gefaass.pathp.pkg.install"/>
  </choice>
  <choice
    id="choice.uninstall"
    title="Uninstall and Purge pathp"
    description="Select to deactivate running helpers and daemons, restore DNS and owned lid-sleep, clear saved privacy permissions, and purge pathp completely. Uncheck to return to Install pathp."
    start_selected="false">
    <pkg-ref id="com.gefaass.pathp.pkg.uninstall"/>
  </choice>
  <pkg-ref id="com.gefaass.pathp.pkg.install" version="${VERSION}">pathp-install.pkg</pkg-ref>
  <pkg-ref id="com.gefaass.pathp.pkg.uninstall" version="${VERSION}">pathp-uninstall.pkg</pkg-ref>
</installer-gui-script>
EOF

rm -f "${OUT_PKG}"
/usr/bin/productbuild \
  --distribution "${DIST_XML}" \
  --package-path "${WORK}" \
  --resources "${RESOURCES_DIR}" \
  "${OUT_PKG}" >/dev/null

echo "==> packaged ${OUT_PKG} (${ARCH_LABEL})"
