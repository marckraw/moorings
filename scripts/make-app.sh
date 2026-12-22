#!/bin/sh
# Builds Moorings.app into build/. With --install it also goes to ~/Applications and is opened.
set -e
cd "$(dirname "$0")/.."

swift build -c release
PRODUCTS="$(swift build -c release --show-bin-path)"
APP="build/Moorings.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers"
cp "$PRODUCTS/MooringsApp" "$APP/Contents/MacOS/"
# The command line lives beside the router, not beside the app: to macOS, "moorings" and
# "Moorings" are the same file name.
cp "$PRODUCTS/moorings" "$PRODUCTS/moorings-router" "$APP/Contents/Helpers/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.mrck.moorings</string>
  <key>CFBundleName</key><string>Moorings</string>
  <key>CFBundleExecutable</key><string>MooringsApp</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <!-- A menu-bar app: no icon in the Dock. -->
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
# Signed for this Mac only. A copy for others needs a Developer ID and notarization.
codesign --force --deep --sign - "$APP"
echo "Built $APP"

if [ "$1" = "--install" ]; then
  osascript -e 'tell application id "dev.mrck.moorings" to quit' >/dev/null 2>&1 || true
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/Moorings.app"
  cp -R "$APP" "$HOME/Applications/"
  open "$HOME/Applications/Moorings.app"
  echo "Installed to ~/Applications and opened: look for the sailboat in the menu bar."
fi
