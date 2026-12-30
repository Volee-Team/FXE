#!/bin/bash
# live-status.sh: what is actually true right now, asked of the live systems.
#
# Why (2026-10-16): the model's "still open" list said Tara's bank was not
# linked and no real charge had happened, both done in that same session
# (Alex: "you legit helped me connect the bank and do the first payment").
# The list was recalled, not re-derived: hard rule 12 applied to status as
# much as to test counts, and nothing enforced it. This script is the
# re-derivation. Run it before writing any status list; anything it cannot
# see (Stripe dashboard settings, Apple, people's replies) is reported with
# when it was last verified by hand, from docs/live-facts.md.
#
# Read-only everywhere. Uses the Supabase CLI's own token (macOS keychain) for
# one SELECT through the management API, and gh for GitHub. Prints no secrets.
set -u
cd "$(dirname "$0")/.." || exit 1
REF=$(sed -n 's#^ *supabaseUrl: "https://\([a-z0-9]*\)\..*#\1#p' web/club.js)   # this club's project
[ -n "$REF" ] || { echo "no project in web/club.js"; exit 2; }
curl() { command curl -m 20 "$@"; }   # a hung request must not hang the list
TOK=$(security find-generic-password -s "Supabase CLI" -w 2>/dev/null | sed 's/^go-keyring-base64://' | (base64 -d 2>/dev/null || cat))
q() {
  printf 'Authorization: Bearer %s\n' "$TOK" |
  curl -s -X POST "https://api.supabase.com/v1/projects/$REF/database/query" \
    -H @- -H "Content-Type: application/json" \
    -d "$(python3 -c 'import json,sys; print(json.dumps({"query": sys.argv[1]}))' "$1")"
}
behind=$(git fetch -q origin main 2>/dev/null; git rev-list --count HEAD..origin/main 2>/dev/null)
echo "══ Live status, $(date '+%Y-%m-%d %H:%M %Z') ══"
[ "${behind:-0}" -gt 0 ] && echo "   THIS FOLDER IS $behind COMMITS BEHIND main: docs/live-facts.md and the migration list below are old"
echo "   Any line reading (could not read) or missing its numbers is UNKNOWN. Say unknown, never the last value you remember."

echo "-- Hosted switches"
q "select key, case when key in ('payments_enabled','card_required') then value else (value <> '')::text end as v from public.app_settings where key in ('payments_enabled','payments_enabled_at','stripe_live_since','card_required') order by key" |
  python3 -c "import json,sys; [print(f\"   {r['key']}: {r['v']}\") for r in json.load(sys.stdin)]" 2>/dev/null || echo "   (could not read: is the CLI signed in?)"

echo "-- Money on hosted (live mode only)"
q "select count(*) filter (where kind<>'refund' and status='succeeded') as charged, count(*) filter (where kind='refund' and status='succeeded') as refunded, count(*) filter (where status='failed') as failed, count(*) filter (where status in ('pending','processing')) as waiting, coalesce(to_char(max(created_at) at time zone 'America/New_York','Mon DD HH12:MI AM'),'never') as last from public.payments where livemode is true" |
  python3 -c "import json,sys; r=json.load(sys.stdin)[0]; print(f\"   charges succeeded {r['charged']}, refunds {r['refunded']}, failed {r['failed']}, waiting {r['waiting']}, last {r['last']}\")" 2>/dev/null
# A charge with a Stripe id still at Processing after an hour is an outcome
# the webhook lost (2026-11-13: one sat a day until Tara noticed, because
# "waiting" above counted it as normal). Named here so the next one is seen
# by whoever runs this, not by her. A row with no id is stripe-charge's own
# sweep's business (it retries or holds it).
q "select count(*) as n, coalesce(string_agg(stripe_payment_intent_id, ' '), '') as ids from public.payments where status='processing' and coalesce(stripe_payment_intent_id, stripe_refund_id) is not null and first_attempted_at < now() - interval '1 hour'" |
  python3 -c "import json,sys; r=json.load(sys.stdin)[0]; print(f\"   STUCK at Processing over an hour with a Stripe id: {r['n']} ({r['ids']}); see Stripe's event and resend it\" if r['n'] else '   none stuck at Processing')" 2>/dev/null
q "select count(*) filter (where card_last4 is not null and deleted_at is null) as cards, count(*) filter (where deleted_at is null and role::text='member') as members from public.accounts" |
  python3 -c "import json,sys; r=json.load(sys.stdin)[0]; print(f\"   members {r['members']}, with a saved card {r['cards']}\")" 2>/dev/null

# Push delivery (2026-10-21): a key set on hosted is not a push delivered.
# Every push had failed BadEnvironmentKeyInToken for 17 days and no status
# list showed it, because none of them asked the notifications table.
echo "-- Push on hosted (last 14 days)"
q "select count(*) as total, count(delivered_at) as delivered, count(delivery_error) as errored, coalesce(string_agg(distinct delivery_error, ', '),'') as errors, coalesce(to_char(max(delivered_at) at time zone 'America/New_York','Mon DD HH12:MI AM'),'never') as last_ok, (select count(*) from public.devices) as devices from public.notifications where created_at > now() - interval '14 days'" |
  python3 -c "import json,sys; r=json.load(sys.stdin)[0]; w='' if r['errored']==0 or r['delivered']>0 else '   PUSH IS NOT WORKING: '+r['errors']+'\n'; print(f\"{w}   sent {r['total']}, delivered {r['delivered']}, failed {r['errored']} ({r['errors'] or 'none'}), last delivered {r['last_ok']}, devices {r['devices']}\")" 2>/dev/null

echo "-- Stripe secrets on hosted (last changed)"
printf 'Authorization: Bearer %s\n' "$TOK" |
  curl -s "https://api.supabase.com/v1/projects/$REF/secrets" -H @- |
  python3 -c "
import json,sys
for s in json.load(sys.stdin):
    if s.get('name','').startswith('STRIPE'): print('  ', s['name'], s.get('updated_at','?')[:16])" 2>/dev/null

echo "-- Migrations (local vs hosted)"
# Asked of the ledger itself. `supabase migration list --linked` hung for over
# two minutes on "Initialising login role" (2026-12-23) and then read as
# "could not read", so the list it feeds went out without this line.
q "select version from supabase_migrations.schema_migrations" | python3 -c '
import json,os,re,sys
try:
    there={r["version"] for r in json.load(sys.stdin)}
    here={m.group(1) for f in os.listdir("supabase/migrations") if (m:=re.match(r"(\d{14})_",f))}
    if not there: raise ValueError
    print("   %d of %d paired" % (len(here & there), len(here | there)))
    if here-there: print("   in this folder, not on hosted:", " ".join(sorted(here-there)))
    if there-here: print("   on hosted, not in this folder (old folder, or pushed before merge):", " ".join(sorted(there-here)))
except Exception: print("   (could not read)")'

echo "-- Grants on hosted vs a fresh build (scripts/check-hosted-grants.sh)"
bash scripts/check-hosted-grants.sh 2>&1 | grep -v "^   hosted [0-9]* grant lines"

echo "-- Edge functions (hosted vs main)"
bash scripts/check-functions-deployed.sh

echo "-- GitHub"
gh pr list --state open --json number,title,isDraft -q '.[] | "   #\(.number)\(if .isDraft then " (draft)" else "" end) \(.title)"' 2>/dev/null
echo "   newest tags: $(git tag -l 'v*' --sort=-creatordate | head -3 | tr '\n' ' ')"
echo "   tara-answers issues open: $(gh issue list --label tara-answers --state open --json number -q 'length' 2>/dev/null)"

# When the watches last ran (2026-12-27): "every 15 minutes" was really every
# five hours for months, all green, so nobody saw it. A green run says nothing
# about the runs that never happened.
echo "-- Watches on GitHub (last run by itself; late means more than twice its real pace)"
for w in sign-up-times-watch:12 production-watch:12 review-watch:16 hosted-watch:48 backup:48 doc-dates:48 main-watch:24; do
  # main-watch starts after other runs, never on a clock.
  ev=schedule; [ "${w%:*}" = main-watch ] && ev=workflow_run
  gh run list --workflow "${w%:*}.yml" --event "$ev" -L 1 --json createdAt,conclusion 2>/dev/null |
    python3 scripts/watch_age.py "${w%:*}" "${w#*:}"
done

echo "-- Verified by hand (docs/live-facts.md; re-check anything older than a few days)"
sed -n '/^| Fact/,$p' docs/live-facts.md 2>/dev/null | tail -n +3 | sed 's/^/   /'
