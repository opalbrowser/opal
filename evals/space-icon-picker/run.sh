#!/bin/bash
# Builds the debug binary, then pictures the space icon picker into
# $OPAL_FARM_OUT (or ./work/space-icon-picker).
set -euo pipefail
cd "$(dirname "$0")/../.."
swift build --product Opal 2>&1 | tail -20
python3 evals/space-icon-picker/shots.py --bin .build/debug/Opal --out "${OPAL_FARM_OUT:-work/space-icon-picker}"
