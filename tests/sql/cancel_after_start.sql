-- cancel_after_start.sql
--
-- A player's cancel stops at the start, and an answer to a player never says
-- the clinic was full (20261223000005). From the 2026-10-12 audit (a cancel
-- after the start "moved her off the roster she was standing on"), hard rule
-- 1, and audit findings B10, S8 and S3.
--
--   s  You're In!, started or over: clinic_already_started, still In, no late
--      cancel, Tara not told. One minute before the start: canceled, late.
--      A Waitlist place or a Response Needed may be given up after the start,
--      and an invitation declined. Tara may cancel anyone.
--   h  Accept, Decline and Cancel return invited_when_full empty for an
--      invitation sent past the cap, though the row itself says true.
--   x  a stranger still cannot cancel someone else.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated, anon;
-- Runs one statement as a signed-in person: 'ok:<value>' or 'err:<message>'.
create function pg_temp.as_user(p_uid uuid, p_sql text) returns text language plpgsql as $f$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into r;
    r := 'ok:' || coalesce(r, '');
  exception when others then
    r := 'err:' || sqlerrm;
  end;
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
  return r;
end $f$;
-- The same as the owner, for fixtures and for reading state back.
create function pg_temp.q(p_sql text) returns text language plpgsql as $f$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, '<null>');
exception when others then
  return 'err:' || sqlerrm;
end $f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  MARIA_P constant uuid := 'a0000000-0000-0000-0000-000000000001';
  KEN_P   constant uuid := 'a0000000-0000-0000-0000-000000000002';
  LENA    constant uuid := '88888888-8888-8888-8888-888888888888';
  LENA_P  constant uuid := 'a0000000-0000-0000-0000-000000000007';
  c_on uuid; c_over uuid; c_soon uuid; c_full uuid; r_on uuid; r_pool uuid; r_over uuid; r_soon uuid; r_a uuid; r_d uuid; r_rn uuid; r_rn2 uuid;
  ins text := 'insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, internal_capacity, status)
               values (''Start probe'', ''coed'', now() + %L::interval, now() + %L::interval, 60, now() - interval ''9 days'', now() - interval ''8 days'', %s, ''published'') returning id';
  reg text := 'insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes) values (%L, %L, %L, ''admin'', 1800, true, 60) returning id';
begin
  c_on   := pg_temp.q(format(ins, '-1 minute', '59 minutes', 8));
  c_over := pg_temp.q(format(ins, '-3 hours', '-2 hours', 8));
  c_soon := pg_temp.q(format(ins, '1 minute', '61 minutes', 8));
  c_full := pg_temp.q(format(ins, '5 days', '121 hours', 1));
  r_on   := pg_temp.q(format(reg, c_on, MARIA_P, 'in'));
  r_pool := pg_temp.q(format(reg, c_on, KEN_P, 'pool'));
  r_over := pg_temp.q(format(reg, c_over, MARIA_P, 'in'));
  r_soon := pg_temp.q(format(reg, c_soon, MARIA_P, 'in'));
  perform pg_temp.q(format(reg, c_full, LENA_P, 'in'));
  r_a    := pg_temp.q(format(reg, c_full, MARIA_P, 'response_needed'));
  r_d    := pg_temp.q(format(reg, c_full, KEN_P, 'response_needed'));
  delete from public.notifications;

  insert into _probe_result values ('s1_started', 'err:clinic_already_started', pg_temp.as_user(MARIA, format('select status from public.cancel_registration(%L, ''x'')', r_on)));
  insert into _probe_result values ('s2_over', 'err:clinic_already_started', pg_temp.as_user(MARIA, format('select status from public.cancel_registration(%L)', r_over)));
  insert into _probe_result values ('s3_both_still_in_and_not_late', '2', pg_temp.q(format('select count(*) from public.registrations where id in (%L, %L) and status = ''in'' and not late_cancel and canceled_at is null', r_on, r_over)));
  insert into _probe_result values ('s4_tara_not_told', '0', pg_temp.q('select count(*) from public.notifications'));
  insert into _probe_result values ('s5_a_minute_before_is_a_late_cancel', 'ok:canceled/true', pg_temp.as_user(MARIA, format('select status || ''/'' || late_cancel from public.cancel_registration(%L)', r_soon)));
  insert into _probe_result values ('s6_a_waitlist_place_may_go', 'ok:canceled/false', pg_temp.as_user(KEN, format('select status || ''/'' || late_cancel from public.cancel_registration(%L)', r_pool)));
  r_rn := pg_temp.q(format(reg, c_on, LENA_P, 'response_needed'));
  insert into _probe_result values ('s6b_an_invitation_may_be_canceled', 'ok:canceled/false', pg_temp.as_user(LENA, format('select status || ''/'' || late_cancel from public.cancel_registration(%L)', r_rn)));
  r_rn2 := pg_temp.q(format(reg, c_on, LENA_P, 'response_needed'));
  insert into _probe_result values ('s6c_or_declined', 'ok:false', pg_temp.as_user(LENA, format('select (status = ''response_needed'')::text from public.respond_to_invitation(%L, false)', r_rn2)));
  insert into _probe_result values ('x1_not_someone_elses', 'err:not_authorized', pg_temp.as_user(KEN, format('select status from public.cancel_registration(%L)', r_on)));
  insert into _probe_result values ('s7_tara_may', 'ok:canceled', pg_temp.as_user(TARA, format('select status from public.cancel_registration(%L)', r_on)));

  insert into _probe_result values ('h0_the_rows_say_full', '2', pg_temp.q(format('select count(*) from public.registrations where clinic_id = %L and invited_when_full', c_full)));
  insert into _probe_result values ('h1_accept_does_not', 'ok:in/hidden', pg_temp.as_user(MARIA, format('select status || ''/'' || coalesce(invited_when_full::text, ''hidden'') from public.respond_to_invitation(%L, true)', r_a)));
  insert into _probe_result values ('h2_decline_does_not', 'ok:pool/hidden', pg_temp.as_user(KEN, format('select status || ''/'' || coalesce(invited_when_full::text, ''hidden'') from public.respond_to_invitation(%L, false)', r_d)));
  insert into _probe_result values ('h3_cancel_does_not', 'ok:canceled/hidden', pg_temp.as_user(MARIA, format('select status || ''/'' || coalesce(invited_when_full::text, ''hidden'') from public.cancel_registration(%L)', r_a)));
end $$;

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
