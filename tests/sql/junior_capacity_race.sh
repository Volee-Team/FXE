#!/bin/bash
# junior_capacity_race.sh
#
# Register for Session at the opening minute, tested for real (decision
# 0063). junior_sign_up decides a session's cap in one place, under the
# session row's FOR UPDATE lock, as register_for_clinic does for a clinic.
# Without the lock, concurrent sign-ups each count the places taken before
# any of them inserts, and the session overfills.
#
# Fires N concurrent psql processes, each a different parent with a signed
# child and a saved card, at one session with a cap of 3, and asserts that
# exactly 3 are in and every other one was told session_full with no row.
#
# Usage: bash tests/sql/junior_capacity_race.sh [concurrency]   (default 12)

set -uo pipefail
N=${1:-12}
CAP=3
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}

psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }

echo "Setting up: 1 session, cap $CAP, $N parents signing their child up at once"

PREV=$(psql -tAqc "select coalesce((select value from public.app_settings where key = 'junior_waiver_version'), '<none>');" | tr -d '[:space:]')
TMP=$(mktemp -d)
# Put everything back however the script ends, Ctrl-C included: this one
# changes settings or seed rows that every other probe reads.
cleanup() {
  wait
  local id
  for id in SESSION; do [ -n "${!id:-}" ] || printf -v "$id" '%s' 00000000-0000-0000-0000-000000000000; done
  psql -q <<SQL >/dev/null
delete from public.junior_session_signups where session_id = '$SESSION';
delete from public.junior_sessions where id = '$SESSION';
delete from public.junior_waiver_acceptances w using public.accounts a
 where a.id = w.account_id and a.email like 'jrracer%@probe.test';
delete from public.players p using public.accounts a
 where a.id = p.account_id and a.email like 'jrracer%@probe.test';
delete from auth.users where email like 'jrracer%@probe.test';
SQL
  if [ "$PREV" = "<none>" ]; then
    psql -q -c "delete from public.app_settings where key = 'junior_waiver_version';" >/dev/null
  else
    psql -q -c "update public.app_settings set value = '$PREV' where key = 'junior_waiver_version';" >/dev/null
  fi
  psql -q -c "delete from public.waivers w where w.version = 'race-p2' and w.kind = 'junior'
              and not exists (select 1 from public.junior_waiver_acceptances x where x.version = w.version);" >/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT
psql -q <<'SQL'
insert into public.waivers (version, kind, title, organizer, body)
values ('race-p2', 'junior', 'Race Probe Waiver', 'Probe', 'probe') on conflict do nothing;
insert into public.app_settings (key, value) values ('junior_waiver_version', 'race-p2')
on conflict (key) do update set value = excluded.value;
SQL

SESSION=$(psql -tAqc "
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  select g.id, 'RACE PROBE', d, d + 21, '16:00', '17:00', $CAP, 16000, 18000, 2000, 2500,
         now() - interval '1 hour', now() - interval '1 hour', 'published', now()
    from public.junior_programs g,
         (select current_date + ((8 - extract(isodow from current_date)::int) % 7) + 7 as d) x
   where g.name = 'Orange Dot'
  returning id;" | head -1 | tr -d '[:space:]')

psql -q <<SQL
do \$\$
declare i int; uid uuid; kid uuid;
begin
  for i in 1..$N loop
    uid := gen_random_uuid();
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
                            email_confirmed_at, created_at, updated_at)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
            'jrracer' || i || '@probe.test', 'x', now(), now(), now());
    insert into public.accounts (id, first_name, last_name, email, role, stripe_customer_id, card_last4)
    values (uid, 'Racer', i::text, 'jrracer' || i || '@probe.test', 'member', 'cus_race_' || i, '4242');
    perform set_config('request.jwt.claims', json_build_object('sub', uid)::text, true);
    select id into kid from public.add_my_child('Kid', i::text, (current_date - interval '8 years')::date);
    perform public.accept_child_waiver(kid, 'race-p2', 'Racer Parent');
    perform set_config('request.jwt.claims', '', true);
  end loop;
end \$\$;
SQL

for i in $(seq 1 "$N"); do
  (
    psql -tAc "
      select set_config('request.jwt.claims', json_build_object('sub', a.id)::text, false)
        from public.accounts a where a.email = 'jrracer$i@probe.test';
      select status from public.junior_sign_up('$SESSION',
        (select p.id from public.players p join public.accounts a on a.id = p.account_id
          where a.email = 'jrracer$i@probe.test' and p.kind = 'junior'));
    " > "$TMP/r$i" 2>&1
  ) &
done
wait

IN=$(psql -tAc "select count(*) from public.junior_session_signups where session_id = '$SESSION' and status = 'in';" | tr -d '[:space:]')
ROWS=$(psql -tAc "select count(*) from public.junior_session_signups where session_id = '$SESSION';" | tr -d '[:space:]')
FULL=$(cat "$TMP"/r* | grep -c 'session_full')
OTHER=$(cat "$TMP"/r* | grep -i 'error' | grep -vc 'session_full')

echo ""
echo "  concurrent sign-ups : $N"
echo "  status = in         : $IN   (must be exactly $CAP)"
echo "  rows written        : $ROWS   (must be exactly $CAP: full writes nothing)"
echo "  told session_full   : $FULL   (must be $((N - CAP)))"
echo "  any other error     : $OTHER   (must be 0)"
echo ""

# Clean up the probe's own rows only.
FAIL=0
[ "$IN" = "$CAP" ]   || { echo "FAIL: cap $CAP session ended up with $IN signed up"; FAIL=1; }
[ "$ROWS" = "$CAP" ] || { echo "FAIL: expected $CAP rows, got $ROWS"; FAIL=1; }
[ "$FULL" = "$((N - CAP))" ] || { echo "FAIL: expected $((N - CAP)) session_full answers, got $FULL"; FAIL=1; }
[ "$OTHER" = "0" ]   || { echo "FAIL: $OTHER racers failed for another reason"; FAIL=1; }
[ "$FAIL" -eq 0 ] && echo "PASS: exactly $CAP in, everyone else told the session is full, nothing else written"
exit $FAIL
