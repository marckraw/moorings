#!/bin/sh
# Tries the whole of Moorings on a Mac that is thrown away afterwards, such as GitHub's: builds
# the app, lets the Mac trust its certificates, and opens names the way a browser does.
#
# Not for a Mac of your own: it switches off the question for your password that comes with a
# change of trust, so that nobody has to be there.
set -eu
cd "$(dirname "$0")/.."
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "Only for GitHub's machines: see the comment."; exit 1; }

scripts/make-app.sh
MOORINGS="$PWD/build/Moorings.app/Contents/Helpers/moorings"
SITE="$(mktemp -d)/a site"
mkdir -p "$SITE"
echo hello > "$SITE/index.html"
SERVE="python3 -m http.server --bind 127.0.0.1"

expect() { # what, wanted, got
  [ "$2" = "$3" ] || { echo "✘ $1: wanted “$2”, got “$3”"; tail -20 ~/Library/Logs/Moorings.log ~/Library/Logs/Moorings/*.log || true; exit 1; }
  echo "✔ $1"
}
page() { curl -s -m 5 "$1" || true; }
status() { curl -s -m 5 -o /dev/null -w '%{http_code}' "$1" || true; }
until_status() { # address, wanted
  for _ in $(seq 60); do [ "$(status "$1")" = "$2" ] && break; sleep 0.5; done
  status "$1"
}

sudo security authorizationdb write com.apple.trust-settings.user allow 2> /dev/null
# A dialog nobody can answer would wait for ever: say what the screen shows, and stop.
perl -e 'alarm 60; exec @ARGV' "$MOORINGS" install || {
  echo "✘ installing ended with $?"
  screencapture -x "$RUNNER_TEMP/screen.png" || true
  tail -20 ~/Library/Logs/Moorings.log || true
  launchctl print "gui/$(id -u)/dev.mrck.moorings.router" | head -40 || true
  exit 1
}

(cd "$SITE" && exec $SERVE 5999) > /dev/null 2>&1 &
sleep 1
expect "found while it runs" "a-site  5999" "$("$MOORINGS" found | grep -o '^a-site  5999')"
"$MOORINGS" add web 5999
expect "a name, with a certificate this Mac trusts" "hello" "$(page https://web.localhost/)"
expect "http leads to https" "307" "$(status http://web.localhost/)"
expect "a name nobody registered" "404" "$(status https://other.localhost/)"

"$MOORINGS" add site 5998 "$SITE" "$SERVE 5998"
expect "not started yet" "502" "$(status https://site.localhost/)"
"$MOORINGS" start site
expect "started" "200" "$(until_status https://site.localhost/ 200)"
"$MOORINGS" stop site
expect "stopped" "502" "$(until_status https://site.localhost/ 502)"
"$MOORINGS" remove site
expect "removed" "404" "$(status https://site.localhost/)"

"$MOORINGS" uninstall
expect "nothing listens any more" "000" "$(status https://web.localhost/)"
expect "no trust is left" "0" "$(security dump-trust-settings 2> /dev/null | grep -c Moorings || true)"
expect "no key is left" "0" "$(ls ~/Library/Application\ Support/Moorings | grep -c pem || true)"
