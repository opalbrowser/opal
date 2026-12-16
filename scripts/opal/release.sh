#!/bin/bash
# Opal's release, as the owner ships it: the signed build, notarized by
# Apple, Apple's ticket stapled to the app (so it opens without asking, even
# offline), in a disk image people drag Opal out of onto Applications. The
# disk image is signed, notarized and stapled too.
#
#   scripts/opal/release.sh             build signed, notarize, staple, pack:
#                                       build/release/Opal-<version>.dmg
#   scripts/opal/release.sh --publish   … then the GitHub release, from
#                                       build/release/notes-<version>.md,
#                                       with Sparkle's appcast.xml and any
#                                       deltas, then the update bridge and
#                                       the site's release notes
#                                       (scripts/opal/site-notes.sh).
#                                       Run it only when the owner says.
#
# What's new is read on opalbrowser.com/release-notes: the appcast's link
# for a release goes to its entry there, so website/src/lib/releases.ts has
# to name the version before anything is built.
#
# The disk image's window: scripts/opal/dmg.py lays it out with dmgbuild
# (installed into .build the first time, which needs Python 3.10 or later
# and a network), over the background scripts/opal/dmg-background.html draws,
# rendered by scripts/opal/dmg-background.swift.
#
# Sparkle's appcast (SoftwareUpdate.swift, docs/updates.md) is written over
# every release kept in build/release (disk images, and the zips releases
# shipped up to 0.9.0): keep them there, and generate_appcast makes deltas
# to this one from the last three. Copies read it from
# releases/latest/download/appcast.xml, so it lists only this release,
# downloaded from this release's tag. It is signed with the owner's EdDSA
# key, which generate_keys put in the login Keychain (OPAL_SPARKLE_KEY_FILE
# names a key file instead). A build with no SUPublicEDKey (no key given to
# build.sh) gets no appcast.
#
# OPAL_SKIP_BUILD=1 releases build/Opal.app as it is, without building.
#
# Every release is signed for iCloud (AGENTS.md, docs/ICLOUD-PROVISIONING.md):
# without the provisioning profile nothing is built, and an app that came
# out without iCloud's entitlements is not sent to Apple.
#
# build.sh records the commit it built from beside the app (build/Opal.source).
# --publish checks that commit's source right after the build, before anything
# is notarized (scripts/open-source/sync.sh --built build/Opal.app --check),
# publishes it to the public repository right before the release (the same
# with --push), and only then creates the release, with its tag on the public
# commit. If either sync step refuses, nothing is released. OPAL_OPEN_SOURCE_SYNC=0
# skips both and tags main as before: only for a release whose source is
# already public. The steps live in scripts/opal/release-source.sh.
#
# Copies before 1.0.0 read their updates from mordvigant/opal-browser. After
# the first release from the new repository, the update bridge
# (scripts/opal/release-bridge.sh) gives that repository a release whose only
# file is the new appcast, which sends them to the new repository's
# downloads. Later releases find the old feed already pointing here and
# write nothing there. OPAL_OLD_FEED_REPO names another old
# repository; set but empty, it turns the bridge off. A failed bridge or a
# failed site deploy does not stop the other; either makes the script exit 1
# with what to run by hand.
#
# Needs, once:
#   - ~/.config/opal/sign.env, naming the Developer ID (a plain ./build.sh),
#     which signs the disk image too
#   - opal.provisionprofile, the Developer ID provisioning profile that
#     grants iCloud, in the main checkout (OPAL_PROVISION_PROFILE names
#     another file)
#   - a notarytool profile: the owner runs
#       xcrun notarytool store-credentials "opal" --apple-id <email> --team-id <team>
#     with an app-specific password (OPAL_NOTARY_PROFILE names another)
#   - for --publish: gh signed in to mordvigant (OPAL_RELEASE_ACCOUNT names
#     another), a member of the opalbrowser organization that owns the
#     releases repository opalbrowser/opal (OPAL_RELEASE_REPO names another).
#     The token is taken for each command only; the active gh account is
#     left alone.
#
# This script must not be run with bash -x: the trace would print the token.
set -euo pipefail
cd "$(dirname "$0")/../.."
# gh answers for github.com and the account asked for, never another host or token from the caller.
unset GH_TOKEN GITHUB_TOKEN GH_HOST GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN

PUBLISH=0
[ "${1:-}" = "--publish" ] && PUBLISH=1
PROFILE="${OPAL_NOTARY_PROFILE:-opal}"
REPO="${OPAL_RELEASE_REPO:-opalbrowser/opal}"
ACCOUNT="${OPAL_RELEASE_ACCOUNT:-mordvigant}"
OLD_FEED_REPO="${OPAL_OLD_FEED_REPO-mordvigant/opal-browser}"
APP=build/Opal.app
OUT=build/release

. scripts/opal/release-bridge.sh
# The token of mordvigant goes only to opalbrowser and the old feed: checked before anything is built.
if [ "$PUBLISH" = 1 ]; then release_repos_check "$REPO" "$OLD_FEED_REPO" "$ACCOUNT" || exit 1; fi

# Before the long part: the site's list names the version being released.
[ "${OPAL_SKIP_BUILD:-}" = 1 ] || scripts/opal/site-notes.sh check "$(tr -d '[:space:]' < VERSION)"
# The profile that signs the app for iCloud is git-ignored, so a worktree
# has none of its own: scripts/opal/release-profile.sh finds the main
# checkout's, and with none anywhere nothing is built.
if [ "${OPAL_SKIP_BUILD:-}" != 1 ]; then
  OPAL_PROVISION_PROFILE="$(scripts/opal/release-profile.sh)" || exit 1
  export OPAL_PROVISION_PROFILE
  ./build.sh
fi
codesign --verify --strict "$APP"
scripts/opal/signed-for-icloud.sh "$APP" \
  || { echo "every release is signed for iCloud: nothing was released" >&2; exit 1; }
team="$(codesign -dv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [ -z "$team" ] || [ "$team" = "not set" ]; then
  echo "$APP is not signed with a Developer ID: run a plain ./build.sh with ~/.config/opal/sign.env" >&2
  exit 1
fi
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
build="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")"
scripts/opal/site-notes.sh check "$version"
. scripts/opal/release-source.sh
release_names_no_home "$APP" || exit 1
# Before Apple is asked for anything, so a refusal costs no notarization:
# the app can update and be updated to (without Sparkle's key there is no
# appcast and no bridge, and the release would look fine while no copy ever
# reached it); the version is not released yet, here or in the old
# repository (a rerun after the release exists is told how to finish
# instead, and the bridge never writes over a real release's appcast); and
# the source passes its check.
if [ "$PUBLISH" = 1 ]; then
  release_can_update "$APP" || exit 1
  release_version_free "$version" "$OUT/appcast.xml" "$REPO" "$OLD_FEED_REPO" "$ACCOUNT" || exit 1
  release_source_check "$APP" || exit 1
fi
mkdir -p "$OUT"
ZIP="$OUT/Opal-$version.zip"

DMG="$OUT/Opal-$version.dmg"

# Apple's check of one file, waited for; anything but Accepted stops here.
notarize() {
  local said id
  said="$(xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait 2>&1)" || true
  echo "$said"
  # Not through a pipe: grep -q leaves at the first match, and pipefail then
  # reads printf's broken pipe as a no (0.20.1's image, accepted, stopped here).
  if ! grep -q 'status: Accepted' <<<"$said"; then
    id="$(printf '%s\n' "$said" | sed -n 's/^ *id: //p' | head -1)"
    [ -n "$id" ] && xcrun notarytool log "$id" --keychain-profile "$PROFILE" >&2 || true
    echo "$1 not notarized: nothing was released" >&2
    exit 1
  fi
}

# Apple checks a zip of the app; the ticket it issues is stapled to the app
# itself, which then goes into the disk image.
if ! xcrun stapler validate "$APP" >/dev/null 2>&1; then
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  notarize "$ZIP"
  xcrun stapler staple "$APP"
fi
rm -f "$ZIP"
xcrun stapler validate "$APP"
spctl --assess --type execute -vv "$APP"

# The disk image: the stapled app and a shortcut to Applications, over the
# background, laid out by dmgbuild (scripts/opal/dmg.py).
DMGBUILD=.build/dmgbuild/bin/dmgbuild
# A venv made where the repository used to be points at a python that is no
# longer there: made again, rather than trusted because the file exists.
if [ ! -x "$DMGBUILD" ] || ! "$DMGBUILD" --help >/dev/null 2>&1; then
  # dmgbuild 1.6.7 needs Python 3.10 or later; the Mac's own is 3.9.
  py=""
  for candidate in python3.13 python3.12 python3.11 python3.10 /opt/homebrew/bin/python3 python3; do
    command -v "$candidate" >/dev/null 2>&1 || continue
    "$candidate" -c 'import sys; sys.exit(sys.version_info < (3, 10))' 2>/dev/null && { py="$candidate"; break; }
  done
  [ -n "$py" ] || { echo "dmgbuild needs Python 3.10 or later (brew install python): nothing was released" >&2; exit 1; }
  rm -rf .build/dmgbuild
  "$py" -m venv .build/dmgbuild
  .build/dmgbuild/bin/pip install --quiet --disable-pip-version-check "dmgbuild==1.6.7"
fi
ART=build/dmg
rm -rf "$ART"
swift scripts/opal/dmg-background.swift scripts/opal/dmg-background.html "$ART"
tiffutil -cathidpicheck "$ART/background.png" "$ART/background@2x.png" -out "$ART/background.tiff" >/dev/null 2>&1
rm -f "$DMG"
"$DMGBUILD" -s scripts/opal/dmg.py -D app="$APP" -D background="$ART/background.tiff" Opal "$DMG" >/dev/null
rm -rf "$ART"
# Signed with the same Developer ID as the app (sign.env, never printed),
# then notarized and stapled on its own: opened from a download, it asks
# nothing, even offline.
identity="$(sed -n 's/^OPAL_SIGN_IDENTITY=//p' "${OPAL_SIGN_PROFILE:-$HOME/.config/opal/sign.env}" 2>/dev/null | head -1)"
[ -n "$identity" ] && [ "$identity" != "-" ] \
  || { echo "no Developer ID in ~/.config/opal/sign.env to sign $DMG: nothing was released" >&2; exit 1; }
codesign --force --timestamp --sign "$identity" "$DMG" >/dev/null 2>&1 \
  || { echo "$DMG could not be signed: nothing was released" >&2; exit 1; }
unset identity
notarize "$DMG"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature -v "$DMG"
sha="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo "ready: $DMG (Opal $version, build $build), SHA-256 $sha"

APPCAST="$OUT/appcast.xml"
DELTAS=()
if /usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$APP/Contents/Info.plist" >/dev/null 2>&1; then
  # Sparkle's tools, from the release SwiftPM resolved (Package.resolved).
  swift package resolve >/dev/null
  SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin
  KEY_ARGS=()
  [ -n "${OPAL_SPARKLE_KEY_FILE:-}" ] && KEY_ARGS=(--ed-key-file "$OPAL_SPARKLE_KEY_FILE")
  "$SPARKLE_BIN/generate_appcast" ${KEY_ARGS[@]+"${KEY_ARGS[@]}"} \
    --maximum-versions 1 --maximum-deltas 3 \
    --download-url-prefix "https://github.com/$REPO/releases/download/v$version/" \
    --full-release-notes-url "$(scripts/opal/site-notes.sh url "$version")" \
    --link "https://github.com/$REPO/releases" \
    "$OUT"
  grep -q "<sparkle:version>$build</sparkle:version>" "$APPCAST" \
    || { echo "$APPCAST doesn't list build $build: nothing was released" >&2; exit 1; }
  # generate_appcast signs the disk image only with the key whose public
  # half is this build's SUPublicEDKey: unsigned, no copy could take it,
  # nor the next one after it.
  signature="$(sed -n "/Opal-$version\.dmg/s/.*sparkle:edSignature=\"\([^\"]*\)\".*/\1/p" "$APPCAST" | head -1)"
  [ -n "$signature" ] && "$SPARKLE_BIN/sign_update" --verify ${KEY_ARGS[@]+"${KEY_ARGS[@]}"} "$DMG" "$signature" \
    || { echo "Opal-$version.dmg isn't signed with the key in the app (SUPublicEDKey): nothing was released" >&2; exit 1; }
  while IFS= read -r delta; do DELTAS+=("$OUT/$delta"); done \
    < <(grep -o "Opal$build-[0-9]*\.delta" "$APPCAST" | sort -u)
  echo "appcast: $APPCAST, ${#DELTAS[@]} delta(s)"
else
  APPCAST=""
  echo "no appcast: $APP has no SUPublicEDKey (docs/updates.md), so no copy updates to it" >&2
fi

[ "$PUBLISH" = 1 ] || exit 0
NOTES="$OUT/notes-$version.md"
[ -f "$NOTES" ] || { echo "write $NOTES first: what's new in $version" >&2; exit 1; }
# The source goes public before the release exists. The push is the first step
# that cannot be taken back: if the release fails after it, run release.sh
# --publish again; the sync finds nothing to commit and returns the same public
# commit. A failed sync (any non-zero exit) stops here.
release_source_publish "$APP" || exit 1
release_notes_checksum "$NOTES" "$version" "$sha"
token="$(release_token "$ACCOUNT")" \
  || { echo "the source is public, but no release was made: fix the token, then run release.sh --publish again" >&2; exit 1; }
GH_TOKEN="$token" gh release create "v$version" "$DMG" \
  ${APPCAST:+"$APPCAST"} ${DELTAS[@]+"${DELTAS[@]}"} \
  --repo "$REPO" --target "$RELEASE_TARGET" --title "Opal $version" --notes-file "$NOTES" \
  || { echo "the source is public at $RELEASE_TARGET, but no release was made: run OPAL_SKIP_BUILD=1 scripts/opal/release.sh --publish again" >&2; exit 1; }
unset token
# The release is out. The update bridge, then its notes on the site: each
# runs whatever the other did, and either failing exits 1.
release_after "$version" "$APPCAST" "$REPO" "$OLD_FEED_REPO" "$ACCOUNT" || exit 1
