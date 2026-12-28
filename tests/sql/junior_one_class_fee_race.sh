#!/bin/bash
# junior_one_class_fee_race.sh
#
# 20261228000006: one child, one class, one fee, with two tabs open. In a
# one-class session the sign-up and the drop-in are the same class but
# different rows, so no unique index sees both, and two charges at the same
# instant each read "nothing taken yet". Only the session lock in the two
# charge functions makes the second wait and then see the first.
#
# Session A charges the sign-up and holds its transaction open for three
# seconds; session B, one second later, charges the drop-in. The resulting
# state is asserted, not the error: exactly one live fee for the child.
#
# It turns payments on and gives Maria a card for the run, and puts both back
# (and deletes its own rows) at the end.

set -uo pipefail
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }
TARA=11111111-1111-1111-1111-111111111111
MARIA=22222222-2222-2222-2222-222222222222
NONE=00000000-0000-0000-0000-000000000000

WAS_ON=$(psql -tAqc "select value from public.app_settings where key = 'payments_enabled'" | tr -d '[:space:]')
read -r OLD_CUS OLD_LAST4 <<<"$(psql -tAqc "select coalesce(stripe_customer_id, '-'), coalesce(card_last4, '-') from public.accounts where id = '$MARIA'" | tr '|' ' ')"

cleanup() {
  wait
  psql -q <<SQL >/dev/null
delete from public.payments where junior_signup_id = '${SIGNUP:-$NONE}' or junior_dropin_id = '${DROPIN:-$NONE}';
delete from public.junior_dropins where session_id = '${SESSION:-$NONE}';
delete from public.junior_session_signups where session_id = '${SESSION:-$NONE}';
delete from public.junior_sessions where id = '${SESSION:-$NONE}';
delete from public.players where id = '${KID:-$NONE}';
update public.app_settings set value = '$WAS_ON' where key = 'payments_enabled';
update public.accounts set stripe_customer_id = nullif('$OLD_CUS', '-'), card_last4 = nullif('$OLD_LAST4', '-') where id = '$MARIA';
SQL
}
trap cleanup EXIT

psql -q -c "update public.app_settings set value = 'true' where key = 'payments_enabled';
  update public.accounts set stripe_customer_id = 'cus_race_junior', card_last4 = '4242' where id = '$MARIA'" >/dev/null
as() { # who, one query that returns an id
  psql -tAq <<SQL | grep -oE '[0-9a-f]{8}-[0-9a-f-]{27}' | tail -1
begin;
select set_config('request.jwt.claims', '{"sub":"$1","role":"authenticated"}', true) is null;
$2;
commit;
SQL
}
KID=$(as "$MARIA" "select id from public.add_my_child('Race', 'Onefee', ((now() at time zone 'America/New_York')::date - interval '10 years 1 month')::date)")
SESSION=$(as "$TARA" "select id from public.admin_save_junior_session(null, (select id from public.junior_programs where name = 'Orange Dot'),
  'RACE one class', (now() at time zone 'America/New_York')::date - 7, (now() at time zone 'America/New_York')::date - 7,
  '10:00', '11:00', 8, 3500, 4000, 3500, 4000, now() - interval '20 days', now() - interval '19 days', true)")
SIGNUP=$(psql -tAqc "insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values ('$SESSION', '$KID', '$MARIA', 'in', 'parent', true, 3500) returning id" | head -1 | tr -d '[:space:]')
DROPIN=$(psql -tAqc "insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values ('$SESSION', '$KID', '$MARIA', (now() at time zone 'America/New_York')::date - 7, 'approved', true, 3500) returning id" | head -1 | tr -d '[:space:]')
if [ -z "$SIGNUP" ] || [ -z "$DROPIN" ]; then echo "FAIL: the race could not be set up"; exit 1; fi

charge_as_tara() { # the call, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
select set_config('request.jwt.claims', '{"sub":"$TARA","role":"authenticated"}', true);
set local role authenticated;
select 'got ' || ($1 ->> 'kind');
select pg_sleep($2);
commit;
SQL
}
OUT=$(mktemp)
charge_as_tara "public.admin_charge_junior_signup('$SIGNUP')" 3 > "$OUT" &
A=$!
sleep 1
B_OUT=$(charge_as_tara "public.admin_charge_junior_dropin('$DROPIN')" 0)
wait $A
A_OUT=$(cat "$OUT"); rm -f "$OUT"

LIVE=$(psql -tAqc "select count(*) from public.payments where (junior_signup_id = '$SIGNUP' or junior_dropin_id = '$DROPIN')
  and kind <> 'refund' and status in ('pending', 'processing', 'succeeded')" | tr -d '[:space:]')
echo "session A: $(echo "$A_OUT" | grep -oE 'got [a-z_]+|ERROR:.*' | head -1)"
echo "session B: $(echo "$B_OUT" | grep -oE 'got [a-z_]+|ERROR:.*' | head -1)"
if [ "$LIVE" = "1" ]; then
  echo "PASS: one live fee for one child in one class after two charges at once"
  exit 0
fi
echo "FAIL: $LIVE live fees for one child in one class (expected 1)"
exit 1
