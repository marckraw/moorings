#!/bin/sh
# Builds Moorings.app into build/.
#
#   scripts/make-app.sh              signed for this Mac only; it doesn't update itself
#   scripts/make-app.sh --install    the same, put into ~/Applications and opened
#
# A release sets these (.github/workflows/release.yml):
#   VERSION         1.2.3
#   SIGN_IDENTITY   the Developer ID to sign with
#   FEED_URL        where the app looks for a newer release
#   UPDATE_KEY      the public half of the key releases are signed with
set -eu
cd "$(dirname "$0")/.."

BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 0)"
VERSION="${VERSION:-$(cat VERSION).$BUILD}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP="build/Moorings.app"

# Without the keychain: everything downloaded is public, and asking brings up a dialog.
swift build -c release --disable-keychain
mkdir -p build
(cd router && CGO_ENABLED=1 GOARCH=arm64 \
  CGO_CFLAGS=-mmacosx-version-min=15.0 CGO_LDFLAGS=-mmacosx-version-min=15.0 \
  go build -trimpath -buildvcs=false -ldflags "-s -w" -o ../build/moorings-router .)
PRODUCTS="$(swift build -c release --disable-keychain --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
cp -R images/AppIcon.icns skills "$APP/Contents/Resources/"
cp "$PRODUCTS/MooringsApp" "$APP/Contents/MacOS/"
# The command line lives beside the router, not beside the app: to macOS, "moorings" and
# "Moorings" are the same file name.
cp "$PRODUCTS/moorings" build/moorings-router "$APP/Contents/Helpers/"
cp -R "$PRODUCTS/Sparkle.framework" "$APP/Contents/Frameworks/"
# Only sandboxed apps need these.
rm -rf "$APP/Contents/Frameworks/Sparkle.framework/XPCServices" \
  "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/MooringsApp" 2>/dev/null

PLIST="$APP/Contents/Info.plist"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.mrck.moorings</string>
  <key>CFBundleName</key><string>Moorings</string>
  <key>CFBundleExecutable</key><string>MooringsApp</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <!-- A menu-bar app: no icon in the Dock. -->
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
if [ -n "${FEED_URL:-}" ]; then
  # Looks every four hours, downloads by itself, and never sends anything about the Mac.
  plutil -insert SUFeedURL -string "$FEED_URL" "$PLIST"
  plutil -insert SUPublicEDKey -string "$UPDATE_KEY" "$PLIST"
  plutil -insert SUEnableAutomaticChecks -bool true "$PLIST"
  plutil -insert SUAutomaticallyUpdate -bool true "$PLIST"
  plutil -insert SUScheduledCheckInterval -integer 14400 "$PLIST"
  plutil -insert SUEnableSystemProfiling -bool false "$PLIST"
fi

# From the inside out: a signature covers what it contains. Notarization wants the hardened
# runtime and a time stamp, which a signature for this Mac only can't have.
sign() {
  if [ "$SIGN_IDENTITY" = "-" ]; then
    codesign --force --sign - "$@" 2>/dev/null
  else
    codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" "$@"
  fi
}
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
sign "$APP/Contents/Helpers/moorings" "$APP/Contents/Helpers/moorings-router"
sign "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP $VERSION"

if [ "${1:-}" = "--install" ]; then
  osascript -e 'tell application id "dev.mrck.moorings" to quit' >/dev/null 2>&1 || true
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/Moorings.app"
  cp -R "$APP" "$HOME/Applications/"
  open "$HOME/Applications/Moorings.app"
  echo "Installed to ~/Applications and opened: look for the sailboat in the menu bar."
fi
