#!/bin/sh
# Writes the feed the app reads to find a newer release.
#   scripts/make-feed.sh <Moorings.zip> <its address> <notes file> < the private key
# The version is read from the zip itself, so the feed can't promise another one.
set -eu
ZIP="$1" ADDRESS="$2" NOTES="$3"
TOOLS="$(cd "$(dirname "$0")/.." && pwd)/.build/artifacts/sparkle/Sparkle/bin"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
unzip -qp "$ZIP" 'Moorings.app/Contents/Info.plist' > "$WORK/Info.plist"
read_plist() { plutil -extract "$1" raw "$WORK/Info.plist"; }
# Answers: sparkle:edSignature="…" length="…"
SIGNATURE="$("$TOOLS/sign_update" --ed-key-file - "$ZIP")"

cat <<FEED
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Moorings</title>
    <item>
      <title>$(read_plist CFBundleShortVersionString)</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$(read_plist CFBundleVersion)</sparkle:version>
      <sparkle:shortVersionString>$(read_plist CFBundleShortVersionString)</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$(read_plist LSMinimumSystemVersion)</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <description sparkle:format="plain-text">$(sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' "$NOTES")</description>
      <enclosure url="$ADDRESS" type="application/octet-stream" $SIGNATURE />
    </item>
  </channel>
</rss>
FEED
