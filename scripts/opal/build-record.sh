#!/bin/bash
# The build record: which commit an app was built from, whether the tree
# was dirty when the build started or when it finished (a tracked file with uncommitted changes,
# or an untracked file git does not ignore outside docs/: SwiftPM compiles
# every .swift file in a target folder, so an untracked one could be built in
# without being in the published source; docs/ is read by no build), and the
# app's build number. build.sh sources this; scripts/open-source/sync.py
# (private, not published) reads the file back, so the two must agree: three
# lines, "commit=<40 hex>", "dirty=0|1" and "build=<CFBundleVersion>". The
# reader refuses a record whose build number or version differs from the app
# beside it, so a record left from another build is never trusted. A git
# command that fails counts as dirty.
#
# The record is <app without .app>.source, beside the app and never inside
# it (a file inside the bundle would break the code signature).
#
# build_record_start APP    at the start: read the commit and the dirty flag
#                           and remove a record left by an earlier build
# build_record_write BUILD  where the build finishes with a usable app; BUILD
#                           is the CFBundleVersion written into the app. The
#                           tree is read again: another commit by then, or
#                           any change, is recorded as dirty
#
# Outside a git repository nothing is written, and no stale record is left.

# Sets BUILD_NOW_COMMIT and BUILD_NOW_DIRTY from the tree as it is. Both
# checks run from the top of the repository, so the answer is the same
# whatever folder this is called from. A git command that fails counts as
# dirty: the record must never claim clean by accident. Returns 1 outside a
# repository.
_build_record_read() {
  local status top untracked
  BUILD_NOW_DIRTY=0
  BUILD_NOW_COMMIT="$(git rev-parse --verify HEAD 2> /dev/null)" || { BUILD_NOW_COMMIT=""; return 1; }
  top="$(git rev-parse --show-toplevel 2> /dev/null)" || { BUILD_NOW_DIRTY=1; return 0; }
  status="$(git -C "$top" status --porcelain --untracked-files=no 2> /dev/null)" || status="unknown"
  untracked="$(git -C "$top" ls-files --others --exclude-standard -- . ':(exclude)docs' 2> /dev/null)" || untracked="unknown"
  [ -z "$status$untracked" ] || BUILD_NOW_DIRTY=1
}

build_record_start() {
  BUILD_RECORD="${1%.app}.source"
  BUILD_COMMIT=""
  BUILD_DIRTY=0
  rm -f "$BUILD_RECORD"
  _build_record_read || return 0
  BUILD_COMMIT="$BUILD_NOW_COMMIT"
  BUILD_DIRTY="$BUILD_NOW_DIRTY"
}

build_record_write() {
  [ -n "${BUILD_COMMIT:-}" ] || return 0
  [ -n "${1:-}" ] || { echo "build_record_write needs the build number" >&2; return 1; }
  # Read again: a commit, a checkout or an edit while the build ran may or
  # may not have been compiled in, so the record keeps the commit it started
  # from and says dirty.
  _build_record_read || BUILD_NOW_DIRTY=1
  [ "$BUILD_NOW_COMMIT" = "$BUILD_COMMIT" ] && [ "$BUILD_NOW_DIRTY" = 0 ] || BUILD_DIRTY=1
  printf 'commit=%s\ndirty=%s\nbuild=%s\n' "$BUILD_COMMIT" "$BUILD_DIRTY" "$1" > "$BUILD_RECORD"
}
