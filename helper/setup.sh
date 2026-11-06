#!/bin/bash
# Installs Linguine's root helper and its login item. Shared by install.sh and by the app
# itself on first launch, which runs it through the macOS password prompt.
# Usage (as root): setup.sh <user name> <user uid> <user home> <app path> [--no-launch]
set -e
[ "$EUID" -eq 0 ] || { echo "Run this as root."; exit 1; }
USER_NAME="$1"; USER_UID="$2"; USER_HOME="$3"; APP="$4"; NO_LAUNCH="$5"
[ -n "$USER_NAME" ] && [ -n "$USER_UID" ] && [ -n "$USER_HOME" ] && [ -n "$APP" ] || { echo "Missing arguments."; exit 1; }
SRC="$(cd "$(dirname "$0")" && pwd)"

# 2. the root helper, which is the only part that needs a password
install -d -m 755 /usr/local/libexec
install -m 755 "$SRC/linguined" /usr/local/libexec/linguined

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

# The app passes --no-launch: it is already running, and booting the agent out would quit it.
if [ "$NO_LAUNCH" != "--no-launch" ]; then
  sudo -u "$USER_NAME" launchctl bootout "gui/$USER_UID/com.linguine.app" 2>/dev/null || true
  sudo -u "$USER_NAME" launchctl bootstrap "gui/$USER_UID" "$AGENT"
fi

