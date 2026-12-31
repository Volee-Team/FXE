#!/usr/bin/env bash
# deploy-web.sh: deploy web/ to Vercel production and PROVE it landed.
#
# Three times (2026-09-12, 2026-09-21, 2026-09-22) `vercel --prod` printed
# nothing and changed nothing, and the second run took. A deploy that is not
# verified by fetching the live page is a hope. This script deploys, compares
# the live site with the working tree, and deploys once more if they differ.
#
#   bash scripts/deploy-web.sh
set -u
cd "$(dirname "$0")/../web" || exit 2
SITE=$(sed -n 's/^ *site: "\(.*\)",$/\1/p' club.js)   # this club's site
[ -n "$SITE" ] || { echo "no site in web/club.js"; exit 2; }
# A fingerprint has to change whenever the content does (2026-09-27: a check
# of two values passed over an old page). Vercel serves static files byte for
# byte, so compare the md5 of every page and stylesheet with the working tree,
# and confirm the files .vercelignore keeps out are really out.
md5of() { if command -v md5 >/dev/null; then md5 -q "$1"; else md5sum "$1" | cut -d' ' -f1; fi; }
# 2026-09-27: every script and stylesheet, not a list of names, and web/vendor
# (supabase-js, scripts/vendor-supabase-js.sh), which the pages now import
# instead of esm.sh. A module that is stale on the live site breaks the page
# as surely as a stale page does.
check() {
  local f live
  for f in *.html app/*.html app/*.js play/*.html play/*.js play/*.css *.css *.js *.svg *.png vendor/*; do
    [ -f "$f" ] || continue
    live=$(curl -s "$SITE/$f" -o /tmp/deploy-live-check && md5of /tmp/deploy-live-check)
    if [ "$live" != "$(md5of "$f")" ]; then echo "  live $f differs from the working tree"; return 1; fi
  done
  # /app (the QR code) and /play (the members' site) are folders whose pages
  # load ./target.js, ./play.js and ./play.css. Without the trailing slash a
  # browser resolves those against the site root and gets 404s: /play showed
  # only a bare logo and /app could never forward (2026-10-25, Alex's
  # screenshot). The old check asked only for a 200 from /app, which the
  # broken page also gave. Now each must redirect to its slash form
  # (web/vercel.json) and that form must answer 200.
  local p loc
  for p in app play; do
    loc=$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' "$SITE/$p")
    case "$loc" in 30[178]\ "$SITE/$p/") ;; *) echo "  $SITE/$p answers '$loc', not a redirect to /$p/: its scripts would 404"; return 1;; esac
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "$SITE/$p/")" != "200" ]; then echo "  $SITE/$p/ does not answer 200"; return 1; fi
  done
  # privacy.html is published since Tara approved it (2026-09-27); it is
  # compared above like every other page. Test tooling must stay out.
  for f in tests/admin.spec.mjs playwright.config.mjs package.json package-lock.json README.md; do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "$SITE/$f")" != "404" ]; then echo "  $f is live but .vercelignore keeps it out"; return 1; fi
  done
  # No other site may show these pages in a frame (web/vercel.json).
  for f in index.html play/ reset.html; do
    curl -sI "$SITE/$f" | grep -qi "^content-security-policy:.*frame-ancestors 'none'" || { echo "  $SITE/$f can be framed: no frame-ancestors header"; return 1; }
  done
}
# The version this deploy is, for pages that are already open (web/fresh.js):
# a fingerprint of every published file, so deploying the same files again
# reloads nobody. Written for the deploy only, and put back whatever happens.
# check() then also proves that this very version is the one being served.
stamp() {
  local f sum list
  list=$(mktemp)
  sum=$(for f in *.html app/*.html app/*.js play/*.html play/*.js play/*.css *.css *.js *.svg *.png vendor/* vercel.json; do
    [ -f "$f" ] && [ "$f" != version.js ] && echo "$f $(md5of "$f")"
  done > "$list"; md5of "$list"); rm -f "$list"
  [ -n "$sum" ] && printf 'export const VERSION = "%s";\n' "$sum" > version.js
}
# From git, never from the file: a deploy killed half way leaves its own stamp.
trap 'was=$(git show HEAD:./version.js) && printf "%s\n" "$was" > version.js' EXIT
stamp || { echo "could not write web/version.js"; exit 1; }
[ "${1:-}" != --stamp-only ] || { cat version.js; exit 0; }
for attempt in 1 2; do
  echo "deploy attempt $attempt"
  # Non-interactive, with no stdin: on 2026-10-02 the CLI sat for 25
  # minutes on a prompt nobody could see; with CI=1 and stdin closed it
  # answered at once.
  # In GitHub Actions the token comes from the VERCEL_TOKEN secret
  # (.github/workflows/deploy-web.yml); on a laptop the CLI's own login.
  # A fixed version (2026-11-21): this runs with VERCEL_TOKEN, which can
  # publish the admin site. 65.12.1 is the version the 11-11 deploy used.
  CI=1 VERCEL_TELEMETRY_DISABLED=1 npx -y vercel@65.12.1 --prod --yes ${VERCEL_TOKEN:+--token "$VERCEL_TOKEN"} </dev/null > /tmp/vercel-deploy.log 2>&1
  sleep 8
  if check; then echo "live site matches the working tree byte for byte (every page incl. the privacy policy, the QR card, the court sheet and /app, every stylesheet, script and image, web/vendor; test tooling absent)"; exit 0; fi
  echo "live site does not match yet"
done
echo "DEPLOY NOT VERIFIED after two attempts; see /tmp/vercel-deploy.log"; exit 1
