#!/bin/bash
# message_everyone_race.sh
#
# 20261130000006, and the sql-auditor's review of 2026-11-30: Message
# everyone picks its recipients and writes a notification to each, and
# delete_my_account deletes the account's notifications. Each can commit
# while the other is in flight. The send takes every account it tells FOR
# SHARE, in the query that picks them, which conflicts with the deletion's
# UPDATE of the account row, so one waits for the other. Two orders, each
# with a throwaway member account:
#
#   1. The deletion first, held open three seconds; the send one second
#      later waits, re-reads the row, finds it deleted and skips it.
#   2. The send first, held open three seconds; the deletion one second
#      later waits, then deletes what the send wrote.
#
# Without the lock, either order leaves Tara's message on a deleted
# account. The resulting state is asserted, not the error: no row in both
# orders.

set -uo pipefail
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }
TARA=11111111-1111-1111-1111-111111111111
STAMP="Everyone race $(date +%s)"
TMP=$(mktemp -d)

make_account() { # uuid
  psql -q -c "insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
    values ('$1', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'everyonerace-$1@probe.test', 'x', now(), now(), now());
    insert into public.accounts (id, first_name, last_name, email, role)
    values ('$1', 'Everyone', 'Race', 'everyonerace-$1@probe.test', 'member');" >/dev/null
}

send() { # body, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
select set_config('request.jwt.claims', '{"sub":"$TARA","role":"authenticated"}', true);
set local role authenticated;
select public.admin_message_everyone('everyone', '$1');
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

rows_for() { psql -tAqc "select count(*) from public.notifications where account_id = '$1' and body like 'Everyone race %'" | tr -d '[:space:]'; }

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
psql -q -c "delete from public.notifications where body like 'Everyone race %';
  delete from public.players where account_id in (select id from public.accounts where email like 'everyonerace-%');
  delete from public.accounts where id in ('$U1', '$U2');
  delete from auth.users where email like 'everyonerace-%@probe.test';" >/dev/null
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
[ "$FAIL" -eq 0 ] && echo "PASS: no Message everyone notification on a deleted account, in either order"
exit $FAIL
