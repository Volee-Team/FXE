#!/usr/bin/env bash
# hosted-smoke.sh: what a signed-out holder of the app's publishable key can
# reach on the HOSTED project. Read-only, no Docker, no credentials beyond the
# key that ships in the iOS binary and web/club.js.
#
# The probe suite proves the grant model on a throwaway Postgres. This is the
# same question asked of production: every base table, view and RPC must
# answer a signed-out caller with 401/403, never a 200 with rows. It is the
# one check that catches "the migration pushed but the grant did not" (the
# class of bug from 2026-08-13 and 2026-08-19).
#
# A 404 is NOT closed (changed 2026-09-27). PostgREST answers 404 PGRST202
# both for a function that does not exist and for one called with the wrong
# argument names, with the same body, so calling every function with '{}'
# made "missing on hosted" indistinguishable from "refused". Each function is
# now called with its real argument names (placeholder values), so 404 means
# the object is not on hosted, and that is a failure: a migration that did
# not reach production is exactly what this script exists to catch.
#
#   bash scripts/hosted-smoke.sh              # against amnaxvznkadkgzdxzegw
#
# Exit 1 on any 200. Prints one line per target.
set -u
CLUB="$(dirname "$0")/../web/club.js"   # this club's addresses (scripts/apply-club.py)
URL="${SUPABASE_URL:-$(sed -n 's/^ *supabaseUrl: "\(.*\)",$/\1/p' "$CLUB")}"
KEY="${SUPABASE_ANON_KEY:-$(grep -o 'sb_publishable_[A-Za-z0-9_-]*' "$CLUB" | head -1)}"
{ [ -n "$KEY" ] && [ -n "$URL" ]; } || { echo "no address or publishable key found"; exit 2; }
# A wrong key answers 401 to everything, which reads as "closed": on 2026-12-30
# a branch that moved the key made every line below pass. A table that does
# not exist answers 404 only to a key that works.
code=$(command curl --retry 3 --retry-delay 1 --retry-all-errors --max-time 30 -s -o /dev/null -w '%{http_code}' "$URL/rest/v1/zz_no_such_table?limit=1" -H "apikey: $KEY" -H "Authorization: Bearer $KEY")
[ "$code" = 404 ] || { echo "FAIL: the key or the address is wrong (a table that does not exist answered $code, not 404), so nothing was checked"; exit 2; }

# Every table and view in public; check-doc-inventory.sh fails when this and the
# schema disagree.
RELATIONS="clinics registrations players accounts player_notes clinic_templates payments devices notifications app_settings waivers waiver_acceptances card_consents review_links review_responses reset_links_issued calendar_feeds app_link_visits app_diagnostics admin_settings late_requests clinic_messages clinic_message_recipients news_posts news_reads clinics_public my_registrations my_clinic_messages my_news my_past_clinics clinics_admin templates_admin registrations_admin payments_ledger revenue_by_clinic app_versions clinic_guests clinic_round_spots court_blocks court_bookings court_hours court_testers courts junior_dropins junior_programs junior_session_absences junior_session_no_shows junior_session_signups junior_session_skips junior_sessions junior_waiver_acceptances junior_walkins level_approvals message_templates program_approvals revenue_by_segment"
EDGE="delete-account stripe-charge stripe-setup-intent push admin-reset-link stripe-payouts clinic-photo-upload clinic-photo-purge"
# Edge functions that take no JWT on purpose, each with its own credential and
# a refusal that is not 401: review-submit (the link token; 400/404 without
# one) and stripe-webhook (Stripe's signature; 400 bad_signature, checked below).
# review-submit's closedness is checked by its own harness. check-doc-inventory.sh
# requires every function directory to be in EDGE or here. calendar-feed
# (decision 0029) has no JWT either: its check is its own block below.
EDGE_EXEMPT="review-submit stripe-webhook calendar-feed app-visit"
# Called from the web admin or the members' website in a browser, so they
# need CORS (_shared/cors.ts).
BROWSER_EDGE="review-submit stripe-charge admin-reset-link stripe-payouts stripe-setup-intent delete-account clinic-photo-upload"

# A pull request's own new functions cannot be on hosted yet: hosted is pushed
# after the merge (CLAUDE.md, gate.sh), so until 2026-12-10 every PR adding a
# function stayed red here until it was pushed before merge with
# FXE_PUSH_BEFORE_MERGE (#192 on 12-09, #193 on 12-10). probes.yml sets
# SMOKE_BASE_REF to the PR's base, or to origin/main on a push to any other
# branch; a function, table or view created in a migration file the branch adds
# then reads PENDING on a 404 and does not fail. Unset (a push to main, the daily
# hosted-watch, by hand) every 404 fails as before, so a merged migration
# nobody pushed turns main red until it is pushed. A new edge function still
# needs its deploy before the merge.
PENDING=" "
if [ -n "${SMOKE_BASE_REF:-}" ]; then
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    for made in $(grep -oiE 'create +(or +replace +)?(function|view|table( +if +not +exists)?) +public\.[a-z0-9_]+' "$m" | sed -E 's/.*public\.//' | tr 'A-Z' 'a-z'); do
      PENDING="$PENDING$made "
    done
  done <<< "$(git diff --name-only --diff-filter=A "$SMOKE_BASE_REF...HEAD" -- supabase/migrations)"
  echo "pending (new in this PR): ${PENDING# }"
fi

# No answer (a dropped line, a 429, a gateway's 5xx) is asked again, three times;
# an answer never is. About 350 single requests a run turned two pull requests
# red on 2026-12-28 for one of them.
curl() { command curl --retry 3 --retry-delay 1 --retry-all-errors --max-time 30 "$@"; }

bad=0; n=0
check() {  # kind name code
  n=$((n+1))
  if { [ "$1" = "rpc" ] || [ "$1" = "relation" ]; } && [ "$3" = "404" ] && [ "${PENDING#* $2 }" != "$PENDING" ]; then
    printf 'PENDING %-11s %-28s %s (new in this PR; pushed after merge)\n' "$1" "$2" "$3"; return
  fi
  case "$3" in
    401|403) printf 'closed %-12s %-28s %s\n' "$1" "$2" "$3" ;;
    406) if [ "$1" = "net-schema" ]; then printf 'closed %-12s %-28s %s\n' "$1" "$2" "$3"
         else printf 'ODD    %-12s %-28s %s\n' "$1" "$2" "$3"; bad=$((bad+1)); fi ;;
    404) printf 'MISSING %-11s %-28s %s (not on hosted, or its arguments here are stale)\n' "$1" "$2" "$3"; bad=$((bad+1)) ;;
    200) printf 'OPEN   %-12s %-28s %s\n' "$1" "$2" "$3"; bad=$((bad+1)) ;;
    *)   printf 'ODD    %-12s %-28s %s\n' "$1" "$2" "$3"; bad=$((bad+1)) ;;
  esac
}
for r in ${SMOKE_RELATIONS:-$RELATIONS}; do  # tests/smoke/pending.sh passes a short list
  code=$(curl -s -o /dev/null -w '%{http_code}' "$URL/rest/v1/$r?select=*&limit=1" -H "apikey: $KEY" -H "Authorization: Bearer $KEY")
  check relation "$r" "$code"
done
# Every callable function in public, with its real argument names and
# placeholder values, generated from the local schema by
# scripts/gen-smoke-functions.sh into scripts/hosted-smoke-functions.txt
# (2026-09-27; until then this was a hand-kept list that missed 35 of 81).
# check-doc-inventory.sh fails when the file and the schema disagree.
while IFS=$'\t' read -r f args; do
  [ -n "$f" ] || continue
  code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$URL/rest/v1/rpc/$f" -H "apikey: $KEY" -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" -d "$args")
  check rpc "$f" "$code"
done < "${SMOKE_FUNCTIONS:-$(dirname "$0")/hosted-smoke-functions.txt}"  # tests/smoke/pending.sh passes a short list
# The call build 9 makes, with two arguments (decision 0039 added an optional
# third). The generated list sends all three, so without this line a hosted
# register_for_clinic that lost its default would pass: 404 here means every
# phone on build 9 can no longer register.
n=$((n+1))
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$URL/rest/v1/rpc/register_for_clinic" -H "apikey: $KEY" -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" -d '{"p_clinic":"00000000-0000-0000-0000-000000000000","p_player":"00000000-0000-0000-0000-000000000000"}')
check rpc "register_for_clinic/2" "$code"
# The call the 1.1.0 app makes, with two arguments (decision 0066 added an
# optional note): 404 here means no 1.1.0 parent can ask for Junior Elite.
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$URL/rest/v1/rpc/request_program_approval" -H "apikey: $KEY" -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" -d '{"p_child":"00000000-0000-0000-0000-000000000000","p_program":"00000000-0000-0000-0000-000000000000"}')
check rpc "request_program_approval/2" "$code"
# The call the 1.0.x apps and the website make to send a clinic message,
# with the three arguments it had before photos (20261202000001 added
# p_photo_paths with a default). The generated list sends all four, so
# without this line a hosted function that lost the default would pass.
n=$((n+1))
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$URL/rest/v1/rpc/send_clinic_message" -H "apikey: $KEY" -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" -d '{"p_audience":"x","p_body":"x","p_clinic":"00000000-0000-0000-0000-000000000000"}')
check rpc "send_clinic_message/3" "$code"
for e in $EDGE; do
  code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$URL/functions/v1/$e" -H "apikey: $KEY" -H "Content-Type: application/json" -d '{}')
  check edge "$e" "$code"
done
# stripe-webhook: the only thing that learns a card was saved or a charge went
# through. Its own refusal of a bad signature proves it is deployed, that the
# gateway asks Stripe for no JWT, and that the signing secret is there. A
# redeploy without --no-verify-jwt answers 401 here, and to every Stripe event.
n=$((n+1))
hook=$(curl -s -w ' %{http_code}' -X POST "$URL/functions/v1/stripe-webhook" -H 'stripe-signature: t=1,v1=bad' -d '{}')
if [[ "$hook" == *bad_signature*" 400" ]]; then
  printf 'closed %-12s %-28s %s\n' edge stripe-webhook "400 (bad signature)"
else
  printf 'BROKEN %-12s %-28s %s (Stripe cannot report cards or charges)\n' edge stripe-webhook "${hook##* }"; bad=$((bad+1))
fi
# calendar-feed (decision 0029): a calendar app sends nothing but the URL,
# so the token in it is the credential. A made-up token must get the
# function's own refusal, a 404 with an EMPTY body; the gateway's 404 for a
# function that was never deployed carries a body ("Requested function was
# not found" on hosted, "Function not found" locally), so the body is what
# tells refused from missing. A 200 would be a feed served for a guess.
n=$((n+1))
feed_body=$(mktemp)
code=$(curl -s -o "$feed_body" -w '%{http_code}' "$URL/functions/v1/calendar-feed?t=$(printf '0%.0s' $(seq 64))")
if [ "$code" = "404" ] && [ ! -s "$feed_body" ]; then
  printf 'closed %-12s %-28s %s\n' edge calendar-feed "404 (unknown token)"
elif [ "$code" = "404" ]; then
  printf 'MISSING %-11s %-28s %s (not deployed: the 404 is the gateway'"'"'s, with a body)\n' edge calendar-feed "$code"; bad=$((bad+1))
else
  printf 'OPEN   %-12s %-28s %s (a made-up token must be 404)\n' edge calendar-feed "$code"; bad=$((bad+1))
fi
rm -f "$feed_body"
# app-visit (decision 0031): public on purpose, it counts an open of the app
# link and returns nothing. A GET must be refused by the function itself
# (405, empty body); the gateway's 404 for an undeployed function has a body.
n=$((n+1))
visit_body=$(mktemp)
code=$(curl -s -o "$visit_body" -w '%{http_code}' "$URL/functions/v1/app-visit")
if [ "$code" = "405" ] && [ ! -s "$visit_body" ]; then
  printf 'closed %-12s %-28s %s\n' edge app-visit "405 (counts only by POST, returns nothing)"
elif [ "$code" = "404" ]; then
  printf 'MISSING %-11s %-28s %s (not deployed)\n' edge app-visit "$code"; bad=$((bad+1))
else
  printf 'ODD    %-12s %-28s %s (a GET must be 405 with no body)\n' edge app-visit "$code"; bad=$((bad+1))
fi
rm -f "$visit_body"
# pg_net's schema (20260923000001). Its queue holds each push request's
# X-Push-Secret header until sent and grants PUBLIC everything; a migration
# cannot revoke that (supabase_admin owns it), so what keeps it closed is the
# API exposing only public and graphql_public. PostgREST answers 406 PGRST106.
code=$(curl -s -o /dev/null -w '%{http_code}' "$URL/rest/v1/http_request_queue?select=*&limit=1" -H "apikey: $KEY" -H "Authorization: Bearer $KEY" -H "Accept-Profile: net")
check net-schema http_request_queue "$code"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$URL/rest/v1/rpc/http_post" -H "apikey: $KEY" -H "Authorization: Bearer $KEY" -H "Content-Profile: net" -H "Content-Type: application/json" -d '{"url":"https://example.invalid"}')
check net-schema http_post "$code"
# The functions the web admin calls from the browser must answer the
# preflight with the admin site's origin, or the browser never sends the call.
# Locally the gateway answers preflights itself, so only hosted can go red here
# (2026-09-27: stripe-charge answered 405 with no header, so Charge clinic on
# the web would have queued fees that never reached Stripe).
ADMIN_ORIGIN=$(sed -n 's/^ *site: "\(.*\)",$/\1/p' "$CLUB")
for e in $BROWSER_EDGE; do
  n=$((n+1))
  # The status matters as much as the header: hosted's gateway answers a
  # function that does not exist with 404 AND "allow-origin: *", so a check on
  # the header alone passes for a function that was never deployed.
  head=$(curl -s -o /dev/null -D - -X OPTIONS "$URL/functions/v1/$e" -H "Origin: $ADMIN_ORIGIN" \
          -H "Access-Control-Request-Method: POST" -H "Access-Control-Request-Headers: authorization,apikey,content-type,x-client-info" | tr -d '\r')
  status=$(echo "$head" | awk 'NR==1{print $2}')
  allow=$(echo "$head" | awk -F': ' 'tolower($1)=="access-control-allow-origin"{print $2}')
  if { [ "$status" = "200" ] || [ "$status" = "204" ]; } && { [ "$allow" = "$ADMIN_ORIGIN" ] || [ "$allow" = "*" ]; }; then
    printf 'cors   %-12s %-28s allows the admin site\n' edge "$e"
  else
    printf 'NOCORS %-12s %-28s preflight from the admin site: http %s, allow-origin "%s" (the browser will refuse every call)\n' edge "$e" "$status" "$allow"; bad=$((bad+1))
  fi
done
echo "checked $n targets, $bad open, missing or odd to a signed-out caller"
[ "$bad" = "0" ]
