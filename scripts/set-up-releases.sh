#!/bin/zsh
# Once, by the owner of the repository: gives GitHub what it needs to release Moorings.
# Run it in a terminal of your own. It hands everything to GitHub's secret store; nothing secret
# is printed or left on disk.
#
#   1. The key that updates are signed with. It is made here and also kept in your keychain,
#      as "Private key for signing Sparkle updates" (account dev.mrck.moorings). Installed apps
#      accept updates signed with this key only, so losing it means a new install for everyone.
#   2. The Developer ID certificate, from your keychain. macOS asks whether it may.
#   3. Your Apple ID with an app-specific password, for notarization. You make that password at
#      account.apple.com → Sign-In and Security → App-Specific Passwords, and type it here.
set -euo pipefail
cd "$(dirname "$0")/.."

ACCOUNT="dev.mrck.moorings"
TEAM_ID="BBDY3ZEHGH"
TOOLS=".build/artifacts/sparkle/Sparkle/bin"
[ -x "$TOOLS/generate_keys" ] || swift package resolve --disable-keychain

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
give() { gh secret set "$1" --env release; }   # reads the value from standard input

echo "1. The key for signing updates"
"$TOOLS/generate_keys" --account "$ACCOUNT" > /dev/null     # makes one only when there is none
"$TOOLS/generate_keys" --account "$ACCOUNT" -p > scripts/update-key.pub
"$TOOLS/generate_keys" --account "$ACCOUNT" -x "$WORK/key" > /dev/null
give SPARKLE_PRIVATE_KEY < "$WORK/key"
rm "$WORK/key"

echo
echo "2. The Developer ID certificate"
# Built first, so that the dialog names it and not "swift-frontend".
swiftc -o "$WORK/moorings-release-setup" scripts/export-certificate.swift
echo "   macOS asks whether moorings-release-setup may export a key: type your Mac's password, press Allow."
P12="$WORK/certificate.p12"
P12_PASSWORD="$(openssl rand -hex 24)"
"$WORK/moorings-release-setup" "$TEAM_ID" "$P12" <<< "$P12_PASSWORD"
# Taken in by a keychain that is thrown away, as GitHub will, to see that it can be used there.
security create-keychain -p check "$WORK/check.keychain-db"
security import "$P12" -P "$P12_PASSWORD" -f pkcs12 -k "$WORK/check.keychain-db" > /dev/null
IDENTITIES="$(security find-identity -p codesigning "$WORK/check.keychain-db")"
security delete-keychain "$WORK/check.keychain-db"
[[ "$IDENTITIES" == *"Developer ID Application"*"$TEAM_ID"* ]] || {
  echo "   The certificate came out without its key."; exit 1; }
base64 < "$P12" | give APPLE_CERTIFICATE
printf '%s' "$P12_PASSWORD" | give APPLE_CERTIFICATE_PASSWORD
rm "$P12"

echo
echo "3. Notarization"
read -r "APPLE_ID?   Your Apple ID: "
read -rs "APPLE_PASSWORD?   The app-specific password: "; echo
xcrun notarytool history --apple-id "$APPLE_ID" --team-id "$TEAM_ID" --password "$APPLE_PASSWORD" > /dev/null || {
  echo "   Apple doesn't accept these. Is it an app-specific password?"; exit 1; }
printf '%s' "$APPLE_ID" | give APPLE_ID
printf '%s' "$APPLE_PASSWORD" | give APPLE_APP_SPECIFIC_PASSWORD

echo
echo "Done."
echo "Commit scripts/update-key.pub and push: that push is the first release."
