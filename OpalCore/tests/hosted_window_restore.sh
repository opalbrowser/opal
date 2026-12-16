#!/bin/bash
# Minimize and restore every window from an extension against the pinned
# release SDK (hosted_window_restore.py). OPAL_RESTORE_EXPECT=crash for the
# baseline meant to reproduce reports 990-1155 (macOS 27.2).
set -uo pipefail
cd "$(dirname "$0")/../.."
: "${OPAL_FARM_OUT:?}"
sw_vers
export OPAL_CEF_DIR="${OPAL_CEF_DIR:-$(python3 -c 'import json,os; d=json.load(open("scripts/cef/release-sdk.json")); print(os.path.expanduser("~/.local/state/opal-spike-cef/owncef-sdk/")+d["sdkKey"]+"/"+d["distribution"])')}"
rsync -a --exclude .rsync-partial "$OPAL_CEF_DIR/" "$OPAL_FARM_OUT/sdk/" || exit 1
export OPAL_CEF_DIR="$OPAL_FARM_OUT/sdk"
export OPALCORE_BUILD_DIR="$OPAL_FARM_OUT/core-build"
export OPAL_CEF_API_VERSION=999999
bash OpalCore/build.sh 2>&1 | tee "$OPAL_FARM_OUT/core-build.log" | tail -5 || exit 1
APP="$(cat "$OPAL_FARM_OUT/app-path.txt" 2>/dev/null || tail -1 "$OPAL_FARM_OUT/core-build.log")"
HELPER="$APP/Contents/MacOS/OpalCore"
test -x "$HELPER" || { echo "no helper at $HELPER" >&2; exit 1; }
if [ "${OPAL_RESTORE_EXPECT:-clean}" = crash ]; then
  python3 -u OpalCore/tests/hosted_window_restore.py "$HELPER" --expect-crash
else
  python3 -u OpalCore/tests/hosted_window_restore.py "$HELPER"
fi
