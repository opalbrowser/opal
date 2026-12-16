#!/bin/bash
# An older Opal updating itself to a newer one through Sparkle, on this Mac
# alone (docs/updates.md). Two ad hoc copies of the dev build, stamped older
# and newer, with a bundle id of their own (so Sparkle's settings never land
# in a real Opal's) and a throwaway EdDSA key made here, in a file: never
# the login Keychain. The appcast is written as scripts/opal/release.sh
# writes it, deltas and all, and served on 127.0.0.1. The older copy, opened
# in a test world of its own, finds the newer one, downloads it, checks its
# signature and has it ready; then it is quit, and Sparkle puts the newer
# one in its place. This opens the copy again, in the same world, and asks
# it what it is now.
#
# --restart presses Restart instead, and Sparkle installs the newer one and
# opens it again by itself, without this run's OPAL_PROBE. So the copies
# live in a build folder (.build/sparkle-loopback), where any Opal is a test
# run (Store.testing): the reopened one comes up in the shared test world,
# "Opal (test)", never in the owner's folder, which this checks, and only
# while nothing else has that world open.
#
#   scripts/opal/sparkle-loopback.sh [--restart] [DIR]
#
# DIR keeps the copies, the feed, the server's log and pictures of
# Settings › General at ready and after (a new temporary folder if not
# given). Needs the ad hoc dev build first:
#   OPAL_APP_DIR=build/dev OPAL_SIGN_IDENTITY=- ./build.sh
set -euo pipefail
cd "$(dirname "$0")/../.."

RESTART=0
[ "${1:-}" = "--restart" ] && { RESTART=1; shift; }
SOURCE="${OPAL_APP_DIR:-build/dev}/Opal.app"
if [ "$RESTART" = 1 ]; then W="${1:-.build/sparkle-loopback}"; else W="${1:-$(mktemp -d)}"; fi
mkdir -p "$W"
W="$(cd "$W" && pwd -P)"
TEST_LOCK="$HOME/Library/Application Support/Opal (test)/opal.lock"
if [ "$RESTART" = 1 ]; then
  case "$W" in */.build/*) ;; *) echo "--restart needs DIR in a build folder (.build/…): the reopened copy must be a test run" >&2; exit 1 ;; esac
  if [ -e "$TEST_LOCK" ] && [ -n "$(lsof -t "$TEST_LOCK" 2>/dev/null)" ]; then
    echo "the shared test world is open (Opal (test)): --restart would reopen into it" >&2; exit 1
  fi
fi
ID=app.opal.browser.sparkleloop
OLD=0.7.1 OLD_BUILD=202612080001
NEW=0.7.99 NEW_BUILD=202612090001

[ -d "$SOURCE" ] || { echo "no $SOURCE: OPAL_APP_DIR=build/dev OPAL_SIGN_IDENTITY=- ./build.sh" >&2; exit 1; }
case "$(codesign -dv "$SOURCE" 2>&1)" in *Signature=adhoc*) ;; *) echo "$SOURCE isn't signed ad hoc" >&2; exit 1 ;; esac
[ -d "$SOURCE/Contents/Frameworks/Sparkle.framework" ] || { echo "$SOURCE has no Sparkle" >&2; exit 1; }
BIN=.build/artifacts/sparkle/Sparkle/bin
[ -x "$BIN/generate_appcast" ] || swift package resolve >/dev/null

# The throwaway key: Ed25519, its 32-byte seed in a file only this run reads,
# the form generate_appcast --ed-key-file takes.
KEY="$W/sparkle-throwaway.key"
cat > "$W/keygen.swift" <<'SWIFT'
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
let file = URL(fileURLWithPath: CommandLine.arguments[1])
FileManager.default.createFile(atPath: file.path, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
                               attributes: [.posixPermissions: 0o600])
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
PUBLIC="$(xcrun swift "$W/keygen.swift" "$KEY")"
echo "throwaway key: $KEY (public $PUBLIC)"

PORT="${OPAL_LOOPBACK_PORT:-$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')}"
FEED="http://127.0.0.1:$PORT/appcast.xml"

# Each copy: this run's bundle id, version and build, the loopback feed and
# the throwaway key, as build.sh writes a Developer ID build's; signed again.
stamp() { # stamp APP VERSION BUILD
  local plist="$1/Contents/Info.plist" entry
  for entry in "CFBundleIdentifier string $ID" "CFBundleShortVersionString string $2" "CFBundleVersion string $3" \
               "SUFeedURL string $FEED" "SUPublicEDKey string $PUBLIC" "SUEnableAutomaticChecks bool true" \
               "SUAutomaticallyUpdate bool true" "SUScheduledCheckInterval integer 3600"; do
    /usr/libexec/PlistBuddy -c "Delete :${entry%% *}" "$plist" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :$entry" "$plist"
  done
  codesign --force --deep --sign - "$1"
  codesign --verify --deep --strict "$1"
}
rm -rf "$W/old" "$W/new" "$W/feed"
mkdir -p "$W/old" "$W/new" "$W/feed" "$W/shots"
ditto "$SOURCE" "$W/old/Opal.app"
stamp "$W/old/Opal.app" "$OLD" "$OLD_BUILD"
ditto "$SOURCE" "$W/new/Opal.app"
echo "the newer copy, from the loopback feed" > "$W/new/Opal.app/Contents/Resources/sparkle-loopback.txt"
stamp "$W/new/Opal.app" "$NEW" "$NEW_BUILD"

# The appcast, as release.sh writes it: over both zips, so the older one is
# a delta's base. generate_appcast keeps what it unpacks in a cache of its
# own, a few hundred MB a run; what this run adds goes again at the end.
CACHE="$HOME/Library/Caches/Sparkle_generate_appcast"
CACHED="$(ls "$CACHE" 2>/dev/null || true)"
ditto -c -k --keepParent "$W/old/Opal.app" "$W/feed/Opal-$OLD.zip"
ditto -c -k --keepParent "$W/new/Opal.app" "$W/feed/Opal-$NEW.zip"
"$BIN/generate_appcast" --ed-key-file "$KEY" --maximum-versions 1 --maximum-deltas 3 \
  --download-url-prefix "http://127.0.0.1:$PORT/" \
  --full-release-notes-url "http://127.0.0.1:$PORT/notes" --link "http://127.0.0.1:$PORT/" \
  "$W/feed"
grep -q "<sparkle:version>$NEW_BUILD</sparkle:version>" "$W/feed/appcast.xml"
grep -q 'sparkle:edSignature=' "$W/feed/appcast.xml"

python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$W/feed" > "$W/http.log" 2>&1 &
SERVER=$!
WORLD="sparkleloop-$(uuidgen | tr 'A-Z' 'a-z' | cut -c1-8)"
SUITE="app.opal.browser.test.$WORLD"
PID=""
# The world, its settings and Sparkle's own, gone again however the run ends.
forget() {
  defaults delete "$SUITE" 2>/dev/null || true
  defaults delete "$ID" 2>/dev/null || true
  rm -rf "$HOME/Library/Application Support/Opal ($WORLD)" "$HOME/Library/Caches/$ID" "$HOME/Library/WebKit/$ID" \
    "$HOME/Library/HTTPStorages/$ID"
  local entry
  for entry in $(ls "$CACHE" 2>/dev/null || true); do
    case $'\n'"$CACHED"$'\n' in *$'\n'"$entry"$'\n'*) ;; *) rm -rf "${CACHE:?}/$entry" ;; esac
  done
}
finish() {
  [ -n "$PID" ] && kill "$PID" 2>/dev/null || true
  kill "$SERVER" 2>/dev/null || true
  forget
}
trap finish EXIT
# Sparkle's own settings for this bundle id start empty: a last look kept by
# an earlier run would put this one's off for an hour.
defaults delete "$ID" 2>/dev/null || true
defaults write "$SUITE" welcomed -bool true
defaults write "$SUITE" bench -bool true
defaults write "$SUITE" quit.warn -bool false
echo "world: $WORLD, feed: $FEED"

state() { ./bench --world "$WORLD" ui update software-state 2>/dev/null || true; }
opened() { # opened APP: its pid, once bench answers
  local pid="" tries=0
  open -n --env OPAL_PROBE="$WORLD" "$1"
  while [ -z "$pid" ] && [ "$tries" -lt 60 ]; do
    pid="$(pgrep -f "^$1/Contents/MacOS/opal" | head -1 || true)"
    sleep 0.5; tries=$((tries + 1))
  done
  [ -n "$pid" ] || { echo "$1 didn't open" >&2; exit 1; }
  tries=0
  until state | grep -q '"phase"'; do
    sleep 1; tries=$((tries + 1))
    [ "$tries" -lt 60 ] || { echo "bench never answered" >&2; exit 1; }
  done
  echo "$pid"
}

shot() { # shot PATH: Settings › General as it is
  ./bench --world "$WORLD" ui page general >/dev/null
  ./bench --world "$WORLD" ui settings on >/dev/null
  sleep 1.5
  ./bench --world "$WORLD" winshot settings "$1" >/dev/null || echo "no picture of Settings" >&2
  ./bench --world "$WORLD" ui settings off >/dev/null || true
}

PID="$(opened "$W/old/Opal.app")"
echo "older copy open: pid $PID, $(state)"
# Sparkle's first look is at launch: no look before, automatic checks on.
tries=0
until state | grep -q 'ready('; do
  sleep 2; tries=$((tries + 1))
  [ "$tries" -lt 90 ] || { echo "never ready: $(state)" >&2; cat "$W/http.log" >&2; exit 1; }
done
echo "ready: $(state)"
shot "$W/shots/ready.png"

if [ "$RESTART" = 1 ]; then
  echo "Restart"
  ./bench --world "$WORLD" ui update software-restart >/dev/null 2>&1 || true
else
  echo "quit"
  osascript -e "tell application id \"$ID\" to quit" >/dev/null
fi
tries=0
while kill -0 "$PID" 2>/dev/null; do
  sleep 1; tries=$((tries + 1))
  [ "$tries" -lt 60 ] || { echo "pid $PID didn't quit" >&2; exit 1; }
done
PID=""
# Sparkle's installer puts the newer copy in place once the older has gone.
tries=0
until [ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$W/old/Opal.app/Contents/Info.plist" 2>/dev/null)" = "$NEW_BUILD" ]; do
  sleep 1; tries=$((tries + 1))
  [ "$tries" -lt 90 ] || { echo "not installed: still $(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$W/old/Opal.app/Contents/Info.plist")" >&2; exit 1; }
done
[ -f "$W/old/Opal.app/Contents/Resources/sparkle-loopback.txt" ]
codesign --verify --deep --strict "$W/old/Opal.app"
echo "installed in place: $W/old/Opal.app is $NEW ($NEW_BUILD)"

if [ "$RESTART" = 1 ]; then
  # Sparkle opens it again by itself; in the build folder it is a test run.
  tries=0 again=""
  until [ -n "$again" ]; do
    again="$(pgrep -f "^$W/old/Opal.app/Contents/MacOS/opal" | head -1 || true)"
    sleep 1; tries=$((tries + 1))
    [ "$tries" -lt 60 ] || { echo "Sparkle didn't open it again" >&2; exit 1; }
  done
  PID="$again"
  sleep 4
  folders="$(lsof -p "$again" -Fn 2>/dev/null | sed -n 's|^n\(.*/Application Support/Opal[^/]*\)/.*|\1|p' | sort -u)"
  echo "Sparkle opened it again: pid $again, using: ${folders:-nothing yet}"
  if printf '%s\n' "$folders" | grep -qx "$HOME/Library/Application Support/Opal"; then
    echo "it opened the owner's folder" >&2; exit 1
  fi
  printf '%s\n' "$folders" | grep -qx "$HOME/Library/Application Support/Opal (test)" \
    || { echo "it isn't in the test world" >&2; exit 1; }
  osascript -e "tell application id \"$ID\" to quit" >/dev/null || true
  tries=0
  while kill -0 "$again" 2>/dev/null; do
    sleep 1; tries=$((tries + 1))
    [ "$tries" -lt 30 ] || { echo "pid $again didn't quit" >&2; exit 1; }
  done
  PID=""
fi

PID="$(opened "$W/old/Opal.app")"
after="$(state)"
echo "opened again: $after"
shot "$W/shots/after.png"
printf '%s' "$after" | grep -q "\"version\" *: *\"$NEW\"" || { echo "the copy says it isn't $NEW" >&2; exit 1; }
osascript -e "tell application id \"$ID\" to quit" >/dev/null || true
tries=0
while kill -0 "$PID" 2>/dev/null && [ "$tries" -lt 30 ]; do sleep 1; tries=$((tries + 1)); done
PID=""

echo "what the feed served:"
grep -o '"GET [^"]*"' "$W/http.log" | sort | uniq -c
echo "updated itself: $OLD ($OLD_BUILD) to $NEW ($NEW_BUILD), in $W"
