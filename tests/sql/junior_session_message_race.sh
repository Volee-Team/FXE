#!/bin/bash
# junior_session_message_race.sh
#
# 20261211000003, and the sql-auditor's review of 2026-12-11: Message the
# group picks its recipients and writes a notification to each, and
# delete_my_account deletes the account's notifications. Each can commit
# while the other is in flight. The send takes every account it tells FOR
# SHARE, in the query that picks them, and re-checks deleted_at there, so a
# deletion that commits while the send waits is seen. Two orders, each with
# a throwaway pro account (every pro is in the group), on a throwaway
# published session:
#
#   1. The deletion first, held open three seconds; the send one second
#      later waits, re-reads the row, finds it deleted and skips it.
#   2. The send first, held open three seconds; the deletion one second
#      later waits, then deletes what the send wrote.
#
# Without the lock, or without the re-check in the locking query, order 1
# leaves Tara's message on a deleted account. The resulting state is asserted, not the error: no row in both
# orders.

set -uo pipefail
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }
TARA=11111111-1111-1111-1111-111111111111
STAMP="Group race $(date +%s)"
TMP=$(mktemp -d)

make_account() { # uuid
  psql -q -c "insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
    values ('$1', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'grouprace-$1@probe.test', 'x', now(), now(), now());
    insert into public.accounts (id, first_name, last_name, email, role)
    values ('$1', 'Group', 'Race', 'grouprace-$1@probe.test', 'pro');" >/dev/null
}

send() { # body, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
select set_config('request.jwt.claims', '{"sub":"$TARA","role":"authenticated"}', true);
set local role authenticated;
select public.admin_message_junior_session('$SESSION', '$1');
select 'sent';
select pg_sleep($2);
commit;
SQL
}

delete_account() { # uuid, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
select set_config('request.jwt.claims', '{"sub":"$1","role":"authenticated"}', true);
set local role authenticated;
select public.delete_my_account();
select 'deleted';
select pg_sleep($2);
commit;
SQL
}

rows_for() { psql -tAqc "select count(*) from public.notifications where account_id = '$1' and body like 'Group race %'" | tr -d '[:space:]'; }

SESSION=$(psql -tAqc "insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
    member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
    member_opens_at, public_opens_at, status, published_at)
  select id, 'Group race', current_date + 7, current_date + 7, '16:00', '17:00', 8, 16000, 18000, 2000, 2500,
         now(), now(), 'published', now() from public.junior_programs order by sort_order limit 1
  returning id" | head -1 | tr -d '[:space:]')

# 1. Deletion first.
U1=$(uuidgen | tr 'A-Z' 'a-z')
make_account "$U1"
delete_account "$U1" 3 > "$TMP/a1" &
A=$!
sleep 1
B1=$(send "$STAMP 1" 0)
wait $A
ROWS1=$(rows_for "$U1")

# 2. Send first.
U2=$(uuidgen | tr 'A-Z' 'a-z')
make_account "$U2"
send "$STAMP 2" 3 > "$TMP/b2" &
B=$!
sleep 1
A2=$(delete_account "$U2" 0)
wait $B
ROWS2=$(rows_for "$U2")

# Every row either send wrote, then the two throwaway accounts.
psql -q -c "delete from public.notifications where body like 'Group race %';
  delete from public.junior_sessions where id = '$SESSION';
  delete from public.players where account_id in (select id from public.accounts where email like 'grouprace-%');
  delete from public.accounts where id in ('$U1', '$U2');
  delete from auth.users where email like 'grouprace-%@probe.test';" >/dev/null
A1=$(cat "$TMP/a1"); B2=$(cat "$TMP/b2")
rm -rf "$TMP"

did() { grep -oE '^(sent|deleted)$|ERROR:.*' <<< "$1" | head -1 | tr -s ' '; }
ORDER1="$(did "$A1"), then $(did "$B1")"
ORDER2="$(did "$B2"), then $(did "$A2")"
echo "order 1, send after a deletion in flight: $ORDER1"
echo "order 2, deletion after a send in flight: $ORDER2"
FAIL=0
# Zero rows is also what a function that refuses every call leaves behind, so
# what each side did is checked too.
[ "$ORDER1" = "deleted, then sent" ] || { echo "FAIL: order 1 was \"$ORDER1\""; FAIL=1; }
[ "$ORDER2" = "sent, then deleted" ] || { echo "FAIL: order 2 was \"$ORDER2\""; FAIL=1; }
[ "$ROWS1" = "0" ] || { echo "FAIL: order 1 left $ROWS1 notification(s) on a deleted account"; FAIL=1; }
[ "$ROWS2" = "0" ] || { echo "FAIL: order 2 left $ROWS2 notification(s) on a deleted account"; FAIL=1; }
[ "$FAIL" -eq 0 ] && echo "PASS: no Message the group notification on a deleted account, in either order"
exit $FAIL
