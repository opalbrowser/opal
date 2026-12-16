#!/bin/bash
# Compile untouched main sources for the same native F12 regression.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${OPAL_FARM_OUT:?}" "${1:?base commit}"
ROOT="$PWD"
SDK="$(python3 -c 'import json,os; d=json.load(open("scripts/cef/release-sdk.json")); print(os.path.expanduser("~/.local/state/opal-spike-cef/owncef-sdk/")+d["sdkKey"]+"/"+d["distribution"])')"
rsync -a --exclude .rsync-partial "$SDK/" "$OPAL_FARM_OUT/sdk/"
mkdir -p "$OPAL_FARM_OUT/baseline-source"
git archive "$1" OpalCore scripts/cef | tar -x -C "$OPAL_FARM_OUT/baseline-source"
export OPAL_CEF_DIR="$OPAL_FARM_OUT/sdk"
export OPALCORE_BUILD_DIR="$OPAL_FARM_OUT/baseline-build"
export OPAL_CEF_API_VERSION=999999
cd "$OPAL_FARM_OUT/baseline-source"
bash OpalCore/build.sh > "$OPAL_FARM_OUT/core-app.txt"
cd "$ROOT"
python3 OpalCore/tests/devtools_accelerator.py "$(cat "$OPAL_FARM_OUT/core-app.txt")/Contents/MacOS/OpalCore" --expect-crash
