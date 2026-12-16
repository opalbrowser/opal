# Sourced by the crash probes from the worktree root: builds OpalCore against
# the pinned release SDK (or OPAL_CEF_DIR) into $OPAL_FARM_OUT and sets APP.
: "${OPAL_FARM_OUT:?}"
if [ -z "${OPAL_CEF_DIR:-}" ]; then
  KEY="$(python3 -c 'import json; print(json.load(open("scripts/cef/release-sdk.json"))["sdkKey"])')"
  DIST="$(python3 -c 'import json; print(json.load(open("scripts/cef/release-sdk.json"))["distribution"])')"
  export OPAL_CEF_DIR="$HOME/.local/state/opal-spike-cef/owncef-sdk/$KEY/$DIST"
  if [ ! -f "$OPAL_CEF_DIR/opal-owncef.json" ]; then
    SOURCE="$(python3 -c 'import json; s=json.load(open("scripts/cef/release-sdk.json"))["source"]; print(s["host"]+":"+s["path"])')"
    mkdir -p "$OPAL_CEF_DIR"
    bash OpalCore/cef-patches/fetch-native-artifact.sh "$OPAL_CEF_DIR/" "$SOURCE/" || return 1
  fi
fi
export OPAL_CEF_API_VERSION=999999
export OPALCORE_BUILD_DIR="${OPALCORE_BUILD_DIR:-$HOME/.local/state/opal-spike-cef/crash-probe-core-$(basename "$(dirname "$OPAL_CEF_DIR")")}"
bash OpalCore/build.sh > "$OPAL_FARM_OUT/core-build.log" 2>&1 || { tail -40 "$OPAL_FARM_OUT/core-build.log"; return 1; }
APP="$(cat "$OPAL_FARM_OUT/app-path.txt")"
test -x "$APP/Contents/MacOS/OpalCore" || { echo "no OpalCore in $APP" >&2; return 1; }
echo "CEF $(dwarfdump --uuid "$APP/Contents/Frameworks/Chromium Embedded Framework.framework/Chromium Embedded Framework" | head -1)"
