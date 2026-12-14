#!/bin/bash
# junior_dropin_space_race.sh
#
# Decision 0070 (20261213000001): in a program that does not need Tara's
# approval, a drop-in date with space is approved when asked. Two parents
# asking for the last place on one date at once must not both get it.
# junior_request_dropins locks the session row FOR UPDATE, as junior_sign_up
# does for the cap, so the second waits for the first to commit and then
# counts its approved drop-in. Under the FOR SHARE it held before, both
# would count the place free and both be approved.
#
#   A session with a cap of 1 and nobody on it. The first parent's call holds
#   its transaction open for three seconds; the second parent asks for the
#   same date one second in. Exactly one approved, one requested, and Tara
#   told once, about the child who waits.
#
# Asserted on the rows (hard rule 9).
#
# Usage: bash tests/sql/junior_dropin_space_race.sh
set -uo pipefail
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }
TMP=$(mktemp -d)
FAIL=0

PREV=$(psql -tAqc "select coalesce((select value from public.app_settings where key = 'junior_waiver_version'), '<none>');" | tr -d '[:space:]')
psql -q <<'SQL'
insert into public.waivers (version, kind, title, organizer, body)
values ('race-space', 'junior', 'Race Probe Waiver', 'Probe', 'probe') on conflict do nothing;
insert into public.app_settings (key, value) values ('junior_waiver_version', 'race-space')
on conflict (key) do update set value = excluded.value;
SQL

# Two fresh parents with a card and a signed child each, a program that does
# not need approval, and a published cap-1 session a week out.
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
DAY=$(psql -tAc "select first_date from public.junior_sessions where id = '$SESSION';" | tr -d '[:space:]')

ask() { # parent number, seconds to hold the transaction open
  local uid kid
  uid=$(psql -tAc "select id from public.accounts where email = 'spacerace$1@probe.test';" | tr -d '[:space:]')
  kid=$(psql -tAc "select id from public.players where account_id = '$uid' and kind = 'junior';" | tr -d '[:space:]')
  psql -tAq <<SQL 2>&1
begin;
select set_config('request.jwt.claims', '{"sub":"$uid","role":"authenticated"}', true);
set local role authenticated;
select status from public.junior_request_dropins('$SESSION', '$kid', array['$DAY'::date]);
select pg_sleep($2);
commit;
SQL
}

ask 1 3 > "$TMP/a" &
A=$!
sleep 1
ask 2 0 > "$TMP/b"
wait $A

GOT=$(psql -tAc "select coalesce(string_agg(status, ',' order by status), '') from public.junior_dropins
                  where session_id = '$SESSION' and class_date = '$DAY';" | tr -d '[:space:]')
TOLD=$(psql -tAc "select count(*) from public.notifications nt
                   join public.junior_dropins d on d.player_id = nt.entity_id
                  where nt.type = 'dropin_request' and d.session_id = '$SESSION' and d.status = 'requested';" | tr -d '[:space:]')
ADMINS=$(psql -tAc "select count(*) from public.accounts where role = 'admin';" | tr -d '[:space:]')
TOLD_ALL=$(psql -tAc "select count(*) from public.notifications nt
                       join public.junior_dropins d on d.player_id = nt.entity_id
                      where nt.type = 'dropin_request' and d.session_id = '$SESSION';" | tr -d '[:space:]')
printf '  first: %-10s second: %-10s rows: %s (want approved,requested)\n' \
  "$(grep -oE 'ERROR: +[a-z_]+|approved|requested' "$TMP/a" | head -1)" \
  "$(grep -oE 'ERROR: +[a-z_]+|approved|requested' "$TMP/b" | head -1)" "$GOT"
printf '  admins told about the waiting child: %s, in all: %s (want %s and %s)\n' "$TOLD" "$TOLD_ALL" "$ADMINS" "$ADMINS"
[ "$GOT" = "approved,requested" ] || { echo "FAIL: the last place: rows $GOT, expected approved,requested"; FAIL=1; }
[ "$TOLD" = "$ADMINS" ] && [ "$TOLD_ALL" = "$ADMINS" ] \
  || { echo "FAIL: admins told $TOLD about the waiting child and $TOLD_ALL in all, expected $ADMINS each"; FAIL=1; }

# Clean up the probe's own rows only.
psql -q <<SQL >/dev/null
delete from public.notifications nt using public.players p, public.accounts a
 where p.id = nt.entity_id and a.id = p.account_id and a.email like 'spacerace%@probe.test';
delete from public.junior_dropins where session_id = '$SESSION';
delete from public.junior_sessions where id = '$SESSION';
delete from public.junior_programs where name = 'Space Race Dot';
delete from public.junior_waiver_acceptances w using public.accounts a
 where a.id = w.account_id and a.email like 'spacerace%@probe.test';
delete from public.players p using public.accounts a
 where a.id = p.account_id and a.email like 'spacerace%@probe.test';
delete from auth.users where email like 'spacerace%@probe.test';
SQL
if [ "$PREV" = "<none>" ]; then
  psql -q -c "delete from public.app_settings where key = 'junior_waiver_version';" >/dev/null
else
  psql -q -c "update public.app_settings set value = '$PREV' where key = 'junior_waiver_version';" >/dev/null
fi
psql -q -c "delete from public.waivers w where w.version = 'race-space' and w.kind = 'junior'
            and not exists (select 1 from public.junior_waiver_acceptances x where x.version = w.version);" >/dev/null
rm -rf "$TMP"

echo ""
[ "$FAIL" -eq 0 ] && echo "PASS: two parents asking for the last place at once: one approved, one waiting for Tara, and Tara told once"
exit $FAIL
