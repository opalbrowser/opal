#!/bin/bash
# Farm-only native proof for the site-engine model. No CEF app build or release.
set -euo pipefail
cd "$(dirname "$0")/../.."
export DRM_TEST_FILTER="$(python3 scripts/runs/tests_for.py \
  Sources/Opal/SiteEngine.swift Sources/Opal/PageOwnership.swift \
  Sources/Opal/Tab.swift Sources/Opal/WebKitBrowser.swift \
  Sources/Opal/ChromiumPage.swift Sources/Opal/ChromiumDRMBench.swift \
  Tests/OpalTests/SiteEngineTests.swift Tests/OpalTests/TabEngineTests.swift)"
printf '%s\n' "$DRM_TEST_FILTER" > "$OPAL_FARM_OUT/selected-tests.txt"
bash evals/chromium-drm/tests.sh
