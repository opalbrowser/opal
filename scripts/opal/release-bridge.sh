#!/bin/bash
# The update bridge of release.sh --publish. Every copy of Opal before 1.0.0
# reads its updates from
# https://github.com/mordvigant/opal-browser/releases/latest/download/appcast.xml.
# The releases now live in opalbrowser/opal, and the appcast release.sh writes
# names each download by its full address there. So the same appcast.xml,
# uploaded as the only file of a release in the old repository, sends those
# copies to the new repository's disk image and deltas (docs/updates.md).
# release.sh sources this; scripts/open-source/tests/test_release_bridge.py
# runs these functions against a fake gh.
#
# release_token ACCOUNT
#     prints the account's gh token for the caller to capture, never to show.
#     One line on stderr and non-zero when gh has none: an empty GH_TOKEN would
#     let gh fall back to the active account.
# release_repos_check REPO OLD_REPO ACCOUNT
#     before anything is built. Opal's repositories get only the token of
#     mordvigant (exactly that name): a repository of opalbrowser, and the
#     bridge, which runs only from opalbrowser/opal to mordvigant/opal-browser.
#     Another account may release only to another owner's repository, with
#     the bridge off.
# release_bridge VERSION APPCAST REPO OLD_REPO ACCOUNT
#     after gh release create. The bridge is made once, by the first release
#     from REPO, and knows by itself whether it has been: it first reads
#     OLD_REPO's releases/latest/download/appcast.xml as an installed copy
#     does (no token). When that already names a download in REPO, it writes
#     nothing and calls gh for nothing: every later release. Otherwise it
#     checks APPCAST equals the appcast released in REPO vVERSION (read
#     publicly), then gives OLD_REPO a release vVERSION whose only file is
#     APPCAST (created, or the appcast uploaded over the old one when the
#     release is already there), makes it published and latest, and reads the feed again until
#     it equals APPCAST. A feed it cannot read is neither bridged nor
#     skipped. Each read is tried up to RELEASE_BRIDGE_TRIES times,
#     RELEASE_BRIDGE_PAUSE seconds apart. Does nothing when APPCAST or
#     OLD_REPO is empty, or when OLD_REPO is REPO.
# release_after VERSION APPCAST REPO OLD_REPO ACCOUNT
#     the bridge, then the site's release notes, each whatever the other did;
#     non-zero when either failed, with what to run by hand for each.
#
# Run by hand, the file does what release_after names for a failed bridge:
#   scripts/opal/release-bridge.sh VERSION APPCAST REPO OLD_REPO ACCOUNT
# from the repository root: release.sh gives APPCAST as build/release/appcast.xml.

RELEASE_PUBLIC_ACCOUNT=mordvigant
RELEASE_PUBLIC_OWNER=opalbrowser
RELEASE_OLD_FEED=mordvigant/opal-browser
RELEASE_NEW_REPO=opalbrowser/opal
RELEASE_SITE_NOTES=scripts/opal/site-notes.sh
RELEASE_BRIDGE_TRIES=5
RELEASE_BRIDGE_PAUSE="${RELEASE_BRIDGE_PAUSE:-3}"

_release_lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

_release_first_line() { printf '%s\n' "$1" | sed -n '/[^[:space:]]/{p;q;}'; }

release_token() {
  local token
  # No other token or host from the caller: gh answers for github.com and this account only.
  token="$(unset GH_TOKEN GITHUB_TOKEN GH_HOST GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
           gh auth token --user "$1" 2>/dev/null)" || token=""
  [ -n "$token" ] || { echo "gh has no token for $1 (gh auth login, then gh auth status)" >&2; return 1; }
  printf '%s\n' "$token"
}

release_repos_check() {
  local repo="$1" old="$2" account="$3" owner name ours=0
  owner="${repo%%/*}"
  name="${repo#*/}"
  [ "$(_release_lower "$owner")" = "$RELEASE_PUBLIC_OWNER" ] && ours=1
  if [ "$account" != "$RELEASE_PUBLIC_ACCOUNT" ] \
    && [ "$(_release_lower "$(printf '%s' "$account" | tr -d '[:space:]')")" = "$RELEASE_PUBLIC_ACCOUNT" ]; then
    echo "OPAL_RELEASE_ACCOUNT is '$account', which is not exactly $RELEASE_PUBLIC_ACCOUNT: write it as $RELEASE_PUBLIC_ACCOUNT, or unset it; nothing was released" >&2
    return 1
  fi
  if [ "$account" != "$RELEASE_PUBLIC_ACCOUNT" ]; then
    if [ "$ours" = 1 ] || [ -n "$old" ]; then
      echo "OPAL_RELEASE_ACCOUNT is '$account', but Opal's repositories and the update bridge take only the token of $RELEASE_PUBLIC_ACCOUNT: unset OPAL_RELEASE_ACCOUNT; another account releases only to another owner's repository, with OPAL_OLD_FEED_REPO= (empty); nothing was released" >&2
      return 1
    fi
    return 0
  fi
  if [ "$ours" != 1 ] || [ "$name" = "$repo" ] || ! [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] \
    || [[ "$name" =~ ^\.+$ ]]; then
    echo "OPAL_RELEASE_REPO is $repo, but the token of $account goes only to a repository of $RELEASE_PUBLIC_OWNER: unset OPAL_RELEASE_REPO; nothing was released" >&2
    return 1
  fi
  if [ -n "$old" ] && { [ "$(_release_lower "$repo")" != "$RELEASE_NEW_REPO" ] \
    || [ "$(_release_lower "$old")" != "$RELEASE_OLD_FEED" ]; }; then
    echo "OPAL_OLD_FEED_REPO is $old and OPAL_RELEASE_REPO is $repo, but the update bridge runs only from $RELEASE_NEW_REPO to $RELEASE_OLD_FEED: set OPAL_OLD_FEED_REPO= (empty) to release anywhere else; nothing was released" >&2
    return 1
  fi
}

release_can_update() {
  /usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$1/Contents/Info.plist" >/dev/null 2>&1 && return 0
  echo "$1 has no SUPublicEDKey (docs/updates.md), so no copy would update to this release or from it: build with the Sparkle public key; nothing was released" >&2
  return 1
}

_release_bridge_command() {
  local args
  args="$(printf '%q ' "$@")"
  printf 'scripts/opal/release-bridge.sh %s' "${args% }"
}

release_version_free() {
  local version="$1" appcast="$2" repo="$3" old="$4" account="$5" token said
  token="$(release_token "$account")" || { echo "nothing was released" >&2; return 1; }
  if said="$(GH_TOKEN="$token" gh release view "v$version" --repo "$repo" --json isDraft --jq .isDraft 2>&1)"; then
    if [ "$said" = true ]; then
      echo "a draft of v$version is left in $repo by a run that failed: delete it there, and its tag v$version if one was made, then run again; nothing was released" >&2
    else
      echo "Opal $version is already released in $repo; nothing was built again or released. If that run stopped after the release, finish it with $(_release_bridge_command "$version" "$appcast" "$repo" "$old" "$account") and scripts/opal/site-notes.sh publish $version" >&2
    fi
    return 1
  fi
  case "$said" in
    *"release not found"*) ;;
    *) echo "could not ask $repo whether v$version is released ($(_release_first_line "$said")): nothing was released" >&2; return 1 ;;
  esac
  [ -n "$old" ] && [ "$(_release_lower "$old")" != "$(_release_lower "$repo")" ] || return 0
  if said="$(GH_TOKEN="$token" gh release view "v$version" --repo "$old" --json assets --jq '.assets[].name' 2>&1)"; then
    if printf '%s\n' "$said" | grep -qvx -e 'appcast.xml' -e ''; then
      echo "Opal $version was already released in $old: a version released there is never used again, because the update bridge would write over its appcast. Set VERSION to a new version; nothing was released" >&2
      return 1
    fi
    return 0
  fi
  case "$said" in
    *"release not found"*) return 0 ;;
  esac
  echo "could not ask $old whether v$version is released ($(_release_first_line "$said")): nothing was released" >&2
  return 1
}

release_bridge() {
  local version="$1" appcast="$2" repo="$3" old="$4" account="$5"
  [ -n "$appcast" ] && [ -n "$old" ] || return 0
  [ "$(_release_lower "$old")" != "$(_release_lower "$repo")" ] || return 0
  (
    unset GH_TOKEN GITHUB_TOKEN GH_HOST GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
    feed="https://github.com/$old/releases/latest/download/appcast.xml"
    served="$(mktemp "${TMPDIR:-/tmp}/opal-bridge-appcast.XXXXXX")"
    released="$(mktemp "${TMPDIR:-/tmp}/opal-bridge-released.XXXXXX")"
    trap 'rm -f "$served" "$released"' EXIT
    # Made already? Read the feed as an installed copy does: the public address, no token.
    tries=0
    until curl -fsSL -o "$served" "$feed" 2>/dev/null; do
      tries=$((tries + 1))
      if [ "$tries" -ge "$RELEASE_BRIDGE_TRIES" ]; then
        echo "the update bridge could not read $feed, so it was neither made nor skipped: run $(_release_bridge_command "$version" "$appcast" "$repo" "$old" "$account") again" >&2
        exit 1
      fi
      sleep "$RELEASE_BRIDGE_PAUSE"
    done
    if grep -qiF "https://github.com/$repo/releases/download/" "$served"; then
      echo "update bridge: the old feed $feed already points at $repo; nothing was written to $old" >&2
      exit 0
    fi
    # Only the appcast that was released, whose signatures match the disk image in REPO, may go to the
    # old feed: a rebuild since would break updating for every copy. Read publicly, which also proves the
    # new release is downloadable before the old feed points at it.
    release_url="https://github.com/$repo/releases/download/v$version/appcast.xml"
    tries=0
    until curl -fsSL -o "$released" "$release_url" 2>/dev/null; do
      tries=$((tries + 1))
      if [ "$tries" -ge "$RELEASE_BRIDGE_TRIES" ]; then
        echo "the release in $repo v$version is not publicly downloadable yet ($release_url), so the old feed was not pointed at it: run $(_release_bridge_command "$version" "$appcast" "$repo" "$old" "$account") again" >&2
        exit 1
      fi
      sleep "$RELEASE_BRIDGE_PAUSE"
    done
    if ! cmp -s "$released" "$appcast"; then
      echo "$appcast is not the one released in $repo v$version, so nothing was written to $old: run the bridge with the released file, $release_url" >&2
      exit 1
    fi
    token="$(release_token "$account")" || exit 1
    if held="$(GH_TOKEN="$token" gh release view "v$version" --repo "$old" --json assets --jq '.assets[].name' 2>/dev/null)"; then
      # Only the bridge's own release, left half made, is written over: a release with a disk image is a
      # version that was released there, and its appcast is what its copies and the ones before it read.
      if printf '%s\n' "$held" | grep -qvx -e 'appcast.xml' -e ''; then
        echo "$old v$version holds more than an appcast: it is a release of that version, not the bridge, so nothing was written over it" >&2
        exit 1
      fi
      said="$(GH_TOKEN="$token" gh release upload "v$version" "$appcast" --repo "$old" --clobber 2>&1)" \
        || { echo "the update bridge could not upload the appcast to $old v$version: $(_release_first_line "$said")" >&2; exit 1; }
    else
      said="$(GH_TOKEN="$token" gh release create "v$version" "$appcast" --repo "$old" --latest \
        --title "Opal $version" --notes "Opal's releases are at https://github.com/$repo/releases/tag/v$version." 2>&1)" \
        || { echo "the update bridge could not create $old v$version: $(_release_first_line "$said")" >&2; exit 1; }
    fi
    # A draft left by an interrupted run takes the upload path: published and latest, whichever path ran.
    said="$(GH_TOKEN="$token" gh release edit "v$version" --repo "$old" --draft=false --latest 2>&1)" \
      || { echo "the update bridge could not make $old v$version published and latest: $(_release_first_line "$said")" >&2; exit 1; }
    unset token
    # Proof, read the same way: the feed serves the new appcast.
    tries=0
    while :; do
      tries=$((tries + 1))
      if curl -fsSL -o "$served" "$feed" 2>/dev/null && cmp -s "$served" "$appcast"; then
        echo "update bridge: $feed serves the appcast of $version"
        exit 0
      fi
      [ "$tries" -lt "$RELEASE_BRIDGE_TRIES" ] || break
      sleep "$RELEASE_BRIDGE_PAUSE"
    done
    echo "the update bridge made $old v$version, but $feed does not serve the new appcast yet: look there, then run $(_release_bridge_command "$version" "$appcast" "$repo" "$old" "$account")" >&2
    exit 1
  )
}

release_after() {
  local version="$1" appcast="$2" repo="$3" old="$4" account="$5" failed=0
  if ! release_bridge "$version" "$appcast" "$repo" "$old" "$account"; then
    echo "Opal $version is published in $repo, but installed copies will not see it: run" \
      "$(_release_bridge_command "$version" "$appcast" "$repo" "$old" "$account")" >&2
    failed=1
  fi
  if ! "$RELEASE_SITE_NOTES" publish "$version"; then
    echo "Opal $version is published, but the site is not: run scripts/opal/site-notes.sh publish $version" >&2
    failed=1
  fi
  return "$failed"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  [ "$#" = 5 ] || { echo "usage: $0 VERSION APPCAST REPO OLD_REPO ACCOUNT" >&2; exit 2; }
  release_repos_check "$3" "$4" "$5" || exit 1
  release_bridge "$@" || exit 1
fi
