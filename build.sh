#!/bin/bash
# Builds Linguine.app into ./dist. No Xcode project needed.
# The root helper (helper/linguined) ships inside the app; the app installs it on first
# launch through the macOS password prompt (helper/setup.sh), and install.sh still can.
set -e
cd "$(dirname "$0")"

APP="dist/Linguine.app"
VERSION="1.8.11"
BUILD="19"
echo "==> compiling"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# -wmo lets the optimiser see all files at once; strip drops local symbols.
# Together they roughly halve the binary.
swiftc -parse-as-library -O -wmo \
    -target arm64-apple-macos13.0 \
    -framework SwiftUI -framework AppKit -framework IOKit \
    app/Sources/*.swift \
    -o "$APP/Contents/MacOS/Linguine"
strip -x "$APP/Contents/MacOS/Linguine"

# Notification helper. Its own bundle and identifier, so macOS keeps a
# separate notification record for it; see app/Sources/Notifier.swift.
HELPER="$APP/Contents/Helpers/LinguineNotifier.app"
mkdir -p "$HELPER/Contents/MacOS" "$HELPER/Contents/Resources"
swiftc -O -target arm64-apple-macos13.0 -framework AppKit \
    app/NotifierHelper/main.swift \
    -o "$HELPER/Contents/MacOS/LinguineNotifier"
strip -x "$HELPER/Contents/MacOS/LinguineNotifier"
cp icon/Linguine.icns "$HELPER/Contents/Resources/Linguine.icns"
cat > "$HELPER/Contents/Info.plist" <<HPLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Linguine</string>
    <key>CFBundleDisplayName</key><string>Linguine</string>
    <key>CFBundleExecutable</key><string>LinguineNotifier</string>
    <key>CFBundleIdentifier</key><string>com.linguine.app.notifier</string>
    <key>CFBundleIconFile</key><string>Linguine</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD}</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
HPLIST

echo "==> resources"
cp icon/Linguine.icns "$APP/Contents/Resources/Linguine.icns"
# Template image for the menu bar; App.swift scales it to 19pt and tints it.
cp icon/bar_54.png "$APP/Contents/Resources/MenuBarIcon.png"
cp helper/linguined helper/setup.sh "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Linguine</string>
    <key>CFBundleDisplayName</key><string>Linguine</string>
    <key>CFBundleExecutable</key><string>Linguine</string>
    <key>CFBundleIdentifier</key><string>com.linguine.app</string>
    <key>CFBundleIconFile</key><string>Linguine</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD}</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <!-- Menu bar only: no Dock icon. -->
    <key>LSUIElement</key><true/>
    <!-- Lets Shortcuts drive the app through linguine:// URLs (see App.swift). -->
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key><string>com.linguine.app</string>
            <key>CFBundleURLSchemes</key><array><string>linguine</string></array>
        </dict>
    </array>
    <key>NSHumanReadableCopyright</key><string>Personal build</string>
</dict>
</plist>
PLIST

echo "==> signing"
codesign --force --deep --sign - "$APP"

echo "==> done: $APP"
