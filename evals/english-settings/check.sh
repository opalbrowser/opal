#!/bin/bash
# Build main and this tree, then capture the same Settings pages in Japanese.
set -euo pipefail
cd "$(dirname "$0")/../.."
base=1cc4138ea63ad9bb03b4778466df305eaaf86caa
bash scripts/runs/rev_app.sh "$base" "$OPAL_FARM_OUT/before.app" 2>&1 | tee "$OPAL_FARM_OUT/before-build.log"
/usr/bin/swift evals/english-settings/bundle-check.swift "$OPAL_FARM_OUT/before.app" --baseline | tee "$OPAL_FARM_OUT/before-bundle.log"
python3 -u evals/golden/settings_developer.py --baseline --settings-only --languages ja --app "$OPAL_FARM_OUT/before.app" --out "$OPAL_FARM_OUT/before"
./build.sh 2>&1 | tee "$OPAL_FARM_OUT/after-build.log"
/usr/bin/swift evals/english-settings/bundle-check.swift 'build/Opal Dev.app' | tee "$OPAL_FARM_OUT/after-bundle.log"
python3 -u evals/golden/settings_developer.py --settings-only --languages ja --app 'build/Opal Dev.app' --out "$OPAL_FARM_OUT/after"
