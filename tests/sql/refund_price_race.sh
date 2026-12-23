#!/bin/bash
# refund_price_race.sh
#
# 20261223000001 under concurrency: a clinic fee of $18 was refunded in full,
# and Tara sets a new price. Each pair runs both ways round, the first held
# open three seconds. The state is asserted, not the error.
#
#   1  Set $28 held, Charge a second later: Charge waits, then charges $28.
#   2  Charge at $28 held, Set $30 a second later: Set waits and is refused,
#      so the price is still what was charged.
#   3  The refund comes undone, held; stripe-charge claims the new fee: the
#      claim waits and takes nothing, so nothing is sent.
#   4  stripe-charge's claim held; the refund comes undone: the claimed fee is
#      on its way to Stripe and cannot be called back, so it is left alone and
#      stands for the booking. Tara then refunds the first fee again.
#
# The claim is stripe-charge's own UPDATE (supabase/functions/stripe-charge).
# It flips payments_enabled and gives Dana a card, and puts both back.
set -uo pipefail
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }
one() { psql -tAqc "$1" | head -1 | tr -d '[:space:]'; }
TARA=11111111-1111-1111-1111-111111111111
DANA=66666666-6666-6666-6666-666666666666
DANA_P=a0000000-0000-0000-0000-000000000004
NOBODY=00000000-0000-0000-0000-000000000000
CLINIC=""; REG=""
WAS_ON=$(one "select value from public.app_settings where key = 'payments_enabled'")
WAS_AT=$(psql -tAqc "select coalesce((select value from public.app_settings where key = 'payments_enabled_at'), '-')" | head -1)
read -r OLD_CUS OLD_LAST4 <<<"$(psql -tAqc "select coalesce(stripe_customer_id, '-'), coalesce(card_last4, '-') from public.accounts where id = '$DANA'" | tr '|' ' ')"
TMP=$(mktemp -d)

cleanup() {
  wait
  psql -q <<SQL >/dev/null
delete from public.payments where registration_id = '${REG:-$NOBODY}' and kind = 'refund';
delete from public.payments where registration_id = '${REG:-$NOBODY}';
delete from public.registrations where id = '${REG:-$NOBODY}';
delete from public.clinics where id = '${CLINIC:-$NOBODY}';
update public.app_settings set value = '$WAS_ON' where key = 'payments_enabled';
delete from public.app_settings where key = 'payments_enabled_at' and '$WAS_AT' = '-';
update public.app_settings set value = '$WAS_AT' where key = 'payments_enabled_at' and '$WAS_AT' <> '-';
update public.accounts set stripe_customer_id = nullif('$OLD_CUS', '-'), card_last4 = nullif('$OLD_LAST4', '-') where id = '$DANA';
SQL
  rm -rf "$TMP"
}
trap cleanup EXIT

psql -q <<SQL >/dev/null
update public.app_settings set value = 'true' where key = 'payments_enabled';
insert into public.app_settings (key, value) values ('payments_enabled_at', (now() - interval '30 days')::text)
on conflict (key) do update set value = excluded.value;
update public.accounts set stripe_customer_id = 'cus_race_dana', card_last4 = '4242' where id = '$DANA';
SQL
CLINIC=$(one "insert into public.clinics (name, audience, category, description, starts_at, ends_at, member_opens_at, public_opens_at, internal_capacity, status, duration_minutes)
  values ('RACE refund price', 'coed', 'Clinic', 'race probe', now() - interval '3 hours', now() - interval '2 hours',
          now() - interval '5 days', now() - interval '4 days', 8, 'published', 60) returning id")
REG=$(one "insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
  values ('$CLINIC', '$DANA_P', 'in', 'self', 1800, true, 60) returning id")

# The \$18 fee, paid and refunded in full; the price back at \$18.
fresh() {
  psql -q <<SQL >/dev/null
delete from public.payments where registration_id = '$REG' and kind = 'refund';
delete from public.payments where registration_id = '$REG';
update public.registrations set price_cents_charged = 1800, price_set_by_admin = false, paid = false where id = '$REG';
insert into public.payments (registration_id, account_id, kind, amount_cents, status, livemode, stripe_payment_intent_id)
values ('$REG', '$DANA', 'clinic_fee', 1800, 'succeeded', true, 'pi_refund_price_race');
insert into public.payments (registration_id, account_id, kind, amount_cents, status, livemode, stripe_refund_id, refunds_payment_id)
select registration_id, account_id, 'refund', 1800, 'succeeded', true, 're_refund_price_race', id
  from public.payments where stripe_payment_intent_id = 'pi_refund_price_race';
SQL
}
as_tara() { # sql, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
select set_config('request.jwt.claims', '{"sub":"$TARA","role":"authenticated"}', true);
set local role authenticated;
$1
select pg_sleep($2);
commit;
SQL
}
as_server() { # sql, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
$1
select pg_sleep($2);
commit;
SQL
}
set_price() { echo "select 'price ' || (public.admin_set_registration_price('$REG', $1)).price_cents_charged;"; }
CHARGE="select 'charged ' || (public.admin_charge_player('$REG') ->> 'amount_cents');"
UNDONE="update public.payments set status = 'failed' where stripe_refund_id = 're_refund_price_race';"
CLAIM="update public.payments set status = 'processing', first_attempted_at = now() where registration_id = '$REG' and kind <> 'refund' and amount_cents = 2800 and status = 'pending';"
state() { # the price, then each fee that is not a refund, oldest price first
  psql -tAqc "select (select price_cents_charged from public.registrations where id = '$REG') || ':' ||
    string_agg(amount_cents || ' ' || status || case when replaced_at is null then '' else ' replaced' end, ', ' order by amount_cents)
    from public.payments where registration_id = '$REG' and kind <> 'refund'" | head -1
}
FAIL=0
check() { # name, want, got
  echo "  $1: $3"
  [ "$2" = "$3" ] || { echo "FAIL: $1: want $2"; FAIL=1; }
}

fresh
as_tara "$(set_price 2800)" 3 > "$TMP/a" & A=$!; sleep 1
as_tara "$CHARGE" 0 > "$TMP/b"; wait $A
check "1 set, then charge" "2800:1800 succeeded replaced, 2800 pending" "$(state)"

fresh
as_tara "$(set_price 2800)" 0 > /dev/null
as_tara "$CHARGE" 3 > "$TMP/a" & A=$!; sleep 1
as_tara "$(set_price 3000)" 0 > "$TMP/b"; wait $A
check "2 charge, then set" "2800:1800 succeeded replaced, 2800 pending" "$(state)"

new_fee_waiting() { fresh; as_tara "$(set_price 2800)" 0 > /dev/null; as_tara "$CHARGE" 0 > /dev/null; }
new_fee_waiting
as_server "$UNDONE" 3 > "$TMP/a" & A=$!; sleep 1
as_server "$CLAIM" 0 > "$TMP/b"; wait $A
check "3 undone, then claim" "2800:1800 succeeded, 2800 canceled replaced" "$(state)"

new_fee_waiting
as_server "$CLAIM" 3 > "$TMP/a" & A=$!; sleep 1
as_server "$UNDONE" 0 > "$TMP/b"; wait $A
check "4 claim, then undone" "2800:1800 succeeded replaced, 2800 processing" "$(state)"

[ "$FAIL" -eq 0 ] && echo "PASS: one fee stands for the booking after each race, and a fee that could still be stopped is never sent"
exit $FAIL
