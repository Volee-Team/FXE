#!/bin/bash
# request_notify_race.sh
#
# 20261211000004 (issue #203, ask 1): a parent's new program approval
# request, or a drop-in call that creates a date, tells every admin once.
# "New" is decided by the insert itself: request_program_approval asks the
# inserted row (xmax = 0) and junior_request_dropins collects the dates its
# insert returned, so two taps at once cannot both see "nothing yet" and
# both tell Tara. A check before the insert would: the second tap's check
# runs while the first tap's row is still uncommitted.
#
#   The parent's first tap holds its transaction open for three seconds; a
#   second, identical tap starts one second in. Once for a program approval,
#   once for a drop-in on the same new date. Each admin must hold exactly one
#   notification of each kind about the child.
#
# Asserted on the rows (hard rule 9).
#
# Usage: bash tests/sql/request_notify_race.sh
set -uo pipefail
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }
EMAIL=notifyrace@probe.test
TMP=$(mktemp -d)
FAIL=0

PREV=$(psql -tAqc "select coalesce((select value from public.app_settings where key = 'junior_waiver_version'), '<none>');" | tr -d '[:space:]')
psql -q <<'SQL'
insert into public.waivers (version, kind, title, organizer, body)
values ('race-notify', 'junior', 'Race Probe Waiver', 'Probe', 'probe') on conflict do nothing;
insert into public.app_settings (key, value) values ('junior_waiver_version', 'race-notify')
on conflict (key) do update set value = excluded.value;
SQL

# A fresh parent with a card, a signed child, a program Tara approves, and a
# published session next week.
psql -q <<SQL
do \$\$
declare uid uuid := gen_random_uuid(); kid uuid; prog uuid; d date;
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
                          email_confirmed_at, created_at, updated_at)
  values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          '$EMAIL', 'x', now(), now(), now());
  insert into public.accounts (id, first_name, last_name, email, role, stripe_customer_id, card_last4)
  values (uid, 'Notify', 'Racer', '$EMAIL', 'member', 'cus_notify_race', '4242');
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Notify Race Elite', '', true, 95), ('Notify Race Dot', '', false, 96);
  select id into prog from public.junior_programs where name = 'Notify Race Dot';
  d := public.new_york_date(now()) + 7;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (prog, 'NOTIFY RACE', d, d + 21, '16:00', '17:00', 8, 16000, 18000, 2000, 2500,
          now() - interval '2 days', now() - interval '1 day', 'published', now());
  perform set_config('request.jwt.claims', json_build_object('sub', uid)::text, true);
  select id into kid from public.add_my_child('Rae', 'Notifyrace', (public.new_york_date(now()) - interval '9 years')::date);
  perform public.accept_child_waiver(kid, 'race-notify', 'Notify Racer');
end \$\$;
SQL
UID_=$(psql -tAc "select id from public.accounts where email = '$EMAIL';" | tr -d '[:space:]')
KID=$(psql -tAc "select id from public.players where account_id = '$UID_' and kind = 'junior';" | tr -d '[:space:]')
ELITE=$(psql -tAc "select id from public.junior_programs where name = 'Notify Race Elite';" | tr -d '[:space:]')
SESSION=$(psql -tAc "select id from public.junior_sessions where title = 'NOTIFY RACE';" | tr -d '[:space:]')
DAY=$(psql -tAc "select first_date from public.junior_sessions where id = '$SESSION';" | tr -d '[:space:]')

as_parent() { # statement, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
select set_config('request.jwt.claims', '{"sub":"$UID_","role":"authenticated"}', true);
set local role authenticated;
$1
select pg_sleep($2);
commit;
SQL
}
told() { # type -> each admin's count about the child, "n,n"
  psql -tAc "select string_agg((select count(*) from public.notifications nt
                                 where nt.account_id = a.id and nt.type = '$1' and nt.entity_id = '$KID')::text, ',' order by a.id)
               from public.accounts a where a.role = 'admin';" | tr -d '[:space:]'
}
race() { # label, statement, type
  as_parent "$2" 3 > "$TMP/a" &
  local A=$!
  sleep 1
  as_parent "$2" 0 > "$TMP/b"
  wait $A
  local got want
  got=$(told "$3")
  want=$(psql -tAc "select string_agg('1', ',') from public.accounts where role = 'admin';" | tr -d '[:space:]')
  printf '  %-34s first: %-10s second: %-10s each admin told %s (want %s)\n' "$1" \
    "$(grep -oE 'ERROR: +[a-z_]+|done' "$TMP/a" | head -1)" "$(grep -oE 'ERROR: +[a-z_]+|done' "$TMP/b" | head -1)" "$got" "$want"
  [ "$got" = "$want" ] || { echo "FAIL: $1: admins told $got, expected $want"; FAIL=1; }
}

race "two first taps, program approval" \
     "select public.request_program_approval('$KID', '$ELITE'); select 'done';" program_request
race "two first taps, drop-in" \
     "select public.junior_request_dropins('$SESSION', '$KID', array['$DAY'::date]); select 'done';" dropin_request

# Clean up the probe's own rows only.
psql -q <<SQL >/dev/null
delete from public.notifications where entity_id = '$KID';
delete from public.junior_dropins where player_id = '$KID';
delete from public.program_approvals where player_id = '$KID';
delete from public.junior_sessions where id = '$SESSION';
delete from public.junior_programs where name in ('Notify Race Elite', 'Notify Race Dot');
delete from public.junior_waiver_acceptances where player_id = '$KID';
delete from public.players where account_id = '$UID_';
delete from auth.users where email = '$EMAIL';
SQL
if [ "$PREV" = "<none>" ]; then
  psql -q -c "delete from public.app_settings where key = 'junior_waiver_version';" >/dev/null
else
  psql -q -c "update public.app_settings set value = '$PREV' where key = 'junior_waiver_version';" >/dev/null
fi
psql -q -c "delete from public.waivers w where w.version = 'race-notify' and w.kind = 'junior'
            and not exists (select 1 from public.junior_waiver_acceptances x where x.version = w.version);" >/dev/null
rm -rf "$TMP"

echo ""
[ "$FAIL" -eq 0 ] && echo "PASS: two first taps at once tell each admin once, for a program approval and for a drop-in"
exit $FAIL
