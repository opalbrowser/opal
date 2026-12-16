#!/bin/bash
# The source steps of release.sh --publish. scripts/open-source/sync.sh
# (private, not published) checks, then publishes, the commit build.sh
# recorded beside the app (scripts/opal/build-record.sh). release.sh sources
# this; scripts/open-source/tests/test_release_source.py runs these functions
# against a fake sync.
#
# release_source_check APP      before anything is notarized: the whole sync
#                               but the push (--check). A refusal stops the
#                               release before Apple is asked for anything.
# release_source_publish APP    right before gh release create: the push,
#                               the first step that cannot be taken back.
#                               Sets RELEASE_TARGET to the public commit,
#                               which the tag points at.
# release_notes_checksum NOTES VERSION SHA
#                               the notes' "SHA-256 of Opal-<version>.dmg:"
#                               line: added when missing, replaced when a
#                               rerun built a new disk image.
#
# release_names_no_home APP     right after the build: refuses an app that
#                               holds the path of this Mac's home folder.
#
# OPAL_OPEN_SOURCE_SYNC=0 skips both sync steps and the release tags main as
# it is: only for a release whose source is already public.

RELEASE_SYNC=scripts/open-source/sync.sh

# The app names no folder of the Mac that built it: a path to the home folder
# is the owner's user name, in every copy. The files it is in are named, the
# path is not printed.
release_names_no_home() {
  local app="$1" home="${HOME:-}" found
  home="${home%/}"
  if [ -z "$home" ]; then
    echo "HOME is not set, so $app could not be checked for the home folder's path: nothing was released" >&2
    return 1
  fi
  found="$(cd "$app" && LC_ALL=C grep -rlaF "$home/" . || [ $? = 1 ])" \
    || { echo "$app could not be read: nothing was released" >&2; return 1; }
  [ -z "$found" ] && return 0
  echo "these files in $app hold the path of this Mac's home folder, so its user name; nothing was released:" >&2
  printf '%s\n' "$found" | sed 's|^\./|  |' >&2
  return 1
}

release_source_check() {
  [ "${OPAL_OPEN_SOURCE_SYNC:-}" != 0 ] || return 0
  "$RELEASE_SYNC" --built "$1" --check \
    || { echo "the source sync check failed (see above): nothing was released" >&2; return 1; }
}

release_source_publish() {
  local said
  RELEASE_TARGET=main
  [ "${OPAL_OPEN_SOURCE_SYNC:-}" != 0 ] || return 0
  # The sync's stderr stays on the terminal; its stdout ends with the public commit.
  said="$("$RELEASE_SYNC" --built "$1" --push)" \
    || { echo "the source sync failed (see above): nothing was released" >&2; return 1; }
  said="$(printf '%s\n' "$said" | tail -n 1)"
  [[ "$said" =~ ^[0-9a-f]{40}$ ]] \
    || { echo "the source sync printed no public commit (check the public repository): nothing was released" >&2; return 1; }
  RELEASE_TARGET="$said"
  echo "source published: $said"
}

release_notes_checksum() {
  local notes="$1" prefix="SHA-256 of Opal-$2.dmg: "
  awk -v prefix="$prefix" -v line="$prefix\`$3\`" '
    index($0, prefix) == 1 { if (!done) print line; done = 1; next }
    { print }
    END { if (!done) printf "\n%s\n", line }
  ' "$notes" > "$notes.tmp" && mv "$notes.tmp" "$notes"
}
