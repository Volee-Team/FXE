#!/bin/bash
# junior_dropin_space_race.sh
#
# Decision 0070 (20261213000001): in a program that does not need Tara's
# approval, a drop-in date with space is approved when asked. Two writers
# taking the last place on one date at once must not both get it.
# junior_request_dropins locks the session row FOR UPDATE, as junior_sign_up
# does for the cap, and admin_decide_dropin takes the same lock before its
# update (session first, then the drop-in), so the second waits for the
# first to commit and then counts its approved drop-in. Under the FOR SHARE
# the request held before, and with no session lock in Tara's approval, both
# would count the place free.
#
#   1. Two parents: a cap-1 session with nobody on it. The first parent's
#      call returns and holds its transaction open for three seconds; once
#      it is seen holding, the second asks for the same date. The first is
#      told approved and the second requested (in that order), the second
#      waited for the first, the stored rows agree, and Tara is told once,
#      about the child who waits.
#   2. Tara and a parent: another cap-1 session where the first parent's
#      date waits for her (data). Tara's Approve holds its transaction open
#      for three seconds; once it is seen holding, the second parent asks
#      for that date and must be told requested (the place is Tara's
#      approval's).
#
# Asserted on the rows (hard rule 9).
#
# Usage: bash tests/sql/junior_dropin_space_race.sh
set -uo pipefail
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }
TMP=$(mktemp -d)
FAIL=0
TARA=11111111-1111-1111-1111-111111111111

PREV=$(psql -tAqc "select coalesce((select value from public.app_settings where key = 'junior_waiver_version'), '<none>');" | tr -d '[:space:]')

# Clean up the probe's own rows only, however the script ends.
cleanup() {
  psql -q <<'SQL' >/dev/null 2>&1
delete from public.notifications nt using public.players p, public.accounts a
 where p.id = nt.entity_id and a.id = p.account_id and a.email like 'spacerace%@probe.test';
delete from public.junior_dropins d using public.junior_sessions j
 where j.id = d.session_id and j.title like 'SPACE RACE%';
delete from public.junior_sessions where title like 'SPACE RACE%';
delete from public.junior_programs where name = 'Space Race Dot';
delete from public.junior_waiver_acceptances w using public.accounts a
 where a.id = w.account_id and a.email like 'spacerace%@probe.test';
delete from public.players p using public.accounts a
 where a.id = p.account_id and a.email like 'spacerace%@probe.test';
delete from auth.users where email like 'spacerace%@probe.test';
SQL
  if [ "$PREV" = "<none>" ]; then
    psql -q -c "delete from public.app_settings where key = 'junior_waiver_version';" >/dev/null 2>&1
  else
    psql -q -c "update public.app_settings set value = '$PREV' where key = 'junior_waiver_version';" >/dev/null 2>&1
  fi
  psql -q -c "delete from public.waivers w where w.version = 'race-space' and w.kind = 'junior'
              and not exists (select 1 from public.junior_waiver_acceptances x where x.version = w.version);" >/dev/null 2>&1
  rm -rf "$TMP"
}
trap cleanup EXIT

psql -q <<'SQL'
insert into public.waivers (version, kind, title, organizer, body)
values ('race-space', 'junior', 'Race Probe Waiver', 'Probe', 'probe') on conflict do nothing;
insert into public.app_settings (key, value) values ('junior_waiver_version', 'race-space')
on conflict (key) do update set value = excluded.value;
SQL

# Two fresh parents with a card and a signed child each, a program that does
# not need approval, and two published cap-1 sessions a week out.
psql -q <<'SQL'
do $$
declare uid uuid; kid uuid; prog uuid; d date; i int;
begin
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Space Race Dot', '', false, 97) returning id into prog;
  d := public.new_york_date(now()) + 7;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (prog, 'SPACE RACE', d, d + 21, '16:00', '17:00', 1, 16000, 18000, 2000, 2500,
          now() - interval '2 days', now() - interval '1 day', 'published', now()),
         (prog, 'SPACE RACE TARA', d, d + 21, '17:00', '18:00', 1, 16000, 18000, 2000, 2500,
          now() - interval '2 days', now() - interval '1 day', 'published', now());
  for i in 1..2 loop
    uid := gen_random_uuid();
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
                            email_confirmed_at, created_at, updated_at)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
            'spacerace' || i || '@probe.test', 'x', now(), now(), now());
    insert into public.accounts (id, first_name, last_name, email, role, stripe_customer_id, card_last4)
    values (uid, 'Space', 'Racer' || i, 'spacerace' || i || '@probe.test', 'member', 'cus_space_race_' || i, '4242');
    perform set_config('request.jwt.claims', json_build_object('sub', uid)::text, true);
    select id into kid from public.add_my_child('Kid' || i, 'Spacerace', (public.new_york_date(now()) - interval '9 years')::date);
    perform public.accept_child_waiver(kid, 'race-space', 'Space Racer');
  end loop;
end $$;
SQL
SESSION=$(psql -tAc "select id from public.junior_sessions where title = 'SPACE RACE';" | tr -d '[:space:]')
SESSION2=$(psql -tAc "select id from public.junior_sessions where title = 'SPACE RACE TARA';" | tr -d '[:space:]')
DAY=$(psql -tAc "select first_date from public.junior_sessions where id = '$SESSION';" | tr -d '[:space:]')
uid_of() { psql -tAc "select id from public.accounts where email = 'spacerace$1@probe.test';" | tr -d '[:space:]'; }
kid_of() { psql -tAc "select id from public.players where account_id = '$(uid_of "$1")' and kind = 'junior';" | tr -d '[:space:]'; }

as() { # account id, statement, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
select set_config('request.jwt.claims', '{"sub":"$1","role":"authenticated"}', true);
set local role authenticated;
$2
select pg_sleep($3);
commit;
SQL
}
answer() { grep -oE 'ERROR: +[a-z_]+|approved|requested' "$1" | head -1; }
# The first call has returned and its transaction is still open (asleep,
# holding what it locked): only then does the second start, so the order is
# fixed and the two overlap. A second that waits on no lock ends at once.
first_holds() {
  for _ in $(seq 1 100); do
    [ "$(psql -tAc "select count(*) from pg_stat_activity where state = 'active' and query like '%pg_sleep(3)%'
                     and pid <> pg_backend_pid();" | tr -d '[:space:]')" = "1" ] && return 0
    sleep 0.1
  done
  echo "FAIL: the first call never reached its hold"; FAIL=1
}
U1=$(uid_of 1); K1=$(kid_of 1); U2=$(uid_of 2); K2=$(kid_of 2)

# ---- 1. two parents
as "$U1" "select status from public.junior_request_dropins('$SESSION', '$K1', array['$DAY'::date]);" 3 > "$TMP/a" &
A=$!
first_holds
START=$(date +%s)
as "$U2" "select status from public.junior_request_dropins('$SESSION', '$K2', array['$DAY'::date]);" 0 > "$TMP/b"
WAITED=$(( $(date +%s) - START ))
wait $A
SAID="$(answer "$TMP/a"),$(answer "$TMP/b")"
GOT=$(psql -tAc "select coalesce(string_agg(status, ',' order by status), '') from public.junior_dropins
                  where session_id = '$SESSION' and class_date = '$DAY';" | tr -d '[:space:]')
TOLD=$(psql -tAc "select count(*) from public.notifications nt
                   join public.junior_dropins d on d.player_id = nt.entity_id
                  where nt.type = 'dropin_request' and d.session_id = '$SESSION' and d.status = 'requested';" | tr -d '[:space:]')
ADMINS=$(psql -tAc "select count(*) from public.accounts where role = 'admin';" | tr -d '[:space:]')
TOLD_ALL=$(psql -tAc "select count(*) from public.notifications nt
                       join public.junior_dropins d on d.player_id = nt.entity_id
                      where nt.type = 'dropin_request' and d.session_id = '$SESSION';" | tr -d '[:space:]')
printf '  two parents: first and second told %s (want approved,requested); the second waited %ss (want 1 or more); stored %s (want approved,requested); admins told about the waiting child %s, in all %s (want %s and %s)\n' \
  "$SAID" "$WAITED" "$GOT" "$TOLD" "$TOLD_ALL" "$ADMINS" "$ADMINS"
[ "$SAID" = "approved,requested" ] || { echo "FAIL: two parents: first then second answered $SAID, expected approved,requested"; FAIL=1; }
[ "$WAITED" -ge 1 ] || { echo "FAIL: two parents: the second call waited ${WAITED}s: it did not wait for the first"; FAIL=1; }
[ "$GOT" = "approved,requested" ] || { echo "FAIL: two parents: rows $GOT, expected approved,requested"; FAIL=1; }
[ "$TOLD" = "$ADMINS" ] && [ "$TOLD_ALL" = "$ADMINS" ] \
  || { echo "FAIL: two parents: admins told $TOLD about the waiting child and $TOLD_ALL in all, expected $ADMINS each"; FAIL=1; }

# ---- 2. Tara's Approve and a parent at once
WAIT_ID=$(psql -tAc "insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
                      values ('$SESSION2', '$(kid_of 1)', '$(uid_of 1)', '$DAY', 'requested', false, 2500) returning id;" | head -1 | tr -d '[:space:]')
as "$TARA" "select status from public.admin_decide_dropin('$WAIT_ID', true);" 3 > "$TMP/t" &
T=$!
first_holds
as "$U2" "select status from public.junior_request_dropins('$SESSION2', '$K2', array['$DAY'::date]);" 0 > "$TMP/p"
wait $T
GOT2=$(psql -tAc "select string_agg(d.status, ',' order by d.player_id = '$(kid_of 1)' desc)
                   from public.junior_dropins d where d.session_id = '$SESSION2' and d.class_date = '$DAY';" | tr -d '[:space:]')
printf '  Tara and a parent: Tara %s, the parent told %s, stored (hers first) %s (want approved, requested, approved,requested)\n' \
  "$(answer "$TMP/t")" "$(answer "$TMP/p")" "$GOT2"
[ "$(answer "$TMP/t")" = "approved" ] || { echo "FAIL: Tara and a parent: Tara's Approve answered $(answer "$TMP/t")"; FAIL=1; }
[ "$(answer "$TMP/p")" = "requested" ] || { echo "FAIL: Tara and a parent: the parent was told $(answer "$TMP/p"), expected requested"; FAIL=1; }
[ "$GOT2" = "approved,requested" ] || { echo "FAIL: Tara and a parent: rows $GOT2, expected approved,requested"; FAIL=1; }

echo ""
[ "$FAIL" -eq 0 ] && echo "PASS: the last place taken at once by two parents, or by Tara's Approve and a parent: one approved, one waiting for Tara"
exit $FAIL
