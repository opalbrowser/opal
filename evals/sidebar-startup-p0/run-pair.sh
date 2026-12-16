#!/bin/bash
# Equivalent two-tree optimized A/B, with full compiler logs kept visible.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${OPAL_FARM_OUT:?run through farm}"
python3 evals/sidebar-startup-p0/pair.py --focus-preflight "$OPAL_FARM_OUT"
base=64fc763b1b7cf66855419eb455c55184a1a14d4c
mkdir -p "$OPAL_FARM_OUT/apps"
git diff "$base" -- Sources > "$OPAL_FARM_OUT/product.patch"
git rev-parse HEAD > "$OPAL_FARM_OUT/source-head.txt"
shasum -a 256 Sources/Opal/Peek.swift > "$OPAL_FARM_OUT/candidate-source.sha256"
./build.sh 2>&1 | tee "$OPAL_FARM_OUT/candidate-build.log"
ditto 'build/Opal Dev.app' "$OPAL_FARM_OUT/apps/candidate.app"
bash scripts/runs/rev_app.sh "$base" "$OPAL_FARM_OUT/apps/base.app" 2>&1 | tee "$OPAL_FARM_OUT/base-build.log"
python3 -u evals/sidebar-startup-p0/pair.py --base-app "$OPAL_FARM_OUT/apps/base.app" --app "$OPAL_FARM_OUT/apps/candidate.app" --out "$OPAL_FARM_OUT/proof"
