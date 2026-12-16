#!/bin/bash
# Where is the provisioning profile a release is signed for iCloud with?
#
#   scripts/opal/release-profile.sh     prints its absolute path, or exits 1
#
# OPAL_PROVISION_PROFILE names one; otherwise opal.provisionprofile in this
# checkout, then in the main checkout. The file is git-ignored, so a
# worktree has none of its own: releases built in worktrees went out
# without iCloud from 0.10.2 to 0.19.2 for want of this.
# scripts/opal/release.sh builds with what this prints
# (docs/ICLOUD-PROVISIONING.md).
set -euo pipefail
cd "$(dirname "$0")/../.."
if [ -n "${OPAL_PROVISION_PROFILE:-}" ]; then
  if [ ! -f "$OPAL_PROVISION_PROFILE" ]; then
    echo "OPAL_PROVISION_PROFILE names a file that is not there: a release is signed for iCloud (docs/ICLOUD-PROVISIONING.md). Nothing was built" >&2
    exit 1
  fi
  echo "$(cd "$(dirname "$OPAL_PROVISION_PROFILE")" && pwd)/$(basename "$OPAL_PROVISION_PROFILE")"
  exit 0
fi
if [ -f opal.provisionprofile ]; then
  echo "$PWD/opal.provisionprofile"
  exit 0
fi
common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
if [ -n "$common" ] && [ -f "$common/../opal.provisionprofile" ]; then
  echo "$(cd "$common/.." && pwd)/opal.provisionprofile"
  exit 0
fi
echo "no opal.provisionprofile here or in the main checkout: a release is signed for iCloud (docs/ICLOUD-PROVISIONING.md). Nothing was built" >&2
exit 1
