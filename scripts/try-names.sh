#!/bin/sh
# Tries the whole of Moorings on a Mac that is thrown away afterwards, such as GitHub's: builds
# the app, lets the Mac trust its certificates, and opens names the way a browser does.
#
# Not for a Mac of your own: nobody is there to type a password when Moorings asks for trust, so
# this gives the trust as an administrator, before it asks. That dialog is the one thing it
# doesn't try.
set -eu
cd "$(dirname "$0")/.."
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "Only for GitHub's machines: see the comment."; exit 1; }

scripts/make-app.sh
MOORINGS="$PWD/build/Moorings.app/Contents/Helpers/moorings"
SITE="$(mktemp -d)/a site"
mkdir -p "$SITE"
echo hello > "$SITE/index.html"
# Not Python's own server: that one looks up the Mac's name first, which takes half a minute there.
SERVE="python3 $(dirname "$SITE")/serve.py"
cat > "$(dirname "$SITE")/serve.py" <<'PYTHON'
import http.server, socketserver, sys
socketserver.TCPServer.allow_reuse_address = True
address = ("127.0.0.1", int(sys.argv[1]))
socketserver.TCPServer(address, http.server.SimpleHTTPRequestHandler).serve_forever()
PYTHON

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

FOLDER="$HOME/Library/Application Support/Moorings"
"$(dirname "$MOORINGS")/moorings-router" authority "$FOLDER"
sudo security add-trusted-cert -d -r trustRoot -p ssl -k /Library/Keychains/System.keychain "$FOLDER/authority.pem"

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

"$MOORINGS" add site 5998 --in "$SITE" --run "$SERVE 5998"
expect "not started yet" "502" "$(status https://site.localhost/)"
"$MOORINGS" start site
expect "started, and up when the command is back" "200" "$(status https://site.localhost/)"
"$MOORINGS" restart site
expect "started again" "200" "$(status https://site.localhost/)"
"$MOORINGS" stop site
expect "stopped" "502" "$(status https://site.localhost/)"

"$MOORINGS" add broken 5997 --in "$SITE" --run "echo no luck; exit 3"
CODE=0; "$MOORINGS" start broken 2> "$RUNNER_TEMP/broken.txt" || CODE=$?
expect "a tool that fails is an error" "1" "$CODE"
expect "and its log says why" "no luck" "$(tail -1 "$RUNNER_TEMP/broken.txt")"
"$MOORINGS" add lost 5996 --in "$SITE" --run "$SERVE 5995"
"$MOORINGS" start lost --wait 5 2> "$RUNNER_TEMP/lost.txt" || true
expect "on another port than it said" "It listens on 5995 instead" "$(grep -o 'It listens on 5995 instead' "$RUNNER_TEMP/lost.txt")"
"$MOORINGS" stop lost
"$MOORINGS" add taken 5999 --in "$SITE" --run "$SERVE 5999"
CODE=0; "$MOORINGS" start taken || CODE=$?
expect "a port that is taken is an error" "1" "$CODE"
CODE=0; "$MOORINGS" ad web 5999 || CODE=$?
expect "a typing mistake is another one" "2" "$CODE"
expect "the list for a program" "https://web.localhost" \
  "$("$MOORINGS" list --json | python3 -c 'import json,sys; print([t["url"] for t in json.load(sys.stdin)["tools"] if t["name"] == "web"][0])')"

"$MOORINGS" path on || true # without a folder for it in the PATH it says so
link() { ls -d ~/.local/bin/moorings /usr/local/bin/moorings /opt/homebrew/bin/moorings 2> /dev/null | head -1; }
"$MOORINGS" skill on
expect "the command, through its link" "running" "$("$(link)" list --json | grep -o '"router" : "running"' | cut -d'"' -f4)"
expect "the skill" "name: moorings" "$(sed -n 2p ~/.agents/skills/moorings/SKILL.md)"
"$MOORINGS" remove site
expect "removed" "404" "$(status https://site.localhost/)"

"$MOORINGS" uninstall
expect "nothing listens any more" "000" "$(status https://web.localhost/)"
expect "no key is left" "0" "$(ls "$FOLDER" | grep -c pem || true)"
expect "and no link" "" "$(link)$(ls -d ~/.agents/skills/moorings 2> /dev/null || true)"
