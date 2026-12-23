#!/bin/bash
# request_notify_race.sh
#
# 20261211000004 (issue #203, ask 1): a parent's new program approval
# request, or a drop-in call that creates a date waiting for Tara, tells
# every admin once. "New" is decided by the insert itself:
# request_program_approval asks the inserted row (xmax = 0) and
# junior_request_dropins collects the dates its insert returned, so two taps
# at once cannot both see "nothing yet" and both tell Tara. A check before
# the insert would: the second tap's check runs while the first tap's row is
# still uncommitted.
#
# Since 20261213000001 (decision 0070) junior_request_dropins holds the
# session row FOR UPDATE, so two drop-in taps on one session run one after
# the other whatever decides "new": the drop-in half now pins the outcome
# (each admin told once), and the program approval half still pins the
# insert's own answer. The session's program needs approval, so its dates
# wait for Tara (in one that does not, an open date tells nobody).
#
#   The parent's first tap holds its transaction open for three seconds; a
#   second, identical tap starts one second in. Once for a program approval,
#   once for a drop-in on the same new date. Each admin must hold exactly one
#   notification of each kind about the child.
#   Then the cap of 10 at its edge: a parent at 9 asks for 5 new children at
#   once; exactly 10 notices in all, and all 5 requests saved.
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
# Put everything back however the script ends, Ctrl-C included: this one
# changes settings or seed rows that every other probe reads.
cleanup() {
  wait
  local id
  for id in UID_ KID SESSION; do [ -n "${!id:-}" ] || printf -v "$id" '%s' 00000000-0000-0000-0000-000000000000; done
  psql -q <<SQL >/dev/null
delete from public.notifications nt using public.players p where p.id = nt.entity_id and p.account_id = '$UID_';
delete from public.junior_dropins where player_id = '$KID';
delete from public.program_approvals a using public.players p where p.id = a.player_id and p.account_id = '$UID_';
delete from public.junior_sessions where id = '$SESSION';
delete from public.junior_programs where name = 'Notify Race Elite';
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
}
trap cleanup EXIT
psql -q <<'SQL'
insert into public.waivers (version, kind, title, organizer, body)
values ('race-notify', 'junior', 'Race Probe Waiver', 'Probe', 'probe') on conflict do nothing;
insert into public.app_settings (key, value) values ('junior_waiver_version', 'race-notify')
on conflict (key) do update set value = excluded.value;
SQL

# A fresh parent with a card, a signed child, a program Tara approves, and a
# published session of it next week.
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
  values ('Notify Race Elite', '', true, 95);
  -- A program that asks Tara for every drop-in date: one that does not
  -- approves a date with space at once and tells nobody (decision 0070).
  select id into prog from public.junior_programs where name = 'Notify Race Elite';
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

# The cap at the edge: the parent is brought to 9 notices (add, ask,
# remove), then asks for 5 new children at once, each holding its
# transaction open. junior_request_alert_allowed's advisory lock makes them
# count one after the other: exactly one more notice, 10 in all. Without it
# each counts 9 and all 5 tell Tara (14).
BURST=5
psql -q <<SQL >/dev/null
do \$\$
declare kid uuid; i int := 0;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', '$UID_'::uuid)::text, true);
  while (select coalesce(max(x.n), 0) from (select count(*) as n from public.notifications nt
           join public.players p on p.id = nt.entity_id
          where p.account_id = '$UID_' and nt.type in ('program_request', 'dropin_request')
          group by nt.account_id) x) < 9 loop
    i := i + 1;
    select id into kid from public.add_my_child('Pre' || i, 'Notifyrace', (public.new_york_date(now()) - interval '9 years')::date);
    perform public.request_program_approval(kid, '$ELITE');
    perform public.remove_my_child(kid);
  end loop;
  for i in 1..$BURST loop
    perform public.add_my_child('Burst' || i, 'Notifyrace', (public.new_york_date(now()) - interval '9 years')::date);
  end loop;
end \$\$;
SQL
for i in $(seq 1 "$BURST"); do
  B=$(psql -tAc "select id from public.players where account_id = '$UID_' and first_name = 'Burst$i' and is_active;" | tr -d '[:space:]')
  as_parent "select public.request_program_approval('$B', '$ELITE'); select 'done';" 2 > "$TMP/burst$i" &
done
wait
CAPPED=$(psql -tAc "select string_agg((select count(*) from public.notifications nt join public.players p on p.id = nt.entity_id
                                        where nt.account_id = a.id and p.account_id = '$UID_'
                                          and nt.type in ('program_request', 'dropin_request'))::text, ',' order by a.id)
                      from public.accounts a where a.role = 'admin';" | tr -d '[:space:]')
WANT10=$(psql -tAc "select string_agg('10', ',') from public.accounts where role = 'admin';" | tr -d '[:space:]')
SAVED=$(psql -tAc "select count(*) from public.program_approvals a join public.players p on p.id = a.player_id
                    where p.account_id = '$UID_' and p.first_name like 'Burst%' and a.status = 'requested';" | tr -d '[:space:]')
printf '  %-34s %s at once from 9: each admin told %s in all (want %s); requests saved %s (want %s)\n' \
  "the cap under concurrency" "$BURST" "$CAPPED" "$WANT10" "$SAVED" "$BURST"
[ "$CAPPED" = "$WANT10" ] || { echo "FAIL: the cap under concurrency: admins told $CAPPED, expected $WANT10"; FAIL=1; }
[ "$SAVED" = "$BURST" ] || { echo "FAIL: the cap under concurrency: $SAVED of $BURST requests saved"; FAIL=1; }

echo ""
[ "$FAIL" -eq 0 ] && echo "PASS: two first taps at once tell each admin once, for a program approval and for a drop-in; the cap holds at exactly 10 under concurrency"
exit $FAIL
