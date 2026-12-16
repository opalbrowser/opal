#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${OPAL_FARM_OUT:?}"
clang++ -std=c++20 OpalCore/tests/devtools_commands_test.cc -o "$OPAL_FARM_OUT/devtools-commands-test"
"$OPAL_FARM_OUT/devtools-commands-test"
export OPAL_CEF_DIR="$(python3 -c 'import json,os; d=json.load(open("scripts/cef/release-sdk.json")); print(os.path.expanduser("~/.local/state/opal-spike-cef/owncef-sdk/")+d["sdkKey"]+"/"+d["distribution"])')"
# A new worker's transferred SDK may contain rsync's staging directory;
# codesign rejects that extra framework content. Keep proof inputs isolated.
rsync -a --exclude .rsync-partial "$OPAL_CEF_DIR/" "$OPAL_FARM_OUT/sdk/"
export OPAL_CEF_DIR="$OPAL_FARM_OUT/sdk"
export OPALCORE_BUILD_DIR="$OPAL_FARM_OUT/core-build"
export OPAL_CEF_API_VERSION=999999
bash OpalCore/build.sh > "$OPAL_FARM_OUT/core-app.txt"
python3 OpalCore/tests/devtools_accelerator.py "$(cat "$OPAL_FARM_OUT/core-app.txt")/Contents/MacOS/OpalCore"
