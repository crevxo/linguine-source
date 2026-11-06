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

# 2-4. the root helper, login item and linguine:// links
"$SRC/helper/setup.sh" "$USER_NAME" "$USER_UID" "$USER_HOME" "$APP"

sleep 2
echo
echo "Done. Linguine is in your menu bar and starts at login."
[ -S /var/run/linguine.sock ] && echo "Helper is running." || echo "WARNING: helper socket missing — check /var/log/linguine.log"
