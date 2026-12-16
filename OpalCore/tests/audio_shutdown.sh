#!/bin/bash
# Quit with a page playing, audio service in process and out, against the
# pinned release SDK (audio_shutdown.py). Both are expected to exit cleanly;
# OPAL_AUDIO_EXPECT=crash for a variant meant to reproduce reports 1230-1418.
set -uo pipefail
cd "$(dirname "$0")/../.."
: "${OPAL_FARM_OUT:?}"
export OPAL_CEF_DIR="$(python3 -c 'import json,os; d=json.load(open("scripts/cef/release-sdk.json")); print(os.path.expanduser("~/.local/state/opal-spike-cef/owncef-sdk/")+d["sdkKey"]+"/"+d["distribution"])')"
rsync -a --exclude .rsync-partial "$OPAL_CEF_DIR/" "$OPAL_FARM_OUT/sdk/" || exit 1
export OPAL_CEF_DIR="$OPAL_FARM_OUT/sdk"
export OPALCORE_BUILD_DIR="$OPAL_FARM_OUT/core-build"
export OPAL_CEF_API_VERSION=999999
bash OpalCore/build.sh 2>&1 | tee "$OPAL_FARM_OUT/core-build.log" | tail -5 || exit 1
APP="$(cat "$OPAL_FARM_OUT/app-path.txt" 2>/dev/null || tail -1 "$OPAL_FARM_OUT/core-build.log")"
HELPER="$APP/Contents/MacOS/OpalCore"
test -x "$HELPER" || { echo "no helper at $HELPER" >&2; exit 1; }
status=0
python3 -u OpalCore/tests/audio_shutdown.py "$HELPER" --expect "${OPAL_AUDIO_EXPECT:-clean}" || status=1
python3 -u OpalCore/tests/audio_shutdown.py "$HELPER" --out-of-process --expect clean || status=1
exit $status
