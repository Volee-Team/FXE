#!/bin/bash
# junior_delete_race.sh
#
# 20261203000003, L1 (decision 0063, "Review"). A parent deleting their
# account while Tara flips the same family's membership. The deletion
# trigger (accounts_deleted_cancel_junior) used to take the child's sign-up
# first and the players after (delete_my_account's own UPDATE), while Tara's
# switch takes the adult, then the child, then the child's sign-up
# (follow_junior_membership): opposite orders, a deadlock. The trigger now
# locks the family's players first, adult then children, as Tara's path
# does.
#
# Session B plays delete_my_account's two statements with a pause between
# them; session A is Tara's admin_set_membership in that pause. Both must
# finish, neither with a deadlock.
#
# Usage: bash tests/sql/junior_delete_race.sh

set -uo pipefail
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }

PREV=$(psql -tAqc "select coalesce((select value from public.app_settings where key = 'junior_waiver_version'), '<none>');" | tr -d '[:space:]')
TMP=$(mktemp -d)
# Put everything back however the script ends, Ctrl-C included: this one
# changes settings or seed rows that every other probe reads.
cleanup() {
  wait
  local id
  for id in SESSION ACCT; do [ -n "${!id:-}" ] || printf -v "$id" '%s' 00000000-0000-0000-0000-000000000000; done
  psql -q <<SQL >/dev/null
delete from public.junior_session_signups where session_id = '$SESSION';
delete from public.junior_sessions where id = '$SESSION';
delete from public.junior_waiver_acceptances where account_id = '$ACCT';
delete from public.players where account_id = '$ACCT';
delete from auth.users where email = 'jrdelrace@probe.test';
SQL
  if [ "$PREV" = "<none>" ]; then
    psql -q -c "delete from public.app_settings where key = 'junior_waiver_version';" >/dev/null
  else
    psql -q -c "update public.app_settings set value = '$PREV' where key = 'junior_waiver_version';" >/dev/null
  fi
  psql -q -c "delete from public.waivers w where w.version = 'race-del' and w.kind = 'junior'
              and not exists (select 1 from public.junior_waiver_acceptances x where x.version = w.version);" >/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT
SETUP=$(psql -tAq <<'SQL'
insert into public.waivers (version, kind, title, organizer, body)
values ('race-del', 'junior', 'Race Probe Waiver', 'Probe', 'probe') on conflict do nothing;
insert into public.app_settings (key, value) values ('junior_waiver_version', 'race-del')
on conflict (key) do update set value = excluded.value;
do $$
declare uid uuid := gen_random_uuid(); adult uuid; kid uuid; s uuid; mon date;
begin
  mon := current_date + ((8 - extract(isodow from current_date)::int) % 7) + 7;
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
  values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          'jrdelrace@probe.test', 'x', now(), now(), now());
  insert into public.accounts (id, first_name, last_name, email, role) values (uid, 'Del', 'Race', 'jrdelrace@probe.test', 'member');
  insert into public.players (account_id, kind, first_name, last_name, adult_rating, is_member)
  values (uid, 'adult', 'Del', 'Race', '3.5', true) returning id into adult;
  perform set_config('request.jwt.claims', json_build_object('sub', uid)::text, true);
  select id into kid from public.add_my_child('Kid', 'Race', (current_date - interval '8 years')::date);
  perform public.accept_child_waiver(kid, 'race-del', 'Del Race');
  perform set_config('request.jwt.claims', '', true);
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  select g.id, 'DELETE RACE', mon, mon + 21, '16:00', '17:00', 8, 16000, 18000, 2000, 2500,
         now() - interval '1 day', now() - interval '1 day', 'published', now()
    from public.junior_programs g where g.name = 'Orange Dot' returning id into s;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s, kid, uid, 'in', 'parent', true, 16000);
end $$;
SQL
)
IDS=$(psql -tAqc "select a.id || ' ' || p.id || ' ' || s.id from public.accounts a
                  join public.players p on p.account_id = a.id and p.kind = 'adult'
                  join public.junior_sessions s on s.title = 'DELETE RACE'
                 where a.email = 'jrdelrace@probe.test';" | tr -d '\r')
read -r ACCT ADULT SESSION <<<"$IDS"

# B: delete_my_account's account UPDATE (the trigger fires), a pause, then its players UPDATE.
(
  psql -v ON_ERROR_STOP=1 -tA > "$TMP/b" 2>&1 <<SQL
begin;
select set_config('request.jwt.claims', json_build_object('sub', '$ACCT')::text, true);
update public.accounts set deleted_at = now() where id = '$ACCT';
select pg_sleep(2);
update public.players set is_active = false where account_id = '$ACCT';
commit;
SQL
) &
sleep 0.7
# A: Tara's membership switch on the same family, inside B's pause.
psql -tA > "$TMP/a" 2>&1 <<SQL
select set_config('request.jwt.claims', json_build_object('sub', '11111111-1111-1111-1111-111111111111')::text, false);
select (public.admin_set_membership('$ADULT', false)).is_member;
SQL
wait

DEADLOCK=$(cat "$TMP/a" "$TMP/b" | grep -c 'deadlock detected')
AERR=$(grep -c 'ERROR' "$TMP/a")
BERR=$(grep -c 'ERROR' "$TMP/b")
DELETED=$(psql -tAc "select (deleted_at is not null) from public.accounts where id = '$ACCT';" | tr -d '[:space:]')
ENDSTATE=$(psql -tAc "select s.status || '/' || p.is_member from public.junior_session_signups s
                      join public.players p on p.id = s.player_id where s.session_id = '$SESSION';" | tr -d '[:space:]')
echo ""
echo "  deadlocks              : $DEADLOCK   (must be 0)"
echo "  Tara's switch errors   : $AERR   (must be 0)"
echo "  deletion errors        : $BERR   (must be 0)"
echo "  account deleted        : $DELETED   (must be t)"
echo "  sign-up / child member : $ENDSTATE   (must be canceled/false)"
echo ""

FAIL=0
[ "$DEADLOCK" = "0" ] || { echo "FAIL: a deletion and Tara's membership switch deadlocked"; FAIL=1; }
[ "$AERR" = "0" ] && [ "$BERR" = "0" ] || { echo "FAIL: one side errored"; FAIL=1; }
[ "$DELETED" = "t" ] || { echo "FAIL: the deletion did not land"; FAIL=1; }
[ "$ENDSTATE" = "canceled/false" ] || { echo "FAIL: end state $ENDSTATE, expected the sign-up given back and the child no member"; FAIL=1; }
[ "$FAIL" -eq 0 ] && echo "PASS: a deletion and Tara's membership switch on one family, at once, both go through"
exit $FAIL
