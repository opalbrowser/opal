#!/bin/bash
# Save to Drive in Chrome's PDF viewer, against the pinned release SDK
# (pdf_save_to_drive.py, crash report 1524). Exit 0: OpalCore survived;
# 1 on an SDK without cef-patches/0108.
set -uo pipefail
cd "$(dirname "$0")/../.."
source OpalCore/tests/release_core_app.sh || exit 1
python3 -u OpalCore/tests/pdf_save_to_drive.py "$APP/Contents/MacOS/OpalCore"
