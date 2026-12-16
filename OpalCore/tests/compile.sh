#!/bin/bash
# Compile proof can run in a non-display lane while pixel acceptance waits.
set -euo pipefail
cd "$(dirname "$0")/../.."
bash OpalCore/build.sh 2>&1 | tee "$OPAL_FARM_OUT/build.log"
lockf -k -s "${OPAL_BUILD_LOCK:-/tmp/opal-build.lock}" clang++ -std=c++20 -fobjc-arc -framework Cocoa -framework QuartzCore \
  OpalCore/tests/layer_host.mm -o "$OPAL_FARM_OUT/layer-host"
swift test --package-path OpalCore/Client --scratch-path "$OPAL_FARM_OUT/swift" 2>&1 | tee "$OPAL_FARM_OUT/swift-tests.log"
clang++ -std=c++20 -O1 OpalCore/tests/shield_engine_test.cc -o "$OPAL_FARM_OUT/shield-engine-test"
"$OPAL_FARM_OUT/shield-engine-test"
