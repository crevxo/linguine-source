#!/bin/bash
# Linguine installer. Run once with sudo:  sudo ./install.sh
set -e
[ "$EUID" -eq 0 ] || { echo "Run this with sudo."; exit 1; }
USER_NAME="${SUDO_USER:-$USER}"
USER_UID="${SUDO_UID:-$(id -u "$USER_NAME")}"
USER_HOME="$(dscl . -read /Users/"$USER_NAME" NFSHomeDirectory | awk '{print $2}')"
SRC="$(cd "$(dirname "$0")" && pwd)"

echo "Installing Linguine for $USER_NAME"

# 1. the app
if [ -d "$SRC/Linguine.app" ]; then
  APP=/Applications/Linguine.app
  WORK=$(/usr/bin/mktemp -d /Applications/.linguine-install.XXXXXX)
  STAGED="$WORK/Linguine.app"
  BACKUP="$WORK/Previous.app"

  verify_app() {
    PLIST="$1/Contents/Info.plist"
    [ -f "$PLIST" ] || return 1
    EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$PLIST" 2>/dev/null)
    [ -n "$EXECUTABLE" ] || return 1
    [ -x "$1/Contents/MacOS/$EXECUTABLE" ] || return 1
    /usr/bin/codesign --verify --deep --strict "$1" >/dev/null 2>&1
  }

  rollback_install() {
    trap - ERR INT TERM
    if [ -d "$BACKUP" ]; then
      if [ -e "$APP" ] && ! /bin/mv "$APP" "$WORK/Failed.app"; then
        echo "Install failed. Previous app preserved at $BACKUP" >&2
        exit 1
      fi
      if /bin/mv "$BACKUP" "$APP"; then
        /bin/rm -rf "$WORK"
      else
        echo "Install failed. Previous app preserved at $BACKUP" >&2
      fi
    else
      /bin/rm -rf "$WORK"
    fi
    exit 1
  }
  trap rollback_install ERR INT TERM

  /usr/bin/ditto "$SRC/Linguine.app" "$STAGED"
  verify_app "$STAGED"
  chown -R "$USER_NAME" "$STAGED"
  if [ -d "$APP" ]; then /bin/mv "$APP" "$BACKUP"; fi
  /bin/mv "$STAGED" "$APP"
  verify_app "$APP"

  trap - ERR INT TERM
  /bin/rm -rf "$WORK"
else
  APP="$USER_HOME/Applications/Linguine.app"
  [ -d "$APP" ] || { echo "Can't find Linguine.app next to this script."; exit 1; }
  echo "  using existing $APP"
fi

# 2. the root helper, which is the only part that needs a password
install -d -m 755 /usr/local/libexec
install -m 755 "$SRC/helper/linguined" /usr/local/libexec/linguined

cat > /Library/LaunchDaemons/com.linguine.daemon.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.linguine.daemon</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/local/libexec/linguined</string>
    <string>${USER_UID}</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardErrorPath</key><string>/var/log/linguine.log</string>
</dict>
</plist>
PLIST
chown root:wheel /Library/LaunchDaemons/com.linguine.daemon.plist
chmod 644 /Library/LaunchDaemons/com.linguine.daemon.plist
launchctl bootout system/com.linguine.daemon 2>/dev/null || true
launchctl bootstrap system /Library/LaunchDaemons/com.linguine.daemon.plist

# 3. start at login
AGENT="$USER_HOME/Library/LaunchAgents/com.linguine.app.plist"
install -d -m 755 -o "$USER_NAME" "$USER_HOME/Library/LaunchAgents"
cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.linguine.app</string>
  <key>ProgramArguments</key><array><string>${APP}/Contents/MacOS/Linguine</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><false/>
</dict>
</plist>
PLIST
chown "$USER_NAME" "$AGENT"

# 4. teach macOS about the linguine:// links Shortcuts uses
sudo -u "$USER_NAME" /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" || true

sudo -u "$USER_NAME" launchctl bootout "gui/$USER_UID/com.linguine.app" 2>/dev/null || true
sudo -u "$USER_NAME" launchctl bootstrap "gui/$USER_UID" "$AGENT"

sleep 2
echo
echo "Done. Linguine is in your menu bar and starts at login."
[ -S /var/run/linguine.sock ] && echo "Helper is running." || echo "WARNING: helper socket missing — check /var/log/linguine.log"
