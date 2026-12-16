#!/bin/bash
# A renderer started after Update.Swap set the running bundle aside
# (bundle_moved.py): the 0.46.26 helper (2b26972ae), then this tree's.
set -uo pipefail
cd "$(dirname "$0")/../.."
: "${OPAL_FARM_OUT:?}"
BASE=2b26972ae
SDK="$(python3 -c 'import json,os; d=json.load(open("scripts/cef/release-sdk.json")); print(os.path.expanduser("~/.local/state/opal-spike-cef/owncef-sdk/")+os.environ.get("OPAL_MOVED_SDK", d["sdkKey"])+"/"+d["distribution"])')"
rsync -a --exclude .rsync-partial "$SDK/" "$OPAL_FARM_OUT/sdk/" || exit 1
export OPAL_CEF_DIR="$OPAL_FARM_OUT/sdk" OPAL_CEF_API_VERSION=999999
helper() { # tree variant -> helper path
  ( cd "$1" && OPAL_FARM_OUT="$OPAL_FARM_OUT/$2" OPALCORE_BUILD_DIR="$OPAL_FARM_OUT/build-$2" bash OpalCore/build.sh ) \
    > "$OPAL_FARM_OUT/$2-build.log" 2>&1 || { tail -20 "$OPAL_FARM_OUT/$2-build.log" >&2; return 1; }
  echo "$(cat "$OPAL_FARM_OUT/$2/app-path.txt" 2>/dev/null || tail -1 "$OPAL_FARM_OUT/$2-build.log")/Contents/MacOS/OpalCore"
}
mkdir -p "$OPAL_FARM_OUT/base-tree" "$OPAL_FARM_OUT/before" "$OPAL_FARM_OUT/after"
git archive "$BASE" OpalCore scripts/cef | tar -x -C "$OPAL_FARM_OUT/base-tree"
status=0
if [ "${OPAL_MOVED_ONLY:-}" != after ]; then
  BEFORE="$(helper "$OPAL_FARM_OUT/base-tree" before)" || exit 1
  python3 -u OpalCore/tests/bundle_moved.py "$BEFORE" --expect-failure || status=1
fi
AFTER="$(helper "$PWD" after)" || exit 1
python3 -u OpalCore/tests/bundle_moved.py "$AFTER" || status=1
exit $status
