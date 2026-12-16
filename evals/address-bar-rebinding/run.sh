#!/bin/bash
# Verify the unchanged default and record custom keys in Settings, then relaunch.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${OPAL_FARM_OUT:?run through the display-enabled farm}"
./build.sh 2>&1 | tee "$OPAL_FARM_OUT/build.log"
python3 -u evals/address-bar-rebinding/check.py --app "build/Opal Dev.app"
