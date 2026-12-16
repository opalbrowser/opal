#!/bin/bash
# Farm only. Compile the merged helper/app unsigned, then the mapped tests.
set -euo pipefail
cd "$(dirname "$0")/../.."
export OPAL_FARM_JOB="${OPAL_FARM_JOB:-drm-merge-compile}"
mkdir -p "$OPAL_FARM_OUT/core"
CORE_APP="$(OPAL_FARM_OUT="$OPAL_FARM_OUT/core" bash OpalCore/build.sh)"
OPAL_SIGN_IDENTITY=- OPAL_CEF=1 OPAL_UNIVERSAL=0 OPAL_CEF_HELPER="$CORE_APP/Contents/MacOS/OpalCore" ./build.sh
export DRM_TEST_FILTER="$(python3 scripts/runs/tests_for.py Sources/Opal/ChromiumPage.swift Tests/OpalTests/ChromiumPageTests.swift OpalCore/Client/Sources/OpalCoreClient/Client.swift OpalCore/src/core.mm)"
printf '%s\n' "$DRM_TEST_FILTER" > "$OPAL_FARM_OUT/selected-tests.txt"
bash evals/chromium-drm/tests.sh
