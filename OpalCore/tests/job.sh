#!/bin/bash
# Submit with --display --needs capture, pinned off the user's Mac.
set -euo pipefail
cd "$(dirname "$0")/../.."
bash OpalCore/build.sh 2>&1 | tee "$OPAL_FARM_OUT/build.log"
APP="$(cat "$OPAL_FARM_OUT/app-path.txt")"
test -x "$APP/Contents/MacOS/OpalCore"
lockf -k -s "${OPAL_BUILD_LOCK:-/tmp/opal-build.lock}" clang++ -std=c++20 -fobjc-arc -framework Cocoa -framework QuartzCore \
  OpalCore/tests/layer_host.mm -o "$OPAL_FARM_OUT/layer-host"
swift test --package-path OpalCore/Client --scratch-path "$OPAL_FARM_OUT/swift" 2>&1 | tee "$OPAL_FARM_OUT/swift-tests.log"
SWIFT_BIN="$(swift build --package-path OpalCore/Client --scratch-path "$OPAL_FARM_OUT/swift" --show-bin-path)"
python3 -u OpalCore/tests/run.py --app "$APP" --probe "$SWIFT_BIN/OpalCoreProbe" \
  --host "$OPAL_FARM_OUT/layer-host" --out "$OPAL_FARM_OUT/run"
