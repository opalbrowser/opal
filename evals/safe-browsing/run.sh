#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ ${OPAL_FARM_WORKER:-} == 1 ]] || { echo 'Run through ./farm exec.' >&2; exit 2; }
mkdir -p "$OPAL_FARM_OUT/safe-browsing"
if [[ ${1:-} != shots ]]; then
  export OPAL_PROBE="safe-browsing-unit-${SLOT:-$$}"
  export OPAL_HISTORY=own
  swift test --scratch-path .build/dev-optimized -c debug -Xswiftc -O \
    --jobs "${OPAL_JOBS:-4}" --filter SafeBrowsingTests \
    2>&1 | tee "$OPAL_FARM_OUT/safe-browsing/tests.log"
  unset OPAL_PROBE
fi
./build.sh 2>&1 | tee "$OPAL_FARM_OUT/safe-browsing/build.log"
python3 -u evals/safe-browsing/check.py 2>&1 | tee "$OPAL_FARM_OUT/safe-browsing/probe.log"
