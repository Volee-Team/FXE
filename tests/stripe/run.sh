#!/bin/bash
# The payments pipeline, end to end, against Stripe's own mock server.
#
#   docker run -d --name stripe-mock --network supabase_network_FXE-Tennis stripe/stripe-mock
#   bash tests/stripe/make-env.sh > /tmp/mock.env
#   supabase functions serve --env-file /tmp/mock.env   (in another shell)
#   bash tests/stripe/run.sh
#
# Why this exists (2026-09-12): the three edge functions, the ledger RPCs, the
# webhook signature check and the paid-flag trigger had never run as one
# chain, because there is no Stripe account yet. stripe-mock answers every
# Stripe API call with spec-shaped data, so everything on OUR side of the wire
# can be proven now: the customer id lands on the account, the card summary
# is written only by a signed webhook, a charge goes pending -> processing ->
# succeeded and marks the registration paid, a refund unmarks it, a decline
# lands as failed with a reason, and an unsigned webhook changes nothing.
# What it cannot prove: Stripe's real behaviour (3DS, declines, real ids).
# That needs the test keys and a real test card.
#
# Added 2026-09-27 (MVP audit items 3, 4, 11): Stripe's livemode flag on the
# ledger and test-mode money kept out of the Paid flag and the board report;
# an early webhook attached by metadata; a stuck row swept back and retried
# under its own key; a dropped connection retried instead of failed; a
# customer Stripe no longer has (the sandbox-to-live swap) treated as none by
# both functions; a deleted account never charged, and delete-account
# removing the Stripe customer. stripe-mock always answers livemode false, and
# the harness signs its own events, so it plays either of Stripe's modes. The
# error rule itself (decline, idempotency, 5xx, timeout), which the mock can
# never produce, is pinned with the SDK's own error objects in
# tests/stripe/errors.test.ts, run at the end (needs deno).
#
# Added 2026-09-28 (Payouts and disputes): stripe-payouts answers an admin
# with Stripe's balance and payouts, refuses a member and a signed-out caller,
# and passes on nothing but the four fields of a payout; charge.dispute.*
# events land on the fee their PaymentIntent names and nowhere else, with
# what Stripe withdrew read from the dispute's balance transactions, a replay
# changes nothing, and a late update never reopens a decided dispute. The
# not-connected answer (503) needs a server with no key, so it is checked by
# hand and by the browser test's route, not here.
#
# Added 2026-09-28 (decision 0024, questions 78 and 83; 20260928700001): a
# card Stripe declines blocks registering until a card is saved again or a
# later charge goes through, and the path that decides it is this one: the
# signed webhook's payment_failed and succeeded on the ledger, and its
# setup_intent.succeeded on the card. Checks in sections 5, 9, 10 and 11 say
# what is NOT a decline (a hold, a dropped connection, our own refusal);
# section 16 walks the whole thing, including Tara's Resolved, which clears
# her list and does not unblock the player.
#
# The dropped-connection check stops and restarts the mock container
# ($STRIPE_MOCK_CONTAINER, default stripe-mock, as in CI). Running the mock as
# the Homebrew binary instead, set STRIPE_MOCK_CONTAINER= (empty) to skip it.
#
# Prints one PASS/FAIL line per check, like the SQL probes.

set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1

API=${FXE_API_URL:-http://127.0.0.1:54321}
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
WHSEC=${STRIPE_WEBHOOK_SECRET:-whsec_stripe_mock_only}
ANON=$(supabase status -o env 2>/dev/null | grep '^ANON_KEY' | cut -d= -f2 | tr -d '"')
TARA=11111111-1111-1111-1111-111111111111
MARIA=22222222-2222-2222-2222-222222222222
MARIA_P=a0000000-0000-0000-0000-000000000001
KEN=33333333-3333-3333-3333-333333333333;   KEN_P=a0000000-0000-0000-0000-000000000002
ROB=44444444-4444-4444-4444-444444444444;   ROB_P=a0000000-0000-0000-0000-000000000003
DANA=66666666-6666-6666-6666-666666666666;  DANA_P=a0000000-0000-0000-0000-000000000004
PRIYA=55555555-5555-5555-5555-555555555555; PRIYA_P=a0000000-0000-0000-0000-000000000005
CLINIC=d0000000-0000-0000-0000-000000000002
CLINIC3=d0000000-0000-0000-0000-000000000003
CLINIC4=d0000000-0000-0000-0000-000000000004
MOCK=${STRIPE_MOCK_CONTAINER-stripe-mock}
HARNESS_PEOPLE="'$MARIA','$KEN','$ROB','$DANA','$PRIYA'"

FAILED=0
check() { # name expected actual
  if [ "$2" = "$3" ]; then echo "  PASS  $1"; else echo "  FAIL  $1 (expected '$2', got '$3')"; FAILED=1; fi
}
sql() { docker exec "$DB" psql -U postgres -d postgres -Atc "$1"; }
jwt() { curl -s "$API/auth/v1/token?grant_type=password" -H "apikey: $ANON" -H "Content-Type: application/json" \
          -d "{\"email\":\"$1\",\"password\":\"password\"}" | python3 -c "import sys,json;print(json.load(sys.stdin).get('access_token',''))"; }
fn() { # name jwt body
  curl -s -X POST "$API/functions/v1/$1" -H "Authorization: Bearer $2" -H "apikey: $ANON" -H "Content-Type: application/json" -d "$3"; }
rpc() { # name jwt body
  curl -s -X POST "$API/rest/v1/rpc/$1" -H "apikey: $ANON" -H "Authorization: Bearer $2" -H "Content-Type: application/json" -d "$3"; }
field() { python3 -c "
import sys,json
try: d=json.load(sys.stdin); print(d$1 if d else '')
except Exception: print('')"; }
# Stripe's signature scheme: t=<unix>,v1=hex(HMAC_SHA256(secret, "<unix>.<payload>")).
webhook() { # payload [secret]
  local secret=${2:-$WHSEC} ts payload sig
  ts=$(date +%s); payload="$1"
  sig=$(printf '%s.%s' "$ts" "$payload" | openssl dgst -sha256 -hmac "$secret" | sed 's/^.* //')
  curl -s -X POST "$API/functions/v1/stripe-webhook" -H "Content-Type: application/json" \
       -H "stripe-signature: t=$ts,v1=$sig" -d "$payload"; }
webhookcode() { # payload -> the HTTP status the webhook answered
  local ts sig
  ts=$(date +%s)
  sig=$(printf '%s.%s' "$ts" "$1" | openssl dgst -sha256 -hmac "$WHSEC" | sed 's/^.* //')
  curl -s -o /dev/null -w '%{http_code}' -X POST "$API/functions/v1/stripe-webhook" -H "Content-Type: application/json" \
       -H "stripe-signature: t=$ts,v1=$sig" -d "$1"; }
event() { # type object-json [livemode, default true: the live path] [created, default now]
  echo "{\"id\":\"evt_$RANDOM\",\"object\":\"event\",\"api_version\":\"2024-12-18.acacia\",\"created\":${4:-$(date +%s)},\"livemode\":${3:-true},\"type\":\"$1\",\"data\":{\"object\":$2}}"; }
fncode() { # name jwt-or-empty body -> "<http status> <error or ok>"
  local out
  if [ -n "$2" ]; then out=$(curl -s -w '\n%{http_code}' -X POST "$API/functions/v1/$1" -H "Authorization: Bearer $2" -H "apikey: $ANON" -H "Content-Type: application/json" -d "$3")
  else out=$(curl -s -w '\n%{http_code}' -X POST "$API/functions/v1/$1" -H "apikey: $ANON" -H "Content-Type: application/json" -d "$3"); fi
  echo "$(echo "$out" | tail -1) $(echo "$out" | sed '$d' | field ".get('error', 'ok')")"; }
reg() { # clinic player cents member minutes -> a You're In! registration id
  sql "with i as (insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes) values ('$1','$2','in','self',$3,$4,$5) returning id) select id from i"; }
card() { # account customer-id: a customer and a Visa ending 4242, as the webhook would leave them
  sql "update public.accounts set stripe_customer_id='$2', card_brand='visa', card_last4='4242', card_added_at=now() where id='$1'" >/dev/null; }
REGS=""   # every registration this harness makes, removed at the end
declined() { sql "select coalesce(card_decline_code,'NULL') from public.accounts where id='$1'"; }

if ! curl -s -o /dev/null "$API/functions/v1/stripe-webhook" -X POST; then
  echo "Edge functions are not being served. Run: bash tests/stripe/make-env.sh > /tmp/mock.env && supabase functions serve --env-file /tmp/mock.env"; exit 1
fi

echo "════ Stripe pipeline (stripe-mock) ════"
# Clean slate for exactly the fixtures this touches (Maria on the two seed
# clinics it uses, her card, the ledger); the same rows are removed at the end.
# Nothing else of Maria's is touched: on 2026-09-12 a broader delete here wiped
# a late cancel made by hand on the simulator while it was being looked at.
CLINIC2=d0000000-0000-0000-0000-000000000001
sql "delete from public.payments; update public.accounts set stripe_customer_id=null, card_brand=null, card_last4=null, card_added_at=null, deleted_at=null where id in ($HARNESS_PEOPLE); delete from public.registrations where player_id in ('$MARIA_P','$KEN_P','$ROB_P','$DANA_P','$PRIYA_P') and clinic_id in ('$CLINIC','$CLINIC2','$CLINIC3','$CLINIC4'); update public.app_settings set value='false' where key='payments_enabled'; delete from public.app_settings where key='stripe_live_since';" >/dev/null
# A decline left by an earlier run that stopped halfway (20260928700001). Its
# own statement: on a schema without the columns it fails alone.
sql "update public.accounts set card_declined_at=null, card_decline_code=null where id in ($HARNESS_PEOPLE)" >/dev/null 2>&1

MARIA_JWT=$(jwt maria@fxe.test); TARA_JWT=$(jwt tara@fxe.test)
check "signed in as Maria and Tara" "2" "$([ -n "$MARIA_JWT" ] && [ -n "$TARA_JWT" ] && echo 2)"

# ---- 0. The permission box (decision 0015 §7): no card setup without a
#         recorded consent to the current words. The server, not the screen.
sql "delete from public.card_consents where account_id='$MARIA'" >/dev/null
check "setup-intent refused without the permission" "card_consent_required" "$(fn stripe-setup-intent "$MARIA_JWT" '{}' | field "['error']")"
check "no customer created by the refused call" "" "$(sql "select coalesce(stripe_customer_id,'') from public.accounts where id='$MARIA'")"
curl -s -X POST "$API/rest/v1/rpc/record_card_consent" -H "apikey: $ANON" -H "Authorization: Bearer $MARIA_JWT" \
  -H "Content-Type: application/json" -d '{"p_app_version":"stripe harness"}' >/dev/null
check "consent recorded through the RPC" "1" "$(sql "select count(*) from public.card_consents where account_id='$MARIA'")"

# ---- 1. SetupIntent: customer created and stored, secret handed back, nothing charged
out=$(fn stripe-setup-intent "$MARIA_JWT" '{}')
check "setup-intent returns a client secret" "seti_" "$(echo "$out" | field "['setupIntentClientSecret'][:5]")"
CUS=$(sql "select stripe_customer_id from public.accounts where id='$MARIA'")
check "stripe customer id stored on the account" "cus_" "${CUS:0:4}"
out2=$(fn stripe-setup-intent "$MARIA_JWT" '{}')
check "second tap reuses the customer" "$CUS" "$(echo "$out2" | field "['customerId']")"
check "no card summary before the webhook" "" "$(sql "select coalesce(card_brand,'') from public.accounts where id='$MARIA'")"
check "anon cannot ask for a setup intent" "not_authenticated" "$(fn stripe-setup-intent "$ANON" '{}' | field "['error']")"

# ---- 2. Webhook writes the card summary, and only when signed
si="{\"id\":\"seti_1\",\"object\":\"setup_intent\",\"customer\":\"$CUS\",\"payment_method\":\"pm_card_visa\",\"status\":\"succeeded\",\"metadata\":{\"fxe_account_id\":\"harness\"}}"
check "unsigned webhook is rejected" "no_signature" "$(curl -s -X POST "$API/functions/v1/stripe-webhook" -d "$(event setup_intent.succeeded "$si")" | field "['error']")"
check "wrong secret is rejected" "bad_signature" "$(webhook "$(event setup_intent.succeeded "$si")" whsec_wrong | field "['error']")"
check "still no card after the bad ones" "" "$(sql "select coalesce(card_brand,'') from public.accounts where id='$MARIA'")"
# A setup this app did not start (no fxe_account_id: a bank account added in
# the Stripe dashboard, or a dashboard test event) is accepted and ignored.
si_foreign="{\"id\":\"seti_foreign\",\"object\":\"setup_intent\",\"customer\":\"$CUS\",\"payment_method\":\"pm_card_visa\",\"status\":\"succeeded\"}"
check "a setup the app did not start is accepted" "True" "$(webhook "$(event setup_intent.succeeded "$si_foreign")" | field "['received']")"
check "and leaves the card alone" "" "$(sql "select coalesce(card_brand,'') from public.accounts where id='$MARIA'")"
check "signed setup_intent.succeeded accepted" "True" "$(webhook "$(event setup_intent.succeeded "$si")" | field "['received']")"
check "card summary written by the webhook" "yes" "$(sql "select case when card_brand is not null and card_last4 ~ '^[0-9]{4}$' and card_added_at is not null then 'yes' else 'no' end from public.accounts where id='$MARIA'")"
check "and which PaymentMethod it is" "pm_card_visa" "$(sql "select coalesce(card_payment_method_id,'') from public.accounts where id='$MARIA'")"

# ---- 3. A charge: Tara's tap -> pending -> processing (Stripe id) -> webhook -> succeeded + paid
REG=$(sql "with i as (insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes) values ('$CLINIC','$MARIA_P','in','self',2200,true,90) returning id) select id from i")
sql "update public.app_settings set value='true' where key='payments_enabled'" >/dev/null
BODY="{\"p_registration\":\"$REG\",\"p_kind\":\"clinic_fee\"}"
PAY=$(rpc admin_charge_registration "$TARA_JWT" "$BODY" | field "['id']")
check "admin_charge_registration made a pending row" "pending 2200" "$(sql "select status||' '||amount_cents from public.payments where id='$PAY'")"
check "a player cannot run stripe-charge" "not_authorized" "$(fn stripe-charge "$MARIA_JWT" '{}' | field "['error']")"
out=$(fn stripe-charge "$TARA_JWT" '{}')
check "stripe-charge processed the row" "1" "$(echo "$out" | field "['processed']" | grep -c "$PAY")"
check "row is processing with a PaymentIntent id" "processing pi_" "$(sql "select status||' '||left(stripe_payment_intent_id,3) from public.payments where id='$PAY'")"
check "the first claim stamps first_attempted_at" "t" "$(sql "select first_attempted_at is not null from public.payments where id='$PAY'")"
# 20260927200001: Stripe's own livemode flag, which stripe-mock always answers false.
check "stripe-charge stores Stripe's livemode flag" "false" "$(sql "select coalesce(livemode::text,'NULL') from public.payments where id='$PAY'")"
check "a second stripe-charge finds nothing pending" "0" "$(fn stripe-charge "$TARA_JWT" '{}' | field "['processed']" | grep -c "$PAY")"
check "registration not paid before the webhook" "f" "$(sql "select paid from public.registrations where id='$REG'")"
PI=$(sql "select stripe_payment_intent_id from public.payments where id='$PAY'")
OBJ="{\"id\":\"$PI\",\"object\":\"payment_intent\",\"status\":\"succeeded\"}"
# A write that fails is not answered 200 (audit 2026-10-12): Stripe must send
# the event again, or the row sits at Processing for good. The ledger is made
# unwritable for the function's role, the event is refused with 500 and the row
# is unchanged; with the grant back, Stripe's retry lands it.
sql "revoke update on public.payments from service_role" >/dev/null
check "a failed ledger write answers 500, so Stripe retries" "500" "$(webhookcode "$(event payment_intent.succeeded "$OBJ")")"
check "and the row is untouched" "processing" "$(sql "select status from public.payments where id='$PAY'")"
sql "grant update on public.payments to service_role" >/dev/null
webhook "$(event payment_intent.succeeded "$OBJ")" >/dev/null
check "payment_intent.succeeded -> succeeded" "succeeded" "$(sql "select status from public.payments where id='$PAY'")"
check "the signed event's livemode is the one kept" "t" "$(sql "select livemode from public.payments where id='$PAY'")"
check "registration marked paid by the ledger" "t" "$(sql "select paid from public.registrations where id='$REG'")"
check "double tap is one fee" "already_charged" "$(rpc admin_charge_registration "$TARA_JWT" "$BODY" | field "['message']")"

# ---- 4. Refund: pending -> processing (refund id) -> webhook -> succeeded, paid flag cleared
BODY="{\"p_payment\":\"$PAY\"}"
REF=$(rpc admin_refund_payment "$TARA_JWT" "$BODY" | field "['id']")
check "admin_refund_payment made a pending refund" "refund pending 2200" "$(sql "select kind||' '||status||' '||amount_cents from public.payments where id='$REF'")"
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
check "refund row is processing with a refund id" "processing re_" "$(sql "select status||' '||left(stripe_refund_id,3) from public.payments where id='$REF'")"
RE=$(sql "select stripe_refund_id from public.payments where id='$REF'")
OBJ="{\"id\":\"$RE\",\"object\":\"refund\",\"status\":\"succeeded\"}"
webhook "$(event refund.updated "$OBJ")" >/dev/null
check "refund.updated -> succeeded" "succeeded" "$(sql "select status from public.payments where id='$REF'")"
check "registration unpaid after the refund" "f" "$(sql "select paid from public.registrations where id='$REG'")"

# ---- 5. A decline lands as failed with the reason, and the fee can be tried again
REG2=$(sql "with i as (insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes) values ('$CLINIC2','$MARIA_P','in','self',1800,true,60) returning id) select id from i")
BODY="{\"p_registration\":\"$REG2\",\"p_kind\":\"late_cancel\"}"
PAY2=$(rpc admin_charge_registration "$TARA_JWT" "$BODY" | field "['id']")
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
PI2=$(sql "select stripe_payment_intent_id from public.payments where id='$PAY2'")
# Stripe's shape for an NSF decline: code card_declined, decline_code the bank's reason.
OBJ="{\"id\":\"$PI2\",\"object\":\"payment_intent\",\"status\":\"requires_payment_method\",\"last_payment_error\":{\"type\":\"card_error\",\"code\":\"card_declined\",\"decline_code\":\"insufficient_funds\",\"message\":\"Your card was declined.\"}}"
webhook "$(event payment_intent.payment_failed "$OBJ")" >/dev/null
check "payment_failed -> failed with Stripe's reason" "failed Your card was declined." "$(sql "select status||' '||failure_reason from public.payments where id='$PAY2'")"
# 20260926000010: decline_code wins over code, so Tara reads "Insufficient funds (NSF)", not "Card declined".
check "payment_failed records the decline code" "insufficient_funds" "$(sql "select coalesce(failure_code,'NULL') from public.payments where id='$PAY2'")"
# 20260928700001: and marks the card on the account declined (decision 0024).
check "Stripe's decline marks the account's card declined" "insufficient_funds" "$(declined "$MARIA")"
# A PaymentIntent that failed and later went through (the cardholder fixed
# the card) must stop reading "Declined" on the Money tab.
OBJ="{\"id\":\"$PI2\",\"object\":\"payment_intent\",\"status\":\"succeeded\"}"
webhook "$(event payment_intent.succeeded "$OBJ")" >/dev/null
check "a later success clears the decline" "succeeded NULL" "$(sql "select status||' '||coalesce(failure_code,'NULL') from public.payments where id='$PAY2'")"
check "and unblocks the account" "NULL" "$(declined "$MARIA")"
# Put the fixture back to failed so the retry below has something to retry.
sql "update public.payments set status='failed' where id='$PAY2'" >/dev/null
check "a failed fee can be charged again" "pending" "$(rpc admin_charge_registration "$TARA_JWT" "$BODY" | field "['status']")"

# ---- 5b. A refund made in Stripe's dashboard (where refunds happen in v1,
#          Kat 2026-09-22) reaches the ledger, once, linked to its charge.
OBJ="{\"id\":\"ch_dash_probe\",\"object\":\"charge\",\"payment_intent\":\"$PI\",\"refunds\":{\"object\":\"list\",\"data\":[{\"id\":\"re_dash_probe\",\"object\":\"refund\",\"status\":\"succeeded\",\"amount\":500,\"currency\":\"usd\",\"payment_intent\":\"$PI\",\"metadata\":{}}]}}"
webhook "$(event charge.refunded "$OBJ")" >/dev/null
check "dashboard refund recorded against its charge" "refund 500 succeeded $PAY" "$(sql "select kind||' '||amount_cents||' '||status||' '||refunds_payment_id from public.payments where stripe_refund_id='re_dash_probe'")"
webhook "$(event charge.refunded "$OBJ")" >/dev/null
check "a redelivered dashboard refund is recorded once" "1" "$(sql "select count(*) from public.payments where stripe_refund_id='re_dash_probe'")"

# Two partial refunds in the dashboard that add up to the fee: the first
# leaves Paid alone, the one that finishes it clears it.
REG_P=$(reg "$CLINIC4" "$PRIYA_P" 2300 false 60)
PI_P="pi_parts_$RANDOM$RANDOM"
PAY_P=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status, livemode, stripe_payment_intent_id) values ('$REG_P','$PRIYA','clinic_fee',2300,'processing',true,'$PI_P') returning id) select id from i")
OBJ="{\"id\":\"$PI_P\",\"object\":\"payment_intent\",\"status\":\"succeeded\"}"
webhook "$(event payment_intent.succeeded "$OBJ")" >/dev/null
part() { echo "{\"id\":\"$1\",\"object\":\"refund\",\"status\":\"succeeded\",\"amount\":$2,\"currency\":\"usd\",\"payment_intent\":\"$PI_P\",\"metadata\":{}}"; }
webhook "$(event refund.updated "$(part re_part_1 1500)")" >/dev/null
check "a partial dashboard refund leaves Paid alone" "t" "$(sql "select paid from public.registrations where id='$REG_P'")"
webhook "$(event refund.updated "$(part re_part_2 800)")" >/dev/null
check "the partial refund that finishes the fee clears Paid" "f" "$(sql "select paid from public.registrations where id='$REG_P'")"
webhook "$(event refund.updated "$(part re_part_2 800)")" >/dev/null
check "both parts recorded, once each" "2 2300" "$(sql "select count(*)||' '||sum(amount_cents) from public.payments where refunds_payment_id='$PAY_P' and status='succeeded'")"
sql "delete from public.payments where refunds_payment_id='$PAY_P'; delete from public.payments where id='$PAY_P'; delete from public.registrations where id='$REG_P'" >/dev/null

# ---- 7. Test mode is not money (20260927200001, audit item 3). A sandbox
#         success is recorded as test mode, marks nobody paid, and the board
#         report does not count it; Tara still sees it listed before the switch.
REG_T=$(reg "$CLINIC3" "$MARIA_P" 1800 true 60); REGS="$REGS,'$REG_T'"
PAY_T=$(rpc admin_charge_registration "$TARA_JWT" "{\"p_registration\":\"$REG_T\",\"p_kind\":\"clinic_fee\"}" | field "['id']")
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
PI_T=$(sql "select stripe_payment_intent_id from public.payments where id='$PAY_T'")
# JSON goes into a variable first: bash 3.2 (macOS) brace-expands a quoted
# "{a,b}" inside "$(...)", which split these bodies in two on the first run.
OBJ="{\"id\":\"$PI_T\",\"object\":\"payment_intent\",\"status\":\"succeeded\"}"
webhook "$(event payment_intent.succeeded "$OBJ" false)" >/dev/null
check "a test-mode success is recorded as test mode" "succeeded false" "$(sql "select status||' '||livemode from public.payments where id='$PAY_T'")"
check "a test-mode fee marks nobody paid" "f" "$(sql "select paid from public.registrations where id='$REG_T'")"
DAY3=$(sql "select (starts_at at time zone 'America/New_York')::date from public.clinics where id='$CLINIC3'")
BODY="{\"p_from\":\"$DAY3\",\"p_to\":\"$DAY3\"}"
check "the board report counts no test-mode money" "0" "$(rpc admin_board_report_clinics "$TARA_JWT" "$BODY" | python3 -c "
import sys,json
try: print(sum(r['collected_cents'] for r in json.load(sys.stdin) if r['clinic_id']=='$CLINIC3'))
except Exception as e: print('error', e)")"
check "Tara still sees the test row before the switch" "false" "$(curl -s "$API/rest/v1/payments_ledger?id=eq.$PAY_T&select=livemode" -H "apikey: $ANON" -H "Authorization: Bearer $TARA_JWT" | field "[0]['livemode']" | tr 'TF' 'tf')"

# ---- 8. The early webhook (audit item 4): Stripe can call back before
#         stripe-charge has stored the PaymentIntent id. Matched by id alone the
#         event found no row, answered 200, and the charge sat in processing
#         for good. A PaymentIntent this app made names its row in metadata.
REG_E1=$(reg "$CLINIC3" "$KEN_P" 1800 true 60); REG_E2=$(reg "$CLINIC3" "$ROB_P" 2300 false 60); REGS="$REGS,'$REG_E1','$REG_E2'"
PAY_E1=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status) values ('$REG_E1','$KEN','clinic_fee',1800,'processing') returning id) select id from i")
PAY_E2=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status) values ('$REG_E2','$ROB','clinic_fee',2300,'processing') returning id) select id from i")
PI_E1="pi_early_$RANDOM$RANDOM"; PI_E2="pi_early_$RANDOM$RANDOM"
OBJ="{\"id\":\"$PI_E1\",\"object\":\"payment_intent\",\"status\":\"succeeded\",\"metadata\":{\"fxe_payment_id\":\"$PAY_E1\"}}"
webhook "$(event payment_intent.succeeded "$OBJ")" >/dev/null
check "an early success lands on the row its metadata names" "succeeded $PI_E1 true" "$(sql "select status||' '||coalesce(stripe_payment_intent_id,'NULL')||' '||coalesce(livemode::text,'NULL') from public.payments where id='$PAY_E1'")"
check "and marks that registration paid" "t" "$(sql "select paid from public.registrations where id='$REG_E1'")"
OBJ="{\"id\":\"$PI_E2\",\"object\":\"payment_intent\",\"status\":\"requires_payment_method\",\"last_payment_error\":{\"type\":\"card_error\",\"code\":\"card_declined\",\"decline_code\":\"expired_card\",\"message\":\"Your card has expired.\"},\"metadata\":{\"fxe_payment_id\":\"$PAY_E2\"}}"
webhook "$(event payment_intent.payment_failed "$OBJ")" >/dev/null
check "an early decline lands on its row with the reason" "failed $PI_E2 expired_card" "$(sql "select status||' '||coalesce(stripe_payment_intent_id,'NULL')||' '||coalesce(failure_code,'NULL') from public.payments where id='$PAY_E2'")"
OBJ="{\"id\":\"pi_other_$RANDOM\",\"object\":\"payment_intent\",\"status\":\"succeeded\",\"metadata\":{\"fxe_payment_id\":\"$PAY_E2\"}}"
webhook "$(event payment_intent.succeeded "$OBJ")" >/dev/null
check "another PaymentIntent cannot take a row that has one" "failed $PI_E2" "$(sql "select status||' '||stripe_payment_intent_id from public.payments where id='$PAY_E2'")"
OBJ="{\"id\":\"pi_other_$RANDOM\",\"object\":\"payment_intent\",\"status\":\"succeeded\",\"metadata\":{\"fxe_payment_id\":\"$REF\"}}"
webhook "$(event payment_intent.succeeded "$OBJ")" >/dev/null
check "a PaymentIntent event never lands on a refund row" "NULL" "$(sql "select coalesce(stripe_payment_intent_id,'NULL') from public.payments where id='$REF'")"

# ---- 8b. The early webhook's own race (hosted, 2026-11-13). Section 8 is the
#          event arriving before stripe-charge stores the id; this is the event
#          arriving WHILE stripe-charge stores it. The webhook used to match in
#          two statements: by the stored id, then by metadata only while the id
#          was still empty. A store committed between the two made both match
#          nothing, the webhook answered 200, and Tara's $23 charge for a
#          Ladies 105 sat at Processing although Stripe had taken the money
#          (1 charge of 221). Here a second session stores the id and holds it
#          uncommitted, as stripe-charge's write was in flight, while the event
#          is delivered; it commits a few seconds later. The outcome must land.
race() { # sql-to-hold event-json -> the webhook's HTTP status, after the holder commits
  docker exec "$DB" psql -U postgres -d postgres -qAtc "begin; $1; select pg_sleep(6); commit;" >/dev/null &
  local holder=$!
  sleep 1
  local code; code=$(webhookcode "$2")
  wait "$holder"
  echo "$code"; }
REG_W1=$(reg "$CLINIC3" "$DANA_P" 1800 true 60); REGS="$REGS,'$REG_W1'"
PAY_W1=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status) values ('$REG_W1','$DANA','clinic_fee',1800,'processing') returning id) select id from i")
PI_W1="pi_race_$RANDOM$RANDOM"
OBJ="{\"id\":\"$PI_W1\",\"object\":\"payment_intent\",\"status\":\"succeeded\",\"metadata\":{\"fxe_payment_id\":\"$PAY_W1\"}}"
code=$(race "update public.payments set stripe_payment_intent_id='$PI_W1' where id='$PAY_W1'" "$(event payment_intent.succeeded "$OBJ")")
check "a success delivered while the id is being stored still lands" "succeeded $PI_W1" "$(sql "select status||' '||coalesce(stripe_payment_intent_id,'NULL') from public.payments where id='$PAY_W1'")"
check "and marks that registration paid" "t" "$(sql "select paid from public.registrations where id='$REG_W1'")"
check "the webhook answered 200 for it" "200" "$code"
# The same race for a refund stripe-charge sent: it stores stripe_refund_id
# after refunds.create returns, and the event can arrive in between.
REF_W1=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status, refunds_payment_id) values ('$REG_W1','$DANA','refund',1800,'processing','$PAY_W1') returning id) select id from i")
RE_W1="re_race_$RANDOM$RANDOM"
OBJ="{\"id\":\"$RE_W1\",\"object\":\"refund\",\"status\":\"succeeded\",\"amount\":1800,\"currency\":\"usd\",\"payment_intent\":\"$PI_W1\",\"metadata\":{\"fxe_payment_id\":\"$REF_W1\"}}"
code=$(race "update public.payments set stripe_refund_id='$RE_W1' where id='$REF_W1'" "$(event refund.updated "$OBJ")")
check "a refund delivered while its id is being stored still lands" "succeeded $RE_W1" "$(sql "select status||' '||coalesce(stripe_refund_id,'NULL') from public.payments where id='$REF_W1'")"
check "and is recorded once, not as a second dashboard refund" "1" "$(sql "select count(*) from public.payments where kind='refund' and refunds_payment_id='$PAY_W1'")"
# A payment event that names one of our rows and matches nothing is not
# answered 200: Stripe retries it, which is what would have repaired the row
# above on its own. (The row already carries another PaymentIntent here.)
OBJ="{\"id\":\"pi_other_$RANDOM\",\"object\":\"payment_intent\",\"status\":\"succeeded\",\"metadata\":{\"fxe_payment_id\":\"$PAY_W1\"}}"
check "an event for our row that records nothing answers 500" "500" "$(webhookcode "$(event payment_intent.succeeded "$OBJ")")"
OBJ="{\"id\":\"pi_foreign_$RANDOM\",\"object\":\"payment_intent\",\"status\":\"succeeded\",\"metadata\":{}}"
check "a PaymentIntent this app did not make is still answered 200" "200" "$(webhookcode "$(event payment_intent.succeeded "$OBJ")")"
# A held charge Tara marked "Went through" that Stripe never took. The row has
# no PaymentIntent id, so the event finds it by metadata, and the function asks
# Stripe, where the mock always says the try failed. The fee is failed and the
# Paid mark comes off. (Stripe saying "succeeded", and the late failure then
# changing nothing, is in functions.test.ts: the mock never says it.)
sql "update public.registrations set status='canceled' where id='$REG_W1'" >/dev/null
REG_H=$(reg "$CLINIC3" "$DANA_P" 1800 true 60)
PAY_H=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status, failure_reason) values ('$REG_H','$DANA','clinic_fee',1800,'processing','retry_window_passed') returning id) select id from i")
rpc admin_resolve_held_payment "$TARA_JWT" "{\"p_payment\":\"$PAY_H\",\"p_outcome\":\"succeeded\"}" >/dev/null
hand() { sql "select p.status||' '||coalesce(p.failure_code,'NULL')||' '||coalesce(p.stripe_payment_intent_id,'NULL')||' '||r.paid from public.payments p join public.registrations r on r.id=p.registration_id where p.id='$PAY_H'"; }
check "Went through marks the fee and the registration paid, with no PaymentIntent" "succeeded NULL NULL true" "$(hand)"
PI_H="pi_hand_$RANDOM$RANDOM"
OBJ="{\"id\":\"$PI_H\",\"object\":\"payment_intent\",\"status\":\"requires_payment_method\",\"last_payment_error\":{\"type\":\"card_error\",\"code\":\"card_declined\",\"message\":\"Your card was declined.\"},\"metadata\":{\"fxe_payment_id\":\"$PAY_H\"}}"
check "a failure Stripe stands by is recorded over it" "200" "$(webhookcode "$(event payment_intent.payment_failed "$OBJ")")"
check "the fee is failed and Paid comes off" "failed card_declined $PI_H false" "$(hand)"
check "the same event twice is answered 200 and changes nothing" "200 failed card_declined $PI_H false" "$(webhookcode "$(event payment_intent.payment_failed "$OBJ")") $(hand)"
sql "delete from public.payments where id='$PAY_H'; delete from public.registrations where id='$REG_H'" >/dev/null

# ---- 8c. Refund, new price, new charge, and then the refund fails (the money
#          came back to the club). The first fee stands again, the new one,
#          not yet sent, is canceled, and the refund's old success delivered
#          once more must not undo any of it: that would free the slot for a
#          second charge (20260927100001, 20261223000001).
card "$PRIYA" cus_harness_priya
REG_E=$(reg "$CLINIC3" "$PRIYA_P" 2300 false 60)
FEE_E="{\"p_registration\":\"$REG_E\",\"p_kind\":\"clinic_fee\"}"
PAY_E1=$(rpc admin_charge_registration "$TARA_JWT" "$FEE_E" | field "['id']")
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
PI_E=$(sql "select stripe_payment_intent_id from public.payments where id='$PAY_E1'")
webhook "$(event payment_intent.succeeded "{\"id\":\"$PI_E\",\"object\":\"payment_intent\",\"status\":\"succeeded\",\"metadata\":{\"fxe_payment_id\":\"$PAY_E1\"}}")" >/dev/null
REF_E=$(rpc admin_refund_payment "$TARA_JWT" "{\"p_payment\":\"$PAY_E1\"}" | field "['id']")
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
RE_E=$(sql "select stripe_refund_id from public.payments where id='$REF_E'")
sent() { echo "{\"id\":\"$RE_E\",\"object\":\"refund\",\"status\":\"$1\",\"amount\":2300,\"currency\":\"usd\",\"payment_intent\":\"$PI_E\",\"metadata\":{\"fxe_payment_id\":\"$REF_E\"}}"; }
webhook "$(event refund.updated "$(sent succeeded)")" >/dev/null
rpc admin_set_registration_price "$TARA_JWT" "{\"p_registration\":\"$REG_E\",\"p_cents\":1500}" >/dev/null
PAY_E2=$(rpc admin_charge_registration "$TARA_JWT" "$FEE_E" | field "['id']")
books() { sql "select string_agg(status||' '||amount_cents||' '||coalesce(failure_reason,'-')||' '||case when replaced_at is null then 'stands' else 'replaced' end, ', ' order by case id when '$PAY_E1' then 1 when '$REF_E' then 2 else 3 end) from public.payments where registration_id='$REG_E'"; }
check "refunded, repriced and charged again" "succeeded 2300 - replaced, succeeded 2300 - stands, pending 1500 - stands" "$(books)"
webhook "$(event refund.failed "$(sent failed)")" >/dev/null
UNDONE="succeeded 2300 - stands, failed 2300 failed stands, canceled 1500 refund_failed replaced"
check "the refund fails: the first fee stands, the unsent new one is canceled" "$UNDONE" "$(books)"
check "the refund's old success delivered again is answered 200" "200" "$(webhookcode "$(event refund.updated "$(sent succeeded)")")"
check "and changes nothing" "$UNDONE" "$(books)"
check "so there is no second charge" "already_charged" "$(rpc admin_charge_registration "$TARA_JWT" "$FEE_E" | field "['message']")"
sql "delete from public.payments where registration_id='$REG_E' and kind='refund'; delete from public.payments where registration_id='$REG_E'; delete from public.registrations where id='$REG_E'" >/dev/null

# ---- 9. A call that died between the claim and storing the id left its row
#         in processing with no id. Inside Stripe's 24-hour idempotency window
#         the sweep retries it as the SAME row (so the same key); past it the
#         row is held for a person. A row claimed moments ago is not touched.
card "$PRIYA" cus_harness_priya
REG_S1=$(reg "$CLINIC3" "$PRIYA_P" 2300 false 60); REG_S2=$(reg "$CLINIC3" "$DANA_P" 1800 true 60); REG_S3=$(reg "$CLINIC4" "$KEN_P" 1800 true 60)
REGS="$REGS,'$REG_S1','$REG_S2','$REG_S3'"
PAY_S1=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status, created_at, updated_at) values ('$REG_S1','$PRIYA','clinic_fee',2300,'processing', now() - interval '10 minutes', now() - interval '10 minutes') returning id) select id from i")
PAY_S2=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status, created_at, updated_at) values ('$REG_S2','$DANA','clinic_fee',1800,'processing', now() - interval '25 hours', now() - interval '25 hours') returning id) select id from i")
PAY_S3=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status) values ('$REG_S3','$KEN','clinic_fee',1800,'processing') returning id) select id from i")
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
check "a stuck charge is retried as the same row" "processing pi_ 1" "$(sql "select status||' '||coalesce(left(stripe_payment_intent_id,3),'NULL')||' '||(select count(*) from public.payments where registration_id='$REG_S1') from public.payments where id='$PAY_S1'")"
check "one stuck past the key's lifetime is held for a person" "processing retry_window_passed NULL" "$(sql "select status||' '||coalesce(failure_reason,'NULL')||' '||coalesce(stripe_payment_intent_id,'NULL') from public.payments where id='$PAY_S2'")"
check "a held charge is not a declined card" "NULL" "$(declined "$DANA")"
# The same for a refund row, whose Stripe id is the Refund's (a second app
# refund of $PAY: REF carries its Stripe id, so the one-live-app-refund index allows it).
PAY_S4=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status, refunds_payment_id, created_at, updated_at) values ('$REG','$MARIA','refund',100,'processing','$PAY', now() - interval '10 minutes', now() - interval '10 minutes') returning id) select id from i")
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
check "a stuck refund is retried as the same row" "processing re_" "$(sql "select status||' '||coalesce(left(stripe_refund_id,3),'NULL') from public.payments where id='$PAY_S4'")"
check "a charge claimed moments ago is left to its call" "processing NULL NULL" "$(sql "select status||' '||coalesce(stripe_payment_intent_id,'NULL')||' '||coalesce(failure_reason,'NULL') from public.payments where id='$PAY_S3'")"

# ---- 9a. A fee whose webhook never came. Its PaymentIntent is stored and
#          nothing was heard: past ten minutes stripe-charge asks Stripe.
#          One stored moments ago is not asked about. What the answer then
#          writes is in functions.test.ts: the mock never says "succeeded".
REG_U1=$(reg "$CLINIC2" "$ROB_P" 2300 false 60); REG_U2=$(reg "$CLINIC2" "$DANA_P" 1800 true 60)
unheard() { # registration account pi minutes -> the payment's id
  sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status, stripe_payment_intent_id, updated_at) values ('$1','$2','clinic_fee',1800,'processing','$3', now() - interval '$4 minutes') returning id) select id from i"; }
PI_U1="pi_unheard_$RANDOM$RANDOM"; PI_U2="pi_unheard_$RANDOM$RANDOM"
PAY_U1=$(unheard "$REG_U1" "$ROB" "$PI_U1" 20); PAY_U2=$(unheard "$REG_U2" "$DANA" "$PI_U2" 2)
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
[ -n "$MOCK" ] && check "a fee unheard of for ten minutes is asked about once, one stored moments ago is not" "1 0" "$(docker logs "$MOCK" 2>&1 | grep -c "GET /v1/payment_intents/$PI_U1") $(docker logs "$MOCK" 2>&1 | grep -c "GET /v1/payment_intents/$PI_U2")"
check "one stored moments ago still waits for its webhook" "processing" "$(sql "select status from public.payments where id='$PAY_U2'")"
sql "delete from public.payments where id in ('$PAY_U1','$PAY_U2'); delete from public.registrations where id in ('$REG_U1','$REG_U2')" >/dev/null

# ---- 9b. A row that went back to pending after an attempt (section 10's
#          dropped connection) is repeated under the same key only while
#          Stripe remembers that key (20260927300003, S1). The main loop used
#          to pick up any pending row with no age test at all, so a retry a
#          day later went out under a key Stripe had forgotten. Past the
#          window it is held before any Stripe call. A row never attempted
#          has no key yet: sent however old it is.
REG_R1=$(reg "$CLINIC2" "$PRIYA_P" 2300 false 60); REG_R2=$(reg "$CLINIC4" "$PRIYA_P" 2300 false 60); REGS="$REGS,'$REG_R1','$REG_R2'"
PAY_R1=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status, created_at, updated_at, first_attempted_at) values ('$REG_R1','$PRIYA','clinic_fee',2300,'pending', now() - interval '25 hours', now() - interval '10 minutes', now() - interval '25 hours') returning id) select id from i")
PAY_R2=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status, created_at, updated_at) values ('$REG_R2','$PRIYA','clinic_fee',2300,'pending', now() - interval '30 hours', now() - interval '30 hours') returning id) select id from i")
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
check "a pending retry past the key's lifetime is held, never re-sent" "processing retry_window_passed NULL" "$(sql "select status||' '||coalesce(failure_reason,'NULL')||' '||coalesce(stripe_payment_intent_id,'NULL') from public.payments where id='$PAY_R1'")"
check "an old row never attempted is still sent, and stamped" "processing pi_ true" "$(sql "select status||' '||coalesce(left(stripe_payment_intent_id,3),'NULL')||' '||(first_attempted_at > now() - interval '1 hour') from public.payments where id='$PAY_R2'")"

# ---- 10. A dropped connection may have charged, so the row goes back to
#          pending (it used to be marked failed, and Tara's second tap made a
#          new row, a new key and a second charge). The next call reaches
#          Stripe as the same row, under the same key.
if [ -n "$MOCK" ]; then
  card "$ROB" cus_harness_rob
  REG_C=$(reg "$CLINIC4" "$ROB_P" 2300 false 60); REGS="$REGS,'$REG_C'"
  PAY_C=$(rpc admin_charge_registration "$TARA_JWT" "{\"p_registration\":\"$REG_C\",\"p_kind\":\"clinic_fee\"}" | field "['id']")
  if docker stop "$MOCK" >/dev/null 2>&1; then
    fn stripe-charge "$TARA_JWT" '{}' >/dev/null
    check "a dropped connection puts the charge back to pending, not failed" "pending NULL NULL" "$(sql "select status||' '||coalesce(stripe_payment_intent_id,'NULL')||' '||coalesce(failure_reason,'NULL') from public.payments where id='$PAY_C'")"
    check "a dropped connection is not a declined card" "NULL" "$(declined "$ROB")"
    docker start "$MOCK" >/dev/null
    for i in $(seq 1 20); do
      fn stripe-charge "$TARA_JWT" '{}' >/dev/null
      [ -n "$(sql "select stripe_payment_intent_id from public.payments where id='$PAY_C'")" ] && break
      sleep 1
    done
    check "the retry reaches Stripe as the same row (the same key)" "processing pi_ 1" "$(sql "select status||' '||coalesce(left(stripe_payment_intent_id,3),'NULL')||' '||(select count(*) from public.payments where registration_id='$REG_C') from public.payments where id='$PAY_C'")"
  else
    check "the mock container $MOCK can be stopped (STRIPE_MOCK_CONTAINER)" "stopped" "not found"
  fi
else
  echo "  SKIP  dropped connection: STRIPE_MOCK_CONTAINER is empty (the mock is not a container)"
fi

# ---- 11. A customer Stripe does not have: every sandbox customer once the
#          live key is in ("No such customer"), or one deleted in the dashboard.
#          stripe-mock answers 404 to a path it does not know, and a customer id
#          with a "/" in it becomes exactly that, so it stands in for Stripe's 404
#          here. Both functions treat such a customer as none.
card "$MARIA" 'cus_sandbox/maria'
out=$(fn stripe-setup-intent "$MARIA_JWT" '{}')
NEW=$(echo "$out" | field "['customerId']")
check "setup-intent makes a new customer for one Stripe does not have" "cus_ stored" "${NEW:0:4} $([ "$NEW" != 'cus_sandbox/maria' ] && [ "$NEW" = "$(sql "select stripe_customer_id from public.accounts where id='$MARIA'")" ] && echo stored)"
check "the stale card summary goes with the old customer" "NULL" "$(sql "select coalesce(card_last4,'NULL') from public.accounts where id='$MARIA'")"
card "$KEN" 'cus_sandbox/ken'
REG_G=$(reg "$CLINIC2" "$KEN_P" 1800 true 60); REGS="$REGS,'$REG_G'"
PAY_G=$(rpc admin_charge_registration "$TARA_JWT" "{\"p_registration\":\"$REG_G\",\"p_kind\":\"clinic_fee\"}" | field "['id']")
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
check "a charge on a customer Stripe does not have fails as no card" "failed no_card_on_file" "$(sql "select status||' '||coalesce(failure_reason,'NULL') from public.payments where id='$PAY_G'")"
check "our own refusal is not a declined card" "NULL" "$(declined "$KEN")"
check "and the member is asked for a card again" "NULL NULL" "$(sql "select coalesce(stripe_customer_id,'NULL')||' '||coalesce(card_last4,'NULL') from public.accounts where id='$KEN'")"

# ---- 12. Deleted accounts (audit item 11). Nothing is charged on the way
#          out, and deleting removes the person from Stripe.
card "$DANA" cus_harness_dana
REG_D=$(reg "$CLINIC4" "$DANA_P" 1800 true 60); REGS="$REGS,'$REG_D'"
PAY_D=$(rpc admin_charge_registration "$TARA_JWT" "{\"p_registration\":\"$REG_D\",\"p_kind\":\"clinic_fee\"}" | field "['id']")
sql "update public.accounts set deleted_at = now() where id='$DANA'" >/dev/null
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
check "a deleted account is never charged, card or not" "failed account_deleted NULL" "$(sql "select status||' '||coalesce(failure_reason,'NULL')||' '||coalesce(stripe_payment_intent_id,'NULL') from public.payments where id='$PAY_D'")"
sql "update public.accounts set deleted_at = null where id='$DANA'" >/dev/null

signup() { curl -s "$API/auth/v1/signup" -H "apikey: $ANON" -H "Content-Type: application/json" -d "{\"email\":\"$1\",\"password\":\"harness-$RANDOM$RANDOM\"}"; }
SIGNED=""   # auth users made here, hard-deleted at the end
U1_OUT=$(signup "harness-a-$RANDOM$RANDOM@stripe.test"); U1=$(echo "$U1_OUT" | field "['user']['id']"); U1_JWT=$(echo "$U1_OUT" | field "['access_token']")
U2_OUT=$(signup "harness-b-$RANDOM$RANDOM@stripe.test"); U2=$(echo "$U2_OUT" | field "['user']['id']"); U2_JWT=$(echo "$U2_OUT" | field "['access_token']")
U3_OUT=$(signup "harness-c-$RANDOM$RANDOM@stripe.test"); U3=$(echo "$U3_OUT" | field "['user']['id']"); U3_JWT=$(echo "$U3_OUT" | field "['access_token']")
SIGNED="'$U1','$U2','$U3'"
PROFILE='{"p_first_name":"Harness","p_last_name":"Person","p_phone":"5550100","p_is_member":false,"p_adult_rating":3.5,"p_level_note":null}'
rpc create_my_account "$U1_JWT" "$PROFILE" >/dev/null; rpc create_my_account "$U2_JWT" "$PROFILE" >/dev/null
CUS_DEL="cus_harness_del_$RANDOM$RANDOM"   # unique per run: the mock's log outlives a run
sql "update public.accounts set stripe_customer_id='$CUS_DEL' where id='$U1'; update public.accounts set stripe_customer_id='cus_gone/deleted' where id='$U2'" >/dev/null
out=$(fn delete-account "$U1_JWT" '{}')
check "delete-account deletes the Stripe customer" "$U1 deleted" "$(echo "$out" | field "['deleted']") $(echo "$out" | field "['stripe']")"
check "and forgets its id once Stripe has let go" "NULL Deleted true" "$(sql "select coalesce(stripe_customer_id,'NULL')||' '||first_name||' '||(deleted_at is not null) from public.accounts where id='$U1'")"
[ -n "$MOCK" ] && check "Stripe was asked to delete that customer" "1" "$(docker logs "$MOCK" 2>&1 | grep -c "DELETE /v1/customers/$CUS_DEL")"
check "the sign-in is removed after Stripe" "t" "$(sql "select deleted_at is not null from auth.users where id='$U1'")"
out=$(fn delete-account "$U2_JWT" '{}')
check "a customer Stripe no longer has counts as removed" "$U2 already_gone NULL" "$(echo "$out" | field "['deleted']") $(echo "$out" | field "['stripe']") $(sql "select coalesce(stripe_customer_id,'NULL') from public.accounts where id='$U2'")"
out=$(fn delete-account "$U3_JWT" '{}')
check "no profile yet: nothing to scrub, the sign-in still goes" "$U3 none t" "$(echo "$out" | field "['deleted']") $(echo "$out" | field "['stripe']") $(sql "select deleted_at is not null from auth.users where id='$U3'")"

# ---- 14. Payouts (stripe-payouts, 2026-09-28): what Stripe holds for the club
#          and what is on its way to Tara's bank. stripe-mock answers one
#          balance (0 in usd, test mode) and one payout: 1100 in transit,
#          arrival_date 1234567890, which is 2009-02-13 23:31:30 UTC, so the
#          bank day is 2009-02-13 (1234567890 = 14288 days of 86400 s + 84690 s).
out=$(fn stripe-payouts "$TARA_JWT" '{}')
check "payouts answer an admin with Stripe's balance" "False [{'amount': 0, 'currency': 'usd'}] [{'amount': 0, 'currency': 'usd'}]" \
  "$(echo "$out" | field "['livemode']") $(echo "$out" | field "['available']") $(echo "$out" | field "['pending']")"
check "recent payouts carry exactly four fields" "amount,arrival_date,currency,status" "$(echo "$out" | python3 -c "
import sys,json
try: print(';'.join(sorted(set(','.join(sorted(p)) for p in json.load(sys.stdin)['recent']))))
except Exception as e: print('error', e)")"
check "a payout's bank day is its UTC date" "1100 usd 2009-02-13 in_transit" "$(echo "$out" | python3 -c "
import sys,json
try: p=json.load(sys.stdin)['recent'][0]; print(p['amount'], p['currency'], p['arrival_date'], p['status'])
except Exception as e: print('error', e)")"
check "the next deposit is the one still in transit" "1100 2009-02-13 in_transit" "$(echo "$out" | python3 -c "
import sys,json
try: p=json.load(sys.stdin)['next_payout']; print(p['amount'], p['arrival_date'], p['status'])
except Exception as e: print('error', e)")"
check "no bank account, description, id or key leaves the function" "0" "$(echo "$out" | grep -cE 'ba_|destination|po_|STRIPE PAYOUT|statement_descriptor|trace_id|sk_test')"
check "a member gets 403" "403 not_authorized" "$(fncode stripe-payouts "$MARIA_JWT" '{}')"
check "a signed-out caller gets 401" "401 not_authenticated" "$(fncode stripe-payouts "$ANON" '{}')"
check "no JWT at all is stopped at the gateway" "401" "$(fncode stripe-payouts "" '{}' | cut -d' ' -f1)"

# ---- 15. Disputes (charge.dispute.*, 20260928200001). The bank takes a card
#          payment back. The webhook records it on the fee whose PaymentIntent
#          it names and on nothing else; Stripe does not deliver in order and
#          retries for days, so a replay changes nothing and a late update
#          never reopens a decided dispute. Event times are given explicitly:
#          the update below was made BEFORE the close but delivered after it.
#          The dispute carries Stripe's withdrawal as a balance transaction
#          (amount -1800, Stripe's 1500 fee on top): what a lost dispute
#          subtracts is the 1800, never the fee.
REG_X=$(reg "$CLINIC2" "$DANA_P" 1800 true 60); REG_Y=$(reg "$CLINIC2" "$ROB_P" 2300 false 60); REGS="$REGS,'$REG_X','$REG_Y'"
PI_X="pi_disp_$RANDOM$RANDOM"; PI_Y="pi_disp_$RANDOM$RANDOM"; DP="dp_harness_$RANDOM$RANDOM"
PAY_X=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status, stripe_payment_intent_id, livemode) values ('$REG_X','$DANA','clinic_fee',1800,'succeeded','$PI_X',true) returning id) select id from i")
PAY_Y=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status, stripe_payment_intent_id, livemode) values ('$REG_Y','$ROB','clinic_fee',2300,'succeeded','$PI_Y',true) returning id) select id from i")
row() { sql "select md5(p::text) from public.payments p where id='$1'"; }
dispute_of() { sql "select concat_ws('|', stripe_dispute_id, dispute_status, dispute_reason, dispute_amount_cents, dispute_withdrawn_cents, disputed_at, dispute_due_by, dispute_event_at, status, amount_cents) from public.payments where id='$1'"; }
Y_BEFORE=$(row "$PAY_Y"); PAID_BEFORE=$(sql "select paid from public.registrations where id='$REG_X'")
T=$(date +%s)
OBJ="{\"id\":\"$DP\",\"object\":\"dispute\",\"amount\":1800,\"currency\":\"usd\",\"charge\":\"ch_harness_x\",\"payment_intent\":\"$PI_X\",\"reason\":\"fraudulent\",\"status\":\"needs_response\",\"created\":$((T - 3600)),\"livemode\":true,\"evidence_details\":{\"due_by\":$((T + 7 * 86400)),\"has_evidence\":false,\"past_due\":false,\"submission_count\":0},\"balance_transactions\":[{\"id\":\"txn_harness_w\",\"object\":\"balance_transaction\",\"amount\":-1800,\"fee\":1500,\"net\":-3300,\"currency\":\"usd\",\"type\":\"adjustment\"}]}"
EV_OPEN=$(event charge.dispute.created "$OBJ" true $((T - 600)))
check "a signed dispute event is accepted" "True" "$(webhook "$EV_OPEN" | field "['received']")"
check "the dispute lands on the fee its PaymentIntent names, with what Stripe took" "$DP needs_response fraudulent 1800 took-1800 respond-by-set" \
  "$(sql "select stripe_dispute_id||' '||dispute_status||' '||dispute_reason||' '||dispute_amount_cents||' took-'||dispute_withdrawn_cents||' '||case when dispute_due_by > now() then 'respond-by-set' else 'no-respond-by' end from public.payments where id='$PAY_X'")"
check "and on nothing else: the other payment, the fee's status and amount, the Paid flag" "$Y_BEFORE succeeded 1800 $PAID_BEFORE" \
  "$(row "$PAY_Y") $(sql "select status||' '||amount_cents from public.payments where id='$PAY_X'") $(sql "select paid from public.registrations where id='$REG_X'")"
check "Tara's open list names the cardholder, the amount and the status" "Dana Okonkwo|1800|needs_response" "$(rpc admin_money_disputes "$TARA_JWT" '{}' | python3 -c "
import sys,json
try: print(' ; '.join(f\"{r['first_name']} {r['last_name']}|{r['amount_cents']}|{r['status']}\" for r in json.load(sys.stdin) if r['payment_id']=='$PAY_X'))
except Exception as e: print('error', e)")"
check "a member cannot list disputes" "not_authorized" "$(rpc admin_money_disputes "$MARIA_JWT" '{}' | field "['message']")"
X1=$(dispute_of "$PAY_X")
webhook "$EV_OPEN" >/dev/null
check "a replayed event changes nothing" "$X1" "$(dispute_of "$PAY_X")"
EV_LOST=$(event charge.dispute.closed "${OBJ/needs_response/lost}" true $((T - 60)))
webhook "$EV_LOST" >/dev/null
check "charge.dispute.closed records the decision" "lost" "$(sql "select dispute_status from public.payments where id='$PAY_X'")"
X2=$(dispute_of "$PAY_X")
EV_LATE=$(event charge.dispute.updated "${OBJ/needs_response/under_review}" true $((T - 300)))
check "a late update is accepted by the webhook" "True" "$(webhook "$EV_LATE" | field "['received']")"
check "and never reopens the decided dispute" "$X2" "$(dispute_of "$PAY_X")"
webhook "$EV_LOST" >/dev/null
check "a replayed close changes nothing" "$X2" "$(dispute_of "$PAY_X")"
check "a lost dispute leaves Tara's open list" "0" "$(rpc admin_money_disputes "$TARA_JWT" '{}' | python3 -c "
import sys,json
try: print(sum(1 for r in json.load(sys.stdin) if r['payment_id']=='$PAY_X'))
except Exception as e: print('error', e)")"
check "the other payment is still untouched" "$Y_BEFORE" "$(row "$PAY_Y")"
# A dispute on something this app never charged (another sale in Tara's
# Stripe account), by PaymentIntent, and by a charge with no PaymentIntent
# (asked of Stripe, which stripe-mock answers with none): nothing recorded.
NOT_OURS="{\"id\":\"dp_not_ours\",\"object\":\"dispute\",\"amount\":500,\"currency\":\"usd\",\"charge\":\"ch_not_ours\",\"payment_intent\":\"pi_not_ours_$RANDOM\",\"reason\":\"general\",\"status\":\"needs_response\",\"created\":$T,\"livemode\":true}"
NO_PI="{\"id\":\"dp_no_pi\",\"object\":\"dispute\",\"amount\":500,\"currency\":\"usd\",\"charge\":\"ch_no_pi\",\"payment_intent\":null,\"reason\":\"general\",\"status\":\"needs_response\",\"created\":$T,\"livemode\":true}"
check "a dispute on a charge this app did not make changes nothing" "True True 0" \
  "$(webhook "$(event charge.dispute.created "$NOT_OURS")" | field "['received']") $(webhook "$(event charge.dispute.created "$NO_PI")" | field "['received']") $(sql "select count(*) from public.payments where stripe_dispute_id in ('dp_not_ours','dp_no_pi')")"

# ---- 15b. Junior fees (decision 0063), on the road Tara's page takes
#          (web/junior-sessions.js): admin_charge_junior_signup or
#          admin_charge_junior_dropin, then stripe-charge. Two classes of one
#          session are over, and later ones are still to come. Priya's family
#          is not a member: 18000 a session, 2500 a drop-in.
card "$PRIYA" cus_harness_priya
PAST=$(sql "select public.new_york_date(now()) - 7")
JS=$(sql "with i as (insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity, member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents, member_opens_at, public_opens_at, status, published_at) select id, 'STRIPE HARNESS', '$PAST'::date - 7, '$PAST'::date + 21, '16:00', '17:00', 8, 16000, 18000, 2000, 2500, now() - interval '20 days', now() - interval '19 days', 'published', now() from public.junior_programs where name='Orange Dot' returning id) select id from i")
kid() { sql "with i as (insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values ('$PRIYA','junior','$1','Harness', current_date - interval '8 years') returning id) select id from i"; }
KID_A=$(kid Ana); KID_B=$(kid Ben); KID_C=$(kid Cam); KIDS="'$KID_A','$KID_B','$KID_C'"
signup_for() { rpc admin_add_to_session "$TARA_JWT" "{\"p_session\":\"$JS\",\"p_child\":\"$1\"}" | field "[0]['signup_id']"; }
dropin_for() { # child class-date -> an approved drop-in
  sql "with i as (insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents) values ('$JS','$1','$PRIYA','$2','approved',false,2500) returning id) select id from i"; }
charge_signup() { rpc admin_charge_junior_signup "$TARA_JWT" "{\"p_signup\":\"$1\"}"; }
charge_dropin() { rpc admin_charge_junior_dropin "$TARA_JWT" "{\"p_dropin\":\"$1\"}"; }
jpay() { sql "select kind||' '||amount_cents||' '||status||' '||coalesce(registration_id::text,'no-registration') from public.payments where id='$1'"; }
# What the family sees as paid, and the word Tara's roster shows.
jsign() { sql "select (paid_at is not null)||' '||public.junior_fee_state(id, null) from public.junior_session_signups where id='$1'"; }
jdrop() { sql "select (paid_at is not null)||' '||public.junior_fee_state(null, id) from public.junior_dropins where id='$1'"; }
pi_of() { sql "select stripe_payment_intent_id from public.payments where id='$1'"; }
took() { # payment pi kind -> the event Stripe sends for our metadata
  event payment_intent.succeeded "{\"id\":\"$2\",\"object\":\"payment_intent\",\"status\":\"succeeded\",\"metadata\":{\"fxe_payment_id\":\"$1\",\"kind\":\"$3\"}}"; }

SG_A=$(signup_for "$KID_A")
JP1=$(charge_signup "$SG_A" | field "['payment_id']")
check "a session fee: Tara's tap makes one pending row, no registration" "session_fee 18000 pending no-registration" "$(jpay "$JP1")"
check "a second tap is refused" "already_charged" "$(charge_signup "$SG_A" | field "['message']")"
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
JPI1=$(pi_of "$JP1")
check "stripe-charge sends it" "processing pi_ false processing" "$(sql "select status from public.payments where id='$JP1'") ${JPI1:0:3} $(jsign "$SG_A")"
# The card is declined: the family's card is marked, and Charge works again.
webhook "$(event payment_intent.payment_failed "{\"id\":\"$JPI1\",\"object\":\"payment_intent\",\"status\":\"requires_payment_method\",\"last_payment_error\":{\"type\":\"card_error\",\"code\":\"card_declined\",\"decline_code\":\"insufficient_funds\",\"message\":\"Your card has insufficient funds.\"},\"metadata\":{\"fxe_payment_id\":\"$JP1\",\"kind\":\"session_fee\"}}")" >/dev/null
check "a declined session fee is failed, unpaid, and the family's card is marked" "session_fee 18000 failed no-registration false failed insufficient_funds" "$(jpay "$JP1") $(jsign "$SG_A") $(declined "$PRIYA")"
JP2=$(charge_signup "$SG_A" | field "['payment_id']")
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
webhook "$(took "$JP2" "$(pi_of "$JP2")" session_fee)" >/dev/null; webhook "$(took "$JP2" "$(pi_of "$JP2")" session_fee)" >/dev/null
check "charged again it succeeds, marks the sign-up paid and clears the card" "session_fee 18000 succeeded no-registration true paid NULL" "$(jpay "$JP2") $(jsign "$SG_A") $(declined "$PRIYA")"
check "a tap on a paid session fee is refused" "already_charged" "$(charge_signup "$SG_A" | field "['message']")"

# A drop-in, after its class. Its event finds the row by metadata alone, as
# when it arrives before stripe-charge has stored the id.
DN_C=$(dropin_for "$KID_C" "$PAST")
JP3=$(charge_dropin "$DN_C" | field "['payment_id']")
check "a drop-in fee: one pending row, no registration" "dropin_fee 2500 pending no-registration" "$(jpay "$JP3")"
check "a second tap on the drop-in is refused" "already_charged" "$(charge_dropin "$DN_C" | field "['message']")"
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
JPI3=$(pi_of "$JP3"); sql "update public.payments set stripe_payment_intent_id=null where id='$JP3'" >/dev/null
webhook "$(took "$JP3" "$JPI3" dropin_fee)" >/dev/null
check "the drop-in is paid, found by metadata" "dropin_fee 2500 succeeded no-registration true paid" "$(jpay "$JP3") $(jdrop "$DN_C")"

# Refunded, repriced, charged once more.
JR=$(rpc admin_refund_payment "$TARA_JWT" "{\"p_payment\":\"$JP2\"}" | field "['id']")
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
webhook "$(event refund.updated "{\"id\":\"$(sql "select stripe_refund_id from public.payments where id='$JR'")\",\"object\":\"refund\",\"status\":\"succeeded\",\"amount\":18000,\"currency\":\"usd\",\"metadata\":{\"fxe_payment_id\":\"$JR\"}}")" >/dev/null
check "a refund lands on the sign-up and clears its paid mark" "refund 18000 succeeded no-registration t false refunded" "$(jpay "$JR") $(sql "select junior_signup_id='$SG_A' from public.payments where id='$JR'") $(jsign "$SG_A")"
check "refunded at the same price, it is not charged again" "already_charged" "$(charge_signup "$SG_A" | field "['message']")"
rpc admin_set_signup_price "$TARA_JWT" "{\"p_signup\":\"$SG_A\",\"p_price_cents\":15000}" >/dev/null
JP4=$(charge_signup "$SG_A" | field "['payment_id']")
check "at a new price it is one new charge" "session_fee 15000 pending no-registration already_charged" "$(jpay "$JP4") $(charge_signup "$SG_A" | field "['message']")"
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
webhook "$(took "$JP4" "$(pi_of "$JP4")" session_fee)" >/dev/null
check "and it is paid" "session_fee 15000 succeeded no-registration true paid" "$(jpay "$JP4") $(jsign "$SG_A")"

# The session is canceled while Ben's fee is out: the call died after the
# claim, so it was tried and its answer is unknown. Cam played a class that
# still owes, and has one to come, which is canceled with the session.
SG_B=$(signup_for "$KID_B"); DN_OWED=$(dropin_for "$KID_C" "$(sql "select '$PAST'::date - 7")"); DN_NEXT=$(dropin_for "$KID_C" "$(sql "select '$PAST'::date + 14")")
JP5=$(sql "with i as (insert into public.payments (junior_signup_id, account_id, kind, amount_cents, status, first_attempted_at, created_at, updated_at) values ('$SG_B','$PRIYA','session_fee',18000,'processing', now() - interval '10 minutes', now() - interval '10 minutes', now() - interval '10 minutes') returning id) select id from i")
rpc admin_cancel_junior_session "$TARA_JWT" "{\"p_session\":\"$JS\"}" >/dev/null
# Queued around the RPC, to reach the place stripe-charge itself has to check.
JP6=$(sql "with i as (insert into public.payments (junior_dropin_id, account_id, kind, amount_cents) values ('$DN_NEXT','$PRIYA','dropin_fee',2500) returning id) select id from i")
JP7=$(charge_dropin "$DN_OWED" | field "['payment_id']")
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
held_or() { sql "select status||' '||coalesce(failure_reason,'-')||' '||coalesce(left(stripe_payment_intent_id,3),'none') from public.payments where id='$1'"; }
check "a fee tried before its session was canceled is held for Tara, not sent" "processing retry_window_passed none" "$(held_or "$JP5")"
check "one never tried is canceled, not sent" "canceled dropin_canceled none" "$(held_or "$JP6")"
check "a drop-in already played still owes, and is sent" "processing - pi_" "$(held_or "$JP7")"
check "a canceled sign-up cannot be charged" "not_owed" "$(charge_signup "$SG_B" | field "['message']")"
check "Tara's list: Ana's paid fee to refund, Ben's to look up" "15000 paid_canceled,18000 held" "$(rpc admin_junior_fees_to_follow_up "$TARA_JWT" '{}' | python3 -c "
import sys,json
try: print(','.join(sorted(f\"{r['amount_cents']} {r['state']}\" for r in json.load(sys.stdin) if r['session_id']=='$JS')))
except Exception as e: print('error', e)")"
sql "delete from public.payments where kind='refund' and junior_signup_id='$SG_A'; delete from public.payments where junior_signup_id in (select id from public.junior_session_signups where session_id='$JS') or junior_dropin_id in (select id from public.junior_dropins where session_id='$JS'); delete from public.junior_dropins where session_id='$JS'; delete from public.junior_session_signups where session_id='$JS'; delete from public.junior_sessions where id='$JS'; delete from public.notifications where entity_id in ($KIDS) or body like 'STRIPE HARNESS%'; delete from public.players where id in ($KIDS)" >/dev/null
check "the junior fixtures are gone" "0 0" "$(sql "select (select count(*) from public.junior_sessions where id='$JS')||' '||(select count(*) from public.players where id in ($KIDS))")"

# ---- 16. A declined card, end to end (decision 0024; 20260928700001). Tara:
#          "Cannot sign up without proper, transactional card. App needs to
#          tell them why their card isn’t working." A card saved by the signed
#          webhook, a charge Stripe declines, the refusal the app reads (its
#          code in the HINT), nothing moved, the player unable to clear it,
#          Tara's Resolved (hers alone, and it does not unblock), then a new
#          card saved by the webhook, which does. Before the key swap: after
#          it, stripe-mock's test-mode events are no longer money.
clinic() { # name starts-in-hours
  sql "with i as (insert into public.clinics (name, audience, category, description, starts_at, ends_at, member_opens_at, public_opens_at, internal_capacity, status, duration_minutes) values ('$1', 'coed', 'Clinic', 'harness', now() + interval '$2 hours', now() + interval '$2 hours' + interval '1 hour', now() - interval '9 days', now() - interval '8 days', 8, 'published', 60) returning id) select id from i"; }
DC_PLAYED=$(clinic "Harness Declined Played" -26); DC_OPEN=$(clinic "Harness Declined Open" 72)
CUS16=$(sql "select stripe_customer_id from public.accounts where id='$MARIA'")
SI16="{\"id\":\"seti_16a\",\"object\":\"setup_intent\",\"customer\":\"$CUS16\",\"payment_method\":\"pm_card_visa\",\"status\":\"succeeded\",\"metadata\":{\"fxe_account_id\":\"harness\"}}"
webhook "$(event setup_intent.succeeded "$SI16" true $(($(date +%s) - 60)))" >/dev/null   # a minute ago, so SI16B below is the newer save
check "her card is saved through the webhook" "4242 NULL" "$(sql "select coalesce(card_last4,'NULL') from public.accounts where id='$MARIA'") $(declined "$MARIA")"
REG16=$(reg "$DC_PLAYED" "$MARIA_P" 1800 true 60); REGS="$REGS,'$REG16'"
PAY16=$(rpc admin_charge_registration "$TARA_JWT" "{\"p_registration\":\"$REG16\",\"p_kind\":\"clinic_fee\"}" | field "['id']")
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
PI16=$(sql "select stripe_payment_intent_id from public.payments where id='$PAY16'")
OBJ="{\"id\":\"$PI16\",\"object\":\"payment_intent\",\"status\":\"requires_payment_method\",\"last_payment_error\":{\"type\":\"card_error\",\"code\":\"card_declined\",\"decline_code\":\"insufficient_funds\",\"message\":\"Your card has insufficient funds.\"},\"metadata\":{\"fxe_payment_id\":\"$PAY16\"}}"
webhook "$(event payment_intent.payment_failed "$OBJ")" >/dev/null
check "Stripe declines Tara's charge" "failed insufficient_funds" "$(sql "select status||' '||coalesce(failure_code,'NULL') from public.payments where id='$PAY16'")"
check "her card is declined" "insufficient_funds" "$(declined "$MARIA")"
check "she reads her own decline" "insufficient_funds" "$(curl -s "$API/rest/v1/accounts?id=eq.$MARIA&select=card_decline_code" -H "apikey: $ANON" -H "Authorization: Bearer $MARIA_JWT" | field "[0]['card_decline_code']")"
check "and nobody else's" "0" "$(curl -s "$API/rest/v1/accounts?id=eq.$KEN&select=card_decline_code" -H "apikey: $ANON" -H "Authorization: Bearer $MARIA_JWT" | python3 -c "import sys,json; print(len(json.load(sys.stdin)))")"
BODY16="{\"p_clinic\":\"$DC_OPEN\",\"p_player\":\"$MARIA_P\"}"
out=$(rpc register_for_clinic "$MARIA_JWT" "$BODY16")
check "registering is refused, and the answer says why" "card_declined insufficient_funds" "$(echo "$out" | field "['message']") $(echo "$out" | field "['hint']")"
check "and nothing moved" "0" "$(sql "select count(*) from public.registrations where clinic_id='$DC_OPEN'")"
curl -s -o /dev/null -X PATCH "$API/rest/v1/accounts?id=eq.$MARIA" -H "apikey: $ANON" -H "Authorization: Bearer $MARIA_JWT" \
  -H "Content-Type: application/json" -d '{"card_declined_at":null,"card_decline_code":null}'
check "she cannot clear it herself" "insufficient_funds" "$(declined "$MARIA")"
check "a member cannot press Resolved" "not_authorized" "$(rpc admin_resolve_decline "$MARIA_JWT" "{\"p_payment\":\"$PAY16\"}" | field "['message']")"
rpc admin_resolve_decline "$TARA_JWT" "{\"p_payment\":\"$PAY16\"}" >/dev/null
check "Tara presses Resolved: stamped with who, the decline kept" "true failed insufficient_funds" "$(sql "select (resolved_at is not null and resolved_by='$TARA')::text||' '||status||' '||failure_code from public.payments where id='$PAY16'")"
check "a second press is refused" "decline_not_open" "$(rpc admin_resolve_decline "$TARA_JWT" "{\"p_payment\":\"$PAY16\"}" | field "['message']")"
check "Resolved does not unblock her" "card_declined" "$(rpc register_for_clinic "$MARIA_JWT" "$BODY16" | field "['message']")"
SI16B="{\"id\":\"seti_16b\",\"object\":\"setup_intent\",\"customer\":\"$CUS16\",\"payment_method\":\"pm_card_mastercard\",\"status\":\"succeeded\",\"metadata\":{\"fxe_account_id\":\"harness\"}}"
webhook "$(event setup_intent.succeeded "$SI16B")" >/dev/null
check "a new card saved through the webhook clears it" "NULL" "$(declined "$MARIA")"
check "and she registers" "$DC_OPEN" "$(rpc register_for_clinic "$MARIA_JWT" "$BODY16" | field "['clinic_id']")"
# Stripe resends an event for days. The older save must not put back the card
# she replaced, and the newer one again must not clear a decline that came
# after it: only a save newer than card_added_at is recorded.
cardof() { sql "select coalesce(card_payment_method_id,'NULL')||' '||coalesce(card_decline_code,'NULL') from public.accounts where id='$MARIA'"; }
sql "update public.accounts set card_declined_at=now(), card_decline_code='expired_card' where id='$MARIA'" >/dev/null
check "an older card save, delivered late, is accepted" "200" "$(webhookcode "$(event setup_intent.succeeded "$SI16" true $(($(date +%s) - 3600)))")"
check "and neither puts back the old card nor clears the decline" "pm_card_mastercard expired_card" "$(cardof)"
SAVED16=$(sql "select extract(epoch from card_added_at)::bigint from public.accounts where id='$MARIA'")
webhook "$(event setup_intent.succeeded "$SI16B" true "$SAVED16")" >/dev/null
check "the same save delivered twice clears no decline either" "pm_card_mastercard expired_card" "$(cardof)"
sql "update public.accounts set card_declined_at=null, card_decline_code=null where id='$MARIA'" >/dev/null
# A request Stripe refused (our parameters: nothing reached the bank) is not a
# declined card: the row keeps Stripe's sentence and no code, and nobody is
# blocked (sql-auditor, 2026-09-28). Real events always carry the error's type.
REG16X=$(reg "$DC_PLAYED" "$DANA_P" 1800 true 60); REGS="$REGS,'$REG16X'"
PI16X="pi_refused_$RANDOM$RANDOM"
PAY16X=$(sql "with i as (insert into public.payments (registration_id, account_id, kind, amount_cents, status, stripe_payment_intent_id, first_attempted_at) values ('$REG16X','$DANA','clinic_fee',1800,'processing','$PI16X', now()) returning id) select id from i")
OBJ="{\"id\":\"$PI16X\",\"object\":\"payment_intent\",\"status\":\"requires_payment_method\",\"last_payment_error\":{\"type\":\"invalid_request_error\",\"code\":\"resource_missing\",\"message\":\"No such PaymentMethod: pm_gone\"}}"
webhook "$(event payment_intent.payment_failed "$OBJ")" >/dev/null
check "a request Stripe refused is failed, with its sentence and no decline code" "failed No such PaymentMethod: pm_gone NULL" "$(sql "select status||' '||failure_reason||' '||coalesce(failure_code,'NULL') from public.payments where id='$PAY16X'")"
check "and blocks nobody" "NULL" "$(declined "$DANA")"
sql "delete from public.notifications where entity_id in (select id from public.registrations where clinic_id='$DC_OPEN'); delete from public.registrations where clinic_id='$DC_OPEN'" >/dev/null

# ---- 17. A card removed in Stripe's dashboard (payment_method.detached,
# 2026-10-13). The summary is cleared only when the removed card is the one on
# file for that customer; the app then asks for a card again instead of Tara
# charging one that is gone. After a detach Stripe sends customer null and the
# old customer under previous_attributes.
detach() { # customer brand last4 [type, default card] [pm id, default a fresh one] -> the event
  echo "{\"id\":\"evt_$RANDOM\",\"object\":\"event\",\"api_version\":\"2024-12-18.acacia\",\"created\":$(date +%s),\"livemode\":true,\"type\":\"payment_method.detached\",\"data\":{\"object\":{\"id\":\"${5:-pm_$RANDOM}\",\"object\":\"payment_method\",\"type\":\"${4:-card}\",\"customer\":null,\"card\":{\"brand\":\"$2\",\"last4\":\"$3\"}},\"previous_attributes\":{\"customer\":\"$1\"}}}"; }
kencard() { sql "select coalesce(card_brand,'')||' '||coalesce(card_last4,'')||' '||(card_added_at is not null) from public.accounts where id='$KEN'"; }
card "$KEN" cus_detach_ken
check "a different card of hers removed: the summary stays" "True" "$(webhook "$(detach cus_detach_ken visa 1111)" | field "['received']")"
check "  still visa 4242" "visa 4242 true" "$(kencard)"
webhook "$(detach cus_someone_else visa 4242)" >/dev/null
check "the same card on another customer: hers stays" "visa 4242 true" "$(kencard)"
webhook "$(detach cus_detach_ken visa 4242 us_bank_account)" >/dev/null
check "a bank account removed: the card stays" "visa 4242 true" "$(kencard)"
check "her card on file removed: accepted" "True" "$(webhook "$(detach cus_detach_ken visa 4242)" | field "['received']")"
check "  and the summary is cleared, so the app asks for a card" "  false" "$(kencard)"
check "  the customer is kept (a new card goes on the same one)" "cus_detach_ken" "$(sql "select stripe_customer_id from public.accounts where id='$KEN'")"
# With the PaymentMethod id on file (20261014000003) the match is exact. The
# review's case: the same card saved twice is two PaymentMethods with one
# brand and last four; removing the OLD copy must leave the new one.
sql "update public.accounts set card_brand='visa', card_last4='4242', card_payment_method_id='pm_keep_ken', card_added_at=now() where id='$KEN'" >/dev/null
webhook "$(detach cus_detach_ken visa 4242 card pm_old_ken)" >/dev/null
check "the older copy of the same card removed: the one on file stays" "visa 4242 true" "$(kencard)"
webhook "$(detach cus_detach_ken visa 4242 card pm_keep_ken)" >/dev/null
check "the copy on file removed: cleared, its id with it" "  false NULL" "$(kencard) $(sql "select coalesce(card_payment_method_id,'NULL') from public.accounts where id='$KEN'")"
# A setup that lands after delete_my_account scrubbed the account (and before
# delete-account forgets the customer) must not write the card back.
sql "update public.accounts set deleted_at=now() where id='$KEN'" >/dev/null
si_k="{\"id\":\"seti_ken\",\"object\":\"setup_intent\",\"customer\":\"cus_detach_ken\",\"payment_method\":\"pm_card_visa\",\"status\":\"succeeded\",\"metadata\":{\"fxe_account_id\":\"harness\"}}"
webhook "$(event setup_intent.succeeded "$si_k")" >/dev/null
check "a card saved onto a deleted account is not written" "  false" "$(kencard)"
sql "update public.accounts set deleted_at=null where id='$KEN'" >/dev/null

# ---- 13. The key swap (stripe_cutover_to_live, 20260927200001), end to end
#          through the API as the lead would run it (service_role; the SQL
#          editor as postgres is the other way). It refuses while live money
#          exists; once run, every card is gone, a charge queued before the swap
#          is never sent with the live key, test rows leave Tara's Money list,
#          and the next card setup makes a new customer. The client-role refusal
#          is asserted by has_function_privilege in stripe_live_cutover.sql,
#          not by calling it: the local image crashes a backend that calls a
#          function it may not execute (CLAUDE.md, known local defect).
SERVICE=$(supabase status -o env 2>/dev/null | grep '^SERVICE_ROLE_KEY' | cut -d= -f2 | tr -d '"')
cutover() { curl -s -X POST "$API/rest/v1/rpc/stripe_cutover_to_live" -H "apikey: $SERVICE" -H "Authorization: Bearer $SERVICE" -H "Content-Type: application/json" -d '{}'; }
check "the swap is refused while live money exists" "live_payments_exist" "$(cutover | field "['message']")"
card "$MARIA" cus_before_swap
REG_Q=$(reg "$CLINIC4" "$MARIA_P" 1800 true 60); REGS="$REGS,'$REG_Q'"
PAY_Q=$(rpc admin_charge_registration "$TARA_JWT" "{\"p_registration\":\"$REG_Q\",\"p_kind\":\"clinic_fee\"}" | field "['id']")
# "The swap happened before any live charge": this run's live rows go first.
sql "delete from public.payments where livemode is true and kind = 'refund'; delete from public.payments where livemode is true" >/dev/null
check "the swap runs through the API as service_role" "True" "$(cutover | python3 -c "import sys,json; r=json.load(sys.stdin); print(isinstance(r,list) and r[0]['accounts_cleared']>=1)")"
check "every card is gone after the swap" "0" "$(sql "select count(*) from public.accounts where stripe_customer_id is not null or card_last4 is not null")"
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
check "a charge queued before the swap is never sent" "canceled NULL" "$(sql "select status||' '||coalesce(stripe_payment_intent_id,'NULL') from public.payments where id='$PAY_Q'")"
check "test rows leave Tara's Money list" "0" "$(curl -s "$API/rest/v1/payments_ledger?id=eq.$PAY_T&select=id" -H "apikey: $ANON" -H "Authorization: Bearer $TARA_JWT" | python3 -c "import sys,json; print(len(json.load(sys.stdin)))")"
out=$(fn stripe-setup-intent "$MARIA_JWT" '{}')
NEW=$(echo "$out" | field "['customerId']")
check "the next card setup makes a new customer" "cus_ stored" "${NEW:0:4} $([ "$NEW" != 'cus_before_swap' ] && [ "$NEW" = "$(sql "select stripe_customer_id from public.accounts where id='$MARIA'")" ] && echo stored)"
check "the swap runs once" "already_live" "$(cutover | field "['message']")"

# ---- 6. Switched off again, nothing new can be charged
# A charge queued for a clinic canceled afterwards is never sent (audit
# 2026-10-12). Written straight into the ledger, around cancel_clinic, to
# reach the one place stripe-charge itself has to check: it must claim the
# row and cancel it, with no PaymentIntent.
CX=$(sql "insert into public.clinics (name, audience, category, description, starts_at, ends_at, member_opens_at, public_opens_at, internal_capacity, status, duration_minutes, published_at) values ('HARNESS RAINED OUT', 'coed', 'Clinic', 'h', now() - interval '3 hours', now() - interval '2 hours', now() - interval '5 days', now() - interval '4 days', 8, 'canceled', 60, now() - interval '5 days') returning id" | head -1)
RX=$(sql "insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes) values ('$CX', '$MARIA_P', 'in', 'self', 1800, true, 60) returning id" | head -1)
PX=$(sql "insert into public.payments (registration_id, account_id, kind, amount_cents, status) values ('$RX', '$MARIA', 'clinic_fee', 1800, 'pending') returning id" | head -1)
fn stripe-charge "$TARA_JWT" '{}' >/dev/null
check "a charge for a canceled clinic is never sent" "canceled clinic_canceled none" "$(sql "select status||' '||coalesce(failure_reason,'')||' '||coalesce(stripe_payment_intent_id,'none') from public.payments where id='$PX'")"
sql "delete from public.payments where id='$PX'; delete from public.registrations where id='$RX'; delete from public.clinics where id='$CX'" >/dev/null

sql "update public.app_settings set value='false' where key='payments_enabled'" >/dev/null
BODY="{\"p_registration\":\"$REG\",\"p_kind\":\"no_show\"}"
check "payments_disabled once the switch is off" "payments_disabled" "$(rpc admin_charge_registration "$TARA_JWT" "$BODY" | field "['message']")"

# Restore the seed state this touched.
sql "delete from public.card_consents where account_id='$MARIA'; delete from public.payments; delete from public.registrations where id in ('$REG','$REG2'$REGS); update public.accounts set stripe_customer_id=null, card_brand=null, card_last4=null, card_added_at=null, deleted_at=null where id in ($HARNESS_PEOPLE); delete from auth.users where id in (${SIGNED:-'00000000-0000-0000-0000-000000000000'}); delete from public.app_settings where key='stripe_live_since'; delete from public.clinics where id in ('${DC_PLAYED:-00000000-0000-0000-0000-000000000000}','${DC_OPEN:-00000000-0000-0000-0000-000000000000}');" >/dev/null
sql "update public.accounts set card_declined_at=null, card_decline_code=null where id in ($HARNESS_PEOPLE)" >/dev/null 2>&1

# ---- E. What stripe-mock cannot exercise: the error rule, with the Stripe
#         SDK's own error objects (errors.test.ts), and stripe-charge and
#         stripe-webhook when a charge is taken on the spot, a reply is lost,
#         or an event comes late (functions.test.ts, over fake-backend.ts).
if command -v deno >/dev/null 2>&1; then
  unit=$(NO_COLOR=1 deno test --allow-env --allow-read tests/stripe/ 2>&1)
  echo "$unit" | grep -E '\.\.\. (ok|FAILED)' | sed 's/^/        /'
  check "error rule and lost, late or repeated answers (deno test)" "ok" "$(echo "$unit" | grep -qE '^ok \|' && echo ok || echo "$(echo "$unit" | tail -1)")"
else
  check "error rule and lost, late or repeated answers (deno test)" "ok" "deno is not installed"
fi

echo ""
if [ $FAILED -eq 0 ]; then echo "PASS: Stripe pipeline"; else echo "FAIL: Stripe pipeline"; exit 1; fi
