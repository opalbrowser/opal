#!/bin/bash
# Load paths that point outside the app and the system: an LC_RPATH, or a
# library loaded by an absolute path that isn't /usr/lib or /System. SwiftPM
# links Opal's binaries with an rpath into the toolchain that built them and
# one into this checkout's build folder (…/Products/Debug/PackageFrameworks),
# and Sparkle loads through @rpath: on the Mac that built it, the app would
# load the framework from the build folder ahead of its own, and a path that
# isn't on a Mac is what syspolicy_check calls a "Bad Load Command".
# From Cra's scripts/check-load-paths.sh (MIT, THIRD_PARTY_NOTICES.md), with
# each architecture of a universal binary stripped on its own: their build
# folders differ, and install_name_tool refuses a path one of them lacks.
#
#   scripts/opal/load-paths.sh APP              fails, naming each such path
#   scripts/opal/load-paths.sh --strip FILE…    deletes them from those Mach-O
#                                               files (before signing)
set -euo pipefail
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Every LC_RPATH (or, with "all", every loaded library too) of a Mach-O
# file, whole, spaces and all. otool reads "name(member)" as an archive
# member, so it reads a link.
paths() {
  ln -sf "$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")" "$WORK/macho"
  otool -l "$WORK/macho" | awk -v want="$2" '
    /cmd LC_RPATH/ || (want == "all" && /cmd LC_(LOAD|LOAD_WEAK|REEXPORT|LAZY_LOAD)_DYLIB/) {
      getline; getline; sub(/^ *(path|name) /, ""); sub(/ \(offset [0-9]+\)$/, ""); print }'
}

outside() { grep -v -E '^(@|/usr/lib/|/System/)' || true; }

strip_one() { # strip_one THIN-FILE
  local rpath
  while IFS= read -r rpath; do
    [ -n "$rpath" ] && install_name_tool -delete_rpath "$rpath" "$1"
  done < <(paths "$1" rpaths | outside)
}

if [ "${1:-}" = --strip ]; then
  shift
  for f in "$@"; do
    [ -f "$f" ] || continue
    archs=($(lipo -archs "$f"))
    if [ "${#archs[@]}" -lt 2 ]; then
      strip_one "$f"
      continue
    fi
    slices=()
    for arch in "${archs[@]}"; do
      lipo -thin "$arch" "$f" -output "$WORK/$arch"
      strip_one "$WORK/$arch"
      slices+=("$WORK/$arch")
    done
    lipo -create "${slices[@]}" -output "$f"
  done
  exit 0
fi

APP="$(cd "${1:?usage: load-paths.sh APP | --strip FILE…}" && pwd)"
bad=0
while IFS= read -r -d '' f; do
  case "$(file -b "$f")" in *Mach-O*) ;; *) continue ;; esac
  for arch in $(lipo -archs "$f" 2>/dev/null); do
    if [ "$(lipo -archs "$f" | wc -w)" -gt 1 ]; then
      lipo -thin "$arch" "$f" -output "$WORK/check"
      one="$WORK/check"
    else
      one="$f"
    fi
    while IFS= read -r p; do
      echo "${f#"$APP"/} ($arch) points outside the app: $p" >&2
      bad=1
    done < <(paths "$one" all | outside)
  done
done < <(find "$APP" -type f \( -perm -u+x -o -name '*.dylib' \) -print0)
[ "$bad" = 0 ] || { echo "load paths outside $APP" >&2; exit 1; }
