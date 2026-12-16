#!/bin/bash
# A release's notes on opalbrowser.com/release-notes, where the update feed
# and the sidebar's "What's new" send people (release.sh writes that address
# into the appcast). The page is built from website/src/lib/releases.ts.
#
#   scripts/opal/site-notes.sh url <version>      the address of that
#                                                 version's entry
#   scripts/opal/site-notes.sh check <version>    stops unless the list
#                                                 names the version
#   scripts/opal/site-notes.sh publish <version>  check, deploy the site to
#                                                 Vercel, and see the live
#                                                 page names the version.
#                                                 Run it only when the owner
#                                                 says: it changes the
#                                                 public site.
set -euo pipefail
cd "$(dirname "$0")/../.."

SITE="${OPAL_SITE:-https://opalbrowser.com}"
LIST=website/src/lib/releases.ts
verb="${1:-}"
version="${2:-}"
[ -n "$verb" ] && [ -n "$version" ] || { echo "usage: $0 url|check|publish <version>" >&2; exit 2; }
# The page's anchor for a version, as releaseId in releases.ts makes it.
id="v${version//./-}"

names() { grep -q "version: \"$version\"" "$LIST"; }

case "$verb" in
url)
  echo "$SITE/release-notes#$id"
  ;;
check)
  names || { echo "$LIST has no entry for $version: add it at the top, from the release's notes, before releasing" >&2; exit 1; }
  ;;
publish)
  names || { echo "$LIST has no entry for $version: the site was not deployed" >&2; exit 1; }
  [ -d website/node_modules ] || (cd website && pnpm install --frozen-lockfile)
  (cd website && pnpm run deploy:vercel)
  # The deploy answers before every edge has the new page: a few tries.
  # The download page names the file the button fetches, looked up on GitHub
  # by the deploy: it has to be this version's too.
  missing="$SITE/release-notes"
  for _ in 1 2 3 4 5 6; do
    if curl -fsS "$SITE/release-notes" | grep -q "id=\"$id\""; then
      missing="$SITE/download"
      if curl -fsS "$SITE/download" | grep -q "Opal-$version\.dmg"; then
        echo "site: $SITE/release-notes#$id"
        exit 0
      fi
    fi
    sleep 10
  done
  echo "$missing does not name $version yet: the site is not up to date" >&2
  exit 1
  ;;
*)
  echo "usage: $0 url|check|publish <version>" >&2
  exit 2
  ;;
esac
