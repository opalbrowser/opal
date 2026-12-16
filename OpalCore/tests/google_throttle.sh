#!/bin/bash
# One farm display job: baseline sources, then the changed helper, both signed.
set -euo pipefail
cd "$(dirname "$0")/../.."
ROOT="$PWD"
: "${OPAL_FARM_OUT:?Run through farm}"
BASE=077f096955c73070b54726d6062cdf49e1a528f6
mkdir -p "$OPAL_FARM_OUT/base-tree" "$OPAL_FARM_OUT/before" "$OPAL_FARM_OUT/after"
git archive "$BASE" OpalCore scripts/cef | tar -x -C "$OPAL_FARM_OUT/base-tree"
(
  cd "$OPAL_FARM_OUT/base-tree"
  OPAL_FARM_OUT="$OPAL_FARM_OUT/before" bash OpalCore/build.sh
)
python3 -u evals/golden/google_throttle.py --app "$(cat "$OPAL_FARM_OUT/before/app-path.txt")" --out "$OPAL_FARM_OUT/before/probe" --expect-crash
(
  OPAL_FARM_OUT="$OPAL_FARM_OUT/after" bash OpalCore/build.sh
)
python3 -u evals/golden/google_throttle.py --app "$(cat "$OPAL_FARM_OUT/after/app-path.txt")" --out "$OPAL_FARM_OUT/after/probe"
