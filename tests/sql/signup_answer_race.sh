#!/bin/bash
# signup_answer_race.sh
#
# Decision 0073: a sign-up waiting for Tara gets one ending. Her yes, her no
# and the parent's cancel can land together, and each is one conditional
# update of a row still 'requested' (hard rule 3), so the first to commit
# wins and the other is told signup_not_open.
#
#   The first call holds its transaction open for three seconds; the second
#   starts one second in. Yes then cancel, cancel then yes, yes twice, no
#   then yes; a first Register tapped twice, which must make one row and
#   tell each admin once; and her yes against the whole session being
#   canceled and against the parent deleting the account, both ways round:
#   whichever comes first, nobody is left in a canceled session or on a
#   deleted account, and nothing deadlocks.
#
# Asserted on the rows and the notices, never on the error alone (hard rule 9).
#
# Usage: bash tests/sql/signup_answer_race.sh
set -uo pipefail
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }
EMAIL=answerrace@probe.test
TARA=11111111-1111-1111-1111-111111111111
TMP=$(mktemp -d)
FAIL=0

PREV=$(psql -tAqc "select coalesce((select value from public.app_settings where key = 'junior_waiver_version'), '<none>');" | tr -d '[:space:]')
# Put everything back however the script ends, Ctrl-C included.
cleanup() {
  wait
  local id
  for id in UID_ KID SESSION; do [ -n "${!id:-}" ] || printf -v "$id" '%s' 00000000-0000-0000-0000-000000000000; done
  psql -q <<SQL >/dev/null
delete from public.notifications where entity_id = '$KID' or account_id = '$UID_';
delete from public.junior_session_signups where session_id = '$SESSION';
delete from public.junior_sessions where id = '$SESSION';
delete from public.junior_programs where name = 'Answer Race Elite';
delete from public.junior_waiver_acceptances where player_id = '$KID';
delete from public.players where account_id = '$UID_';
delete from auth.users where email = '$EMAIL';
SQL
  if [ "$PREV" = "<none>" ]; then
    psql -q -c "delete from public.app_settings where key = 'junior_waiver_version';" >/dev/null
  else
    psql -q -c "update public.app_settings set value = '$PREV' where key = 'junior_waiver_version';" >/dev/null
  fi
  psql -q -c "delete from public.waivers w where w.version = 'race-answer' and w.kind = 'junior'
              and not exists (select 1 from public.junior_waiver_acceptances x where x.version = w.version);" >/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT
psql -q <<SQL
insert into public.waivers (version, kind, title, organizer, body)
values ('race-answer', 'junior', 'Race Probe Waiver', 'Probe', 'probe') on conflict do nothing;
insert into public.app_settings (key, value) values ('junior_waiver_version', 'race-answer')
on conflict (key) do update set value = excluded.value;
do \$\$
declare uid uuid := gen_random_uuid(); kid uuid; prog uuid; d date;
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password,
                          email_confirmed_at, created_at, updated_at)
  values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          '$EMAIL', 'x', now(), now(), now());
  insert into public.accounts (id, first_name, last_name, email, role, stripe_customer_id, card_last4)
  values (uid, 'Answer', 'Racer', '$EMAIL', 'member', 'cus_answer_race', '4242');
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Answer Race Elite', '', true, 96) returning id into prog;
  d := public.new_york_date(now()) + 7;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (prog, 'ANSWER RACE', d, d + 21, '16:00', '17:00', 8, 16000, 18000, 2000, 2500,
          now() - interval '2 days', now() - interval '1 day', 'published', now());
  perform set_config('request.jwt.claims', json_build_object('sub', uid)::text, true);
  select id into kid from public.add_my_child('Ann', 'Answerrace', (public.new_york_date(now()) - interval '9 years')::date);
  perform public.accept_child_waiver(kid, 'race-answer', 'Answer Racer');
end \$\$;
SQL
UID_=$(psql -tAc "select id from public.accounts where email = '$EMAIL';" | tr -d '[:space:]')
KID=$(psql -tAc "select id from public.players where account_id = '$UID_' and kind = 'junior';" | tr -d '[:space:]')
SESSION=$(psql -tAc "select id from public.junior_sessions where title = 'ANSWER RACE';" | tr -d '[:space:]')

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
said() { grep -oE 'ERROR: +[a-z_]+|done' "$1" | head -1; }
notices() { # type
  psql -tAc "select count(*) from public.notifications where account_id = '$UID_' and entity_id = '$KID' and type = '$1';" | tr -d '[:space:]'
}
# A fresh waiting sign-up, with nothing said about it yet.
fresh() {
  psql -q -c "delete from public.notifications where entity_id = '$KID';
              delete from public.junior_session_signups where session_id = '$SESSION';" >/dev/null
  as_user "$UID_" "select public.junior_sign_up('$SESSION', '$KID');" 0 >/dev/null
  SG=$(psql -tAc "select id from public.junior_session_signups where session_id = '$SESSION' and status = 'requested';" | tr -d '[:space:]')
}
race() { # label, first account, first call, second account, second call, want "status|first|second|in notices|declined notices"
  fresh
  as_user "$2" "select public.${3//SG/$SG}; select 'done';" 3 > "$TMP/a" &
  local A=$!
  sleep 1
  as_user "$4" "select public.${5//SG/$SG}; select 'done';" 0 > "$TMP/b"
  wait $A
  local got
  got="$(psql -tAc "select status from public.junior_session_signups where id = '$SG';" | tr -d '[:space:]')|$(said "$TMP/a")|$(said "$TMP/b" | tr -s ' ')|$(notices session_signed_up)|$(notices signup_declined)"
  printf '  %-26s %s\n' "$1" "$got"
  [ "$got" = "$6" ] || { echo "FAIL: $1: got $got, want $6"; FAIL=1; }
}
race "her yes, then the cancel" "$TARA" "admin_decide_signup('SG', true)"  "$UID_" "junior_cancel_signup('SG')"        "in|done|ERROR: signup_not_open|1|0"
race "the cancel, then her yes" "$UID_" "junior_cancel_signup('SG')"       "$TARA" "admin_decide_signup('SG', true)"   "canceled|done|ERROR: signup_not_open|0|0"
race "her yes twice"            "$TARA" "admin_decide_signup('SG', true)"  "$TARA" "admin_decide_signup('SG', true)"   "in|done|ERROR: signup_not_open|1|0"
race "her no, then a yes"       "$TARA" "admin_decide_signup('SG', false)" "$TARA" "admin_decide_signup('SG', true)"   "declined|done|ERROR: signup_not_open|0|1"

# Register tapped twice at once: one row, one notice to each admin.
psql -q -c "delete from public.notifications where entity_id = '$KID';
            delete from public.junior_session_signups where session_id = '$SESSION';" >/dev/null
as_user "$UID_" "select public.junior_sign_up('$SESSION', '$KID'); select 'done';" 3 > "$TMP/a" &
A=$!
sleep 1
as_user "$UID_" "select public.junior_sign_up('$SESSION', '$KID'); select 'done';" 0 > "$TMP/b"
wait $A
got="$(psql -tAc "select count(*) || '|' || coalesce(max((select count(*) from public.notifications n where n.account_id = a.id and n.type = 'signup_request' and n.entity_id = '$KID')), 0)
                    from public.junior_session_signups s, public.accounts a where s.session_id = '$SESSION' and a.id = '$TARA';" | tr -d '[:space:]')|$(said "$TMP/a")|$(said "$TMP/b")|$(notices signup_waiting)"
printf '  %-26s %s\n' "Register twice at once" "$got"
[ "$got" = "1|1|done|done|1" ] || { echo "FAIL: Register twice: got $got, want 1|1|done|done|1"; FAIL=1; }

# Her yes against the session canceled, and against the account deleted.
YES="select public.admin_decide_signup('SG', true); select 'done';"
OFF="select public.admin_cancel_junior_session('$SESSION'); select 'done';"
GONE="reset role; update public.accounts set deleted_at = now() where id = '$UID_'; select 'done';"
end_race() { # label, first account, first statement, second account, second statement, want "status|first|second|in notices"
  psql -q -c "update public.accounts set deleted_at = null where id = '$UID_';
              update public.junior_sessions set status = 'published', canceled_at = null, canceled_by = null where id = '$SESSION';" >/dev/null
  fresh
  as_user "$2" "${3//SG/$SG}" 3 > "$TMP/a" &
  local A=$!
  sleep 1
  as_user "$4" "${5//SG/$SG}" 0 > "$TMP/b"
  wait $A
  local got
  got="$(psql -tAc "select status from public.junior_session_signups where id = '$SG';" | tr -d '[:space:]')|$(said "$TMP/a")|$(said "$TMP/b" | tr -s ' ')|$(notices session_signed_up)"
  printf '  %-26s %s\n' "$1" "$got"
  [ "$got" = "$6" ] || { echo "FAIL: $1: got $got, want $6"; FAIL=1; }
}
end_race "session off, then her yes" "$TARA" "$OFF"  "$TARA" "$YES"  "canceled|done|ERROR: signup_not_open|0"
end_race "her yes, then session off" "$TARA" "$YES"  "$TARA" "$OFF"  "canceled|done|done|1"
end_race "deleted, then her yes"     "$UID_" "$GONE" "$TARA" "$YES"  "canceled|done|ERROR: signup_not_open|0"
end_race "her yes, then deleted"     "$TARA" "$YES"  "$UID_" "$GONE" "canceled|done|done|1"

[ "$FAIL" -eq 0 ] && echo "PASS: one ending each, and told once"
exit $FAIL
