#!/bin/bash
# Farm only. Read integration objects into a fresh directory, never checkout.
set -euo pipefail
cd "$(dirname "$0")/../.."
REV="${1:?integration revision required}"
export OPAL_FARM_JOB="${OPAL_FARM_JOB:-drm-integration-baseline}"
export DRM_TEST_FILTER="$(python3 scripts/runs/tests_for.py Sources/Opal/SiteEngine.swift Sources/Opal/PageOwnership.swift Sources/Opal/ChromiumDRM.swift Sources/Opal/ChromiumDRMCookies.swift Sources/Opal/ChromiumDRMExtensions.swift Sources/Opal/ChromiumDRMExtensionScripts.swift Sources/Opal/ChromiumDRMExtensionRules.swift Sources/Opal/ChromiumDRMNavigation.swift Sources/Opal/ChromiumProcess.swift Sources/Opal/WebKitBrowser.swift Sources/Opal/ChromiumDRMBench.swift Sources/Opal/ChromiumPage.swift Sources/Opal/Tab.swift Sources/Opal/Bench.swift Tests/OpalTests/SiteEngineTests.swift Tests/OpalTests/TabEngineTests.swift Tests/OpalTests/ChromiumDRMTests.swift Tests/OpalTests/ChromiumDRMExtensionTests.swift Tests/OpalTests/ChromiumDRMNavigationTests.swift Tests/OpalTests/ChromiumPageTests.swift)"
git rev-parse "$REV^{commit}" > "$OPAL_FARM_OUT/baseline-revision.txt"
git archive "$REV" > "$OPAL_FARM_OUT/baseline.tar"
mkdir "$OPAL_FARM_OUT/baseline"
tar -xf "$OPAL_FARM_OUT/baseline.tar" -C "$OPAL_FARM_OUT/baseline"
cd "$OPAL_FARM_OUT/baseline"
mkdir -p "$OPAL_FARM_OUT/isolated" "$OPAL_FARM_OUT/broad"
set +e
OPAL_FARM_OUT="$OPAL_FARM_OUT/isolated" DRM_TEST_FILTER=TabRenameTests bash evals/chromium-drm/tests.sh
ISOLATED=$?
OPAL_FARM_OUT="$OPAL_FARM_OUT/broad" bash evals/chromium-drm/tests.sh
BROAD=$?
set -e
printf 'isolated=%s\nbroad=%s\n' "$ISOLATED" "$BROAD" > "$OPAL_FARM_OUT/baseline-status.txt"
exit "$((ISOLATED || BROAD))"
