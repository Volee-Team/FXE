#!/bin/bash
# dropin_answer_race.sh
#
# Decision 0072: Tara hears when a parent gives up a drop-in she had approved,
# and hears nothing about a request she never answered. Her answer and the
# parent's cancel can land together, so the cancel has to know what the
# drop-in was at the moment it took it. It reads that under the row's lock.
#
#   The first call holds its transaction open for three seconds; the second
#   starts one second in.
#   Yes then cancel: the drop-in was approved, so she is told once.
#   Cancel then yes: it never was, so she is told nothing and her yes is
#   refused (dropin_not_open).
#   Cancel twice: told once.
#
# Without `for update` in junior_cancel_dropin the first row reads 'requested'
# from before her yes, and she is told nothing about a spot she had filled.
#
# Asserted on the row and the notices, never on the error alone (hard rule 9).
#
# Usage: bash tests/sql/dropin_answer_race.sh
set -uo pipefail
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }
EMAIL=dropinrace@probe.test
TARA=11111111-1111-1111-1111-111111111111
TMP=$(mktemp -d)
FAIL=0

# Put everything back however the script ends, Ctrl-C included.
cleanup() {
  wait
  local id
  for id in UID_ KID SESSION; do [ -n "${!id:-}" ] || printf -v "$id" '%s' 00000000-0000-0000-0000-000000000000; done
  psql -q <<SQL >/dev/null
delete from public.notifications where entity_id = '$KID' or account_id = '$UID_';
delete from public.junior_dropins where session_id = '$SESSION';
delete from public.junior_sessions where id = '$SESSION';
delete from public.junior_programs where name = 'Dropin Race Red';
delete from public.players where account_id = '$UID_';
delete from auth.users where email = '$EMAIL';
SQL
  rm -rf "$TMP"
}
trap cleanup EXIT
psql -q <<SQL
do \$\$
declare uid uuid := gen_random_uuid(); prog uuid; d date;
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
                          email_confirmed_at, created_at, updated_at)
  values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          '$EMAIL', 'x', now(), now(), now());
  insert into public.accounts (id, first_name, last_name, email, role, stripe_customer_id, card_last4)
  values (uid, 'Dropin', 'Racer', '$EMAIL', 'member', 'cus_dropin_race', '4242');
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Dropin Race Red', '', false, 97) returning id into prog;
  d := public.new_york_date(now()) + 7;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (prog, 'DROPIN RACE', d, d + 21, '16:00', '17:00', 8, 16000, 18000, 2000, 2500,
          now() - interval '2 days', now() - interval '1 day', 'published', now());
  perform set_config('request.jwt.claims', json_build_object('sub', uid)::text, true);
  perform public.add_my_child('Dee', 'Dropinrace', (public.new_york_date(now()) - interval '9 years')::date);
end \$\$;
SQL
UID_=$(psql -tAc "select id from public.accounts where email = '$EMAIL';" | tr -d '[:space:]')
KID=$(psql -tAc "select id from public.players where account_id = '$UID_' and kind = 'junior';" | tr -d '[:space:]')
SESSION=$(psql -tAc "select id from public.junior_sessions where title = 'DROPIN RACE';" | tr -d '[:space:]')

as_user() { # account, statement, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
select set_config('request.jwt.claims', '{"sub":"$1","role":"authenticated"}', true);
set local role authenticated;
$2
select pg_sleep($3);
commit;
SQL
}
said() { grep -oE 'ERROR: +[a-z_]+|done' "$1" | head -1 | tr -s ' '; }
race() { # label, first account, first call, second account, second call, want "status|first|second|times Tara is told"
  psql -q -c "delete from public.notifications where entity_id = '$KID';
              delete from public.junior_dropins where session_id = '$SESSION';" >/dev/null
  DI=$(psql -tAqc "insert into public.junior_dropins (session_id, class_date, player_id, account_id, status, was_member, price_cents)
                   select '$SESSION', s.first_date, '$KID', '$UID_', 'requested', false, 2500
                     from public.junior_sessions s where s.id = '$SESSION' returning id;" | tr -d '[:space:]')
  as_user "$2" "select public.${3//DI/$DI}; select 'done';" 3 > "$TMP/a" &
  local A=$!
  sleep 1
  as_user "$4" "select public.${5//DI/$DI}; select 'done';" 0 > "$TMP/b"
  wait $A
  local got
  got="$(psql -tAc "select status from public.junior_dropins where id = '$DI';" | tr -d '[:space:]')|$(said "$TMP/a")|$(said "$TMP/b")|$(psql -tAc "select count(*) from public.notifications where account_id = '$TARA' and entity_id = '$KID' and type = 'player_canceled';" | tr -d '[:space:]')"
  printf '  %-26s %s\n' "$1" "$got"
  [ "$got" = "$6" ] || { echo "FAIL: $1: got $got, want $6"; FAIL=1; }
}
race "her yes, then the cancel" "$TARA" "admin_decide_dropin('DI', true)" "$UID_" "junior_cancel_dropin('DI')"      "canceled|done|done|1"
race "the cancel, then her yes" "$UID_" "junior_cancel_dropin('DI')"      "$TARA" "admin_decide_dropin('DI', true)" "canceled|done|ERROR: dropin_not_open|0"
race "the cancel twice"         "$UID_" "junior_cancel_dropin('DI')"      "$UID_" "junior_cancel_dropin('DI')"      "canceled|done|ERROR: dropin_not_open|0"

[ "$FAIL" -eq 0 ] && echo "PASS: Tara hears about a spot given up, and only that"
exit $FAIL
