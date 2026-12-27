#!/bin/bash
# app_versions_race.sh
#
# 20261130000005, and the sql-auditor's review of 2026-11-30: a report
# (report_app_version) checks that the account is not deleted and then
# writes its row; deleting the account (deleted_at set, whose trigger
# removes the row) can commit in between. The report takes the account row
# FOR SHARE, which conflicts with the deletion's UPDATE, so one waits for
# the other. Two orders, each with a throwaway account:
#
#   1. The deletion first, held open three seconds; the report one second
#      later waits, re-reads the row, finds it deleted and is refused.
#   2. The report first, held open three seconds; the deletion one second
#      later waits, and its trigger then sees the row and removes it.
#
# Without the lock, either order leaves a row for a deleted account. The
# resulting state is asserted, not the error: no row in both orders.

set -uo pipefail
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }
TMP=$(mktemp -d)

make_account() { # uuid
  psql -q -c "insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
    values ('$1', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'versionrace-$1@probe.test', 'x', now(), now(), now());
    insert into public.accounts (id, first_name, last_name, email, role)
    values ('$1', 'Version', 'Race', 'versionrace-$1@probe.test', 'member');" >/dev/null
}

report() { # uuid, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
select set_config('request.jwt.claims', '{"sub":"$1","role":"authenticated"}', true);
set local role authenticated;
select public.report_app_version('1.0.5', '20');
select 'reported';
select pg_sleep($2);
commit;
SQL
}

delete_account() { # uuid, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
update public.accounts set deleted_at = now() where id = '$1';
select 'deleted';
select pg_sleep($2);
commit;
SQL
}

rows_for() { psql -tAqc "select count(*) from public.app_versions where account_id = '$1'" | tr -d '[:space:]'; }

# 1. Deletion first.
U1=$(uuidgen | tr 'A-Z' 'a-z')
make_account "$U1"
delete_account "$U1" 3 > "$TMP/a1" &
A=$!
sleep 1
B1=$(report "$U1" 0)
wait $A
ROWS1=$(rows_for "$U1")

# 2. Report first.
U2=$(uuidgen | tr 'A-Z' 'a-z')
make_account "$U2"
report "$U2" 3 > "$TMP/b2" &
B=$!
sleep 1
A2=$(delete_account "$U2" 0)
wait $B
ROWS2=$(rows_for "$U2")

psql -q -c "delete from auth.users where email like 'versionrace-%@probe.test';" >/dev/null
A1=$(cat "$TMP/a1"); B2=$(cat "$TMP/b2")
rm -rf "$TMP"

did() { grep -oE 'reported|deleted|ERROR:.*' <<< "$1" | head -1 | tr -s ' '; }
ORDER1="$(did "$A1"), then $(did "$B1")"
ORDER2="$(did "$B2"), then $(did "$A2")"
echo "order 1, report after a deletion in flight: $ORDER1"
echo "order 2, deletion after a report in flight: $ORDER2"
FAIL=0
# Zero rows is also what a function that refuses every call leaves behind, so
# what each side did is checked too.
[ "$ORDER1" = "deleted, then ERROR: account_not_found" ] || { echo "FAIL: order 1 was \"$ORDER1\""; FAIL=1; }
[ "$ORDER2" = "reported, then deleted" ] || { echo "FAIL: order 2 was \"$ORDER2\""; FAIL=1; }
[ "$ROWS1" = "0" ] || { echo "FAIL: order 1 left $ROWS1 row(s) for a deleted account"; FAIL=1; }
[ "$ROWS2" = "0" ] || { echo "FAIL: order 2 left $ROWS2 row(s) for a deleted account"; FAIL=1; }
[ "$FAIL" -eq 0 ] && echo "PASS: no app version row for a deleted account, in either order"
exit $FAIL
