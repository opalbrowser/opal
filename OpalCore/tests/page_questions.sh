#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
clang++ -std=c++20 -fobjc-arc -framework Foundation -I OpalCore/tests/fakes \
  OpalCore/tests/page_questions_test.mm -o "$OPAL_FARM_OUT/page-questions-test"
"$OPAL_FARM_OUT/page-questions-test"
