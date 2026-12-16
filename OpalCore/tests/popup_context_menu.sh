#!/bin/bash
# A right click in an extension action popup that closes under its menu,
# against the pinned release SDK (cef-patches/popup-context-menu-probe.py).
# Crashes on an SDK without cef-patches/0105 (reports 1100-1539); clean with it.
# Submit with --display; OPAL_CEF_DIR picks another SDK.
set -uo pipefail
cd "$(dirname "$0")/../.."
: "${OPAL_FARM_OUT:?}"
source OpalCore/tests/release_core_app.sh || exit 1
lockf -k -s "${OPAL_BUILD_LOCK:-/tmp/opal-build.lock}" clang++ -std=c++20 -fobjc-arc \
  -framework Cocoa -framework QuartzCore OpalCore/tests/external_action_host.mm -o "$OPAL_FARM_OUT/external-action-host" || exit 1
python3 -u OpalCore/cef-patches/popup-context-menu-probe.py --app "$APP" --host "$OPAL_FARM_OUT/external-action-host"
