#!/bin/bash
# OpalCore's wire under load, end to end: the production src/transport.mm in a
# fake helper (transport_fake.mm), against this tree's client: every test of
# OpalCore/Client, FlowControlTests and TransportOverflowTests among them. Then
# the same overflow test against BASE's client and transport, where it must
# end every page (transport_baseline.sh). Farm only, any Mac but main.
#   ./farm exec --name "..." -- bash OpalCore/tests/transport_flow.sh [BASE]
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${OPAL_FARM_OUT:?}"
[ "${OPAL_FARM_HOST:-}" != main ] || { echo 'Not on main' >&2; exit 2; }
BASE="${1:-97e3cb08af27397d4c5872397093e28bbc918c57}"
clang++ -std=c++20 -fobjc-arc -Wall -framework Foundation -framework CoreFoundation \
  OpalCore/tests/transport_fake.mm -o "$OPAL_FARM_OUT/transport-fake"
export OPAL_TRANSPORT_FAKE="$OPAL_FARM_OUT/transport-fake"
swift build --build-tests --package-path OpalCore/Client --scratch-path "$OPAL_FARM_OUT/client-build" 2>&1 | tee "$OPAL_FARM_OUT/client-build.log"
# The suite takes about a minute. A hang (once 22 min at 0% CPU, with no
# fake alive) is sampled into the job's output and ended, not waited out.
# NSUnbufferedIO shows each test as it runs instead of at exit.
NSUnbufferedIO=YES swift test --skip-build --package-path OpalCore/Client --scratch-path "$OPAL_FARM_OUT/client-build" > "$OPAL_FARM_OUT/client-tests.log" 2>&1 &
tests=$!
tail -f "$OPAL_FARM_OUT/client-tests.log" & follow=$!
limit="${TRANSPORT_TEST_LIMIT:-600}" waited=0
while kill -0 "$tests" 2>/dev/null && [ "$waited" -lt "$limit" ]; do sleep 5; waited=$((waited + 5)); done
if kill -0 "$tests" 2>/dev/null; then
  echo "FAIL: client tests still running after ${limit}s; sampling" >&2
  for pid in $(pgrep -f OpalCoreClientPackageTests.xctest || true); do sample "$pid" 5 -file "$OPAL_FARM_OUT/hang-$pid.txt" >/dev/null 2>&1 || true; done
  ps -axo pid,ppid,etime,%cpu,stat,command | grep -E 'xctest|transport-fake' | grep -v grep >&2 || true
  pkill -f OpalCoreClientPackageTests.xctest || true
fi
status=0; wait "$tests" || status=$?
kill "$follow" 2>/dev/null || true
[ "$status" -eq 0 ] || { echo "FAIL: client tests exit $status" >&2; exit 1; }
grep -q "Executed .* tests, with 0 failures" "$OPAL_FARM_OUT/client-tests.log"
if grep -q "skipped" "$OPAL_FARM_OUT/client-tests.log" && grep -q "Needs the transport fake" "$OPAL_FARM_OUT/client-tests.log"; then
  echo 'FAIL: flow tests were skipped' >&2; exit 1
fi
echo 'PASS this tree: client and transport under load'
bash OpalCore/tests/transport_baseline.sh "$BASE"
