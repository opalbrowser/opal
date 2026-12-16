#!/bin/bash
# Reopen this investigation's exact compiled before/after artifacts.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${OPAL_FARM_OUT:?}"
for variant in before after; do
  if [ "$variant" = before ]; then
    JOB=fb3e295b29d14733; COPY=cef-zip-baseline
  else
    JOB=60109d5317674c65; COPY=cef-zip-app
  fi
  APP="/Users/m1/.local/state/opal-farm/work/fast-apps/farm-$JOB/out/DevTools crash guard.app"
  if [ ! -x "$APP/Contents/MacOS/OpalCore" ]; then
    APP="$OPAL_FARM_OUT/$variant.app"
    mkdir -p "$APP"
    rsync -a -e 'ssh -o BatchMode=yes -o ConnectTimeout=20' "m4:/tmp/$COPY/" "$APP/"
  fi
  mkdir -p "$OPAL_FARM_OUT/$variant"
  shasum -a 256 "$APP/Contents/MacOS/OpalCore" > "$OPAL_FARM_OUT/$variant/helper-sha256.txt"
  if [ "$variant" = before ]; then
    OPAL_FARM_OUT="$OPAL_FARM_OUT/$variant" python3 OpalCore/tests/devtools_accelerator.py "$APP/Contents/MacOS/OpalCore" --expect-crash
  else
    OPAL_FARM_OUT="$OPAL_FARM_OUT/$variant" python3 OpalCore/tests/devtools_accelerator.py "$APP/Contents/MacOS/OpalCore"
  fi
done
