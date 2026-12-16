#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
base=${1:?main commit required}
out=${OPAL_FARM_OUT:?run through farm}
task_python=${OPAL_TEST_PYTHON:-$(command -v python3)}
./build.sh 2>&1 | tee "$out/candidate-build.log"
ditto "build/Opal Dev.app" "$out/${OPAL_TASK_NAME}.app"
bash scripts/runs/rev_app.sh "$base" "$out/main-base.app" 2>&1 | tee "$out/base-build.log"
"$task_python" -u evals/golden/action_menu_material.py --base-app "$out/main-base.app" --app "$out/${OPAL_TASK_NAME}.app" --out "$out/menu-material" 2>&1 | tee "$out/proof.log"
