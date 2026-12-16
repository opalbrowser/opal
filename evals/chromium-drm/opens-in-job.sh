#!/bin/bash
# Farm only. Opens in (mockup B): build the real signed app with CEF, run the
# focused native tests, then every state of the panel and menu in light and
# dark with ScreenCaptureKit pictures. No account, no release.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p "$OPAL_FARM_OUT/core"
CORE_APP="$(OPAL_FARM_OUT="$OPAL_FARM_OUT/core" bash OpalCore/build.sh)"
OPAL_CEF=1 OPAL_UNIVERSAL=0 OPAL_CEF_HELPER="$CORE_APP/Contents/MacOS/OpalCore" ./build.sh
ARTIFACT="$OPAL_FARM_OUT/$OPAL_TASK_NAME.app"
ditto 'build/Opal Dev.app' "$ARTIFACT"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$ARTIFACT/Contents/Info.plist")" = "$OPAL_TASK_NAME"
codesign --verify --deep --strict "$ARTIFACT"
export DRM_TEST_FILTER='TabEngineTests|SiteEngineTests|ChromiumDRMTests|ChromiumDRMNavigationTests'
TEST_STATUS=0
bash evals/chromium-drm/tests.sh || TEST_STATUS=$?
printf '%s\n' "$TEST_STATUS" > "$OPAL_FARM_OUT/native-tests-exit.txt"
if ! python3 -c 'from PIL import Image' >/dev/null 2>&1; then
  python3 -m pip install --disable-pip-version-check --target "$OPAL_FARM_OUT/python" Pillow
  export PYTHONPATH="$OPAL_FARM_OUT/python${PYTHONPATH:+:$PYTHONPATH}"
fi
if ! python3 -c 'import ScreenCaptureKit' >/dev/null 2>&1; then
  BRIDGE_VERSION="$(python3 -c 'import objc; print(objc.__version__)')"
  python3 -m pip install --disable-pip-version-check --no-deps --target "$OPAL_FARM_OUT/python" "pyobjc-framework-ScreenCaptureKit==$BRIDGE_VERSION"
  export PYTHONPATH="$OPAL_FARM_OUT/python${PYTHONPATH:+:$PYTHONPATH}"
fi
PROBE_STATUS=0
python3 -u evals/chromium-drm/opens_in.py --app "$ARTIFACT" --out "$OPAL_FARM_OUT/opens-in" || PROBE_STATUS=$?
if (( TEST_STATUS != 0 )); then exit "$TEST_STATUS"; fi
exit "$PROBE_STATUS"
