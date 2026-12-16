#!/bin/bash
# Farm only. CEF integration and a clear-media stand-in, no account or release.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p "$OPAL_FARM_OUT/core"
CORE_APP="$(OPAL_FARM_OUT="$OPAL_FARM_OUT/core" bash OpalCore/build.sh)"
OPAL_CEF=1 OPAL_UNIVERSAL=0 OPAL_CEF_HELPER="$CORE_APP/Contents/MacOS/OpalCore" ./build.sh
ARTIFACT="$OPAL_FARM_OUT/$OPAL_TASK_NAME.app"
ditto 'build/Opal Dev.app' "$ARTIFACT"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$ARTIFACT/Contents/Info.plist")" = "$OPAL_TASK_NAME"
codesign --verify --deep --strict "$ARTIFACT"
export DRM_TEST_FILTER="$(python3 scripts/runs/tests_for.py Sources/Opal/SiteEngine.swift Sources/Opal/PageOwnership.swift Sources/Opal/ChromiumDRM.swift Sources/Opal/ChromiumDRMCookies.swift Sources/Opal/ChromiumDRMExtensions.swift Sources/Opal/ChromiumDRMExtensionScripts.swift Sources/Opal/ChromiumDRMExtensionRules.swift Sources/Opal/ChromiumDRMNavigation.swift Sources/Opal/ChromiumProcess.swift Sources/Opal/WebKitBrowser.swift Sources/Opal/ChromiumDRMBench.swift Sources/Opal/ChromiumPage.swift Sources/Opal/Tab.swift Sources/Opal/Bench.swift Tests/OpalTests/SiteEngineTests.swift Tests/OpalTests/TabEngineTests.swift Tests/OpalTests/ChromiumDRMTests.swift Tests/OpalTests/ChromiumDRMExtensionTests.swift Tests/OpalTests/ChromiumDRMNavigationTests.swift Tests/OpalTests/ChromiumPageTests.swift)"
printf '%s\n' "$DRM_TEST_FILTER" > "$OPAL_FARM_OUT/selected-tests.txt"
# Preserve the exact assembled app and continue independent runtime acceptance
# after a unit-harness failure. The final job still returns the test failure.
TEST_STATUS=0
bash evals/chromium-drm/tests.sh || TEST_STATUS=$?
printf '%s\n' "$TEST_STATUS" > "$OPAL_FARM_OUT/native-tests-exit.txt"
BRIDGE_STATUS=0
python3 -u evals/chromium-drm/native-probe.py --app "$ARTIFACT" --out "$OPAL_FARM_OUT/native-bridge" || BRIDGE_STATUS=$?
printf '%s\n' "$BRIDGE_STATUS" > "$OPAL_FARM_OUT/native-bridge-exit.txt"
if ! python3 -c 'from PIL import Image' >/dev/null 2>&1; then
  python3 -m pip install --disable-pip-version-check --target "$OPAL_FARM_OUT/python" Pillow
  export PYTHONPATH="$OPAL_FARM_OUT/python${PYTHONPATH:+:$PYTHONPATH}"
fi
python3 -u evals/chromium-drm/run.py --app "$ARTIFACT" --out "$OPAL_FARM_OUT/acceptance"
if (( TEST_STATUS != 0 )); then exit "$TEST_STATUS"; fi
exit "$BRIDGE_STATUS"
