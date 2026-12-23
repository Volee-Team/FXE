-- board_report_sessions.sql
--
-- The board report's rows add up to its totals when juniors sessions are in
-- it (20261223000003). From Tara, question 185 ("Junior shows"; drop-ins do
-- not), the page (the first function is printed as the Total of the second's
-- rows), and audit finding B2.
--
-- One March 2027 week far from every seed row, dated by the first class:
--   Session A, begun 2026-03-02: two sign-ups at 14500 and 18000; the first
--     paid, 1000 of it refunded; the second paid and lost to a dispute
--     (18000 withdrawn). Due 32500, collected 14500 - 1000 + 18000 - 18000
--     = 13500.
--   Session B, canceled, one fee of 9000 kept: due 0, collected 9000.
--   Session C, a drop-in fee only (2500): no row.
--   Test-mode money: nothing.
--   A clinic that week, one member at 2200, paid: due 2200, collected 2200.
-- Totals: due 34700, collected 24700.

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
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  orange uuid; k1 uuid; k2 uuid; a uuid; b uuid; c uuid; cl uuid; r uuid; g uuid; p uuid; d uuid;
  rpt text := 'public.admin_board_report_clinics(''2026-03-01'', ''2026-03-07'')';
begin
  select id into orange from public.junior_programs where name = 'Orange Dot';
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (MARIA, 'junior', 'Ann', 'Rep', '2016-05-05') returning id into k1;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (ROB,   'junior', 'Bob', 'Rep', '2016-05-05') returning id into k2;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity, member_price_cents, nonmember_price_cents,
      dropin_member_price_cents, dropin_nonmember_price_cents, member_opens_at, public_opens_at, status, published_at)
  values (orange, 'Spring A', '2026-03-02', '2026-03-23', '16:00', '17:00', 8, 14500, 18000, 2000, 2500, '2026-02-01', '2026-02-02', 'published', '2026-02-01') returning id into a;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity, member_price_cents, nonmember_price_cents,
      dropin_member_price_cents, dropin_nonmember_price_cents, member_opens_at, public_opens_at, status, published_at, canceled_at)
  values (orange, '', '2026-03-04', '2026-03-25', '16:00', '17:00', 8, 9000, 9000, 2000, 2500, '2026-02-01', '2026-02-02', 'canceled', '2026-02-01', '2026-03-10') returning id into b;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity, member_price_cents, nonmember_price_cents,
      dropin_member_price_cents, dropin_nonmember_price_cents, member_opens_at, public_opens_at, status, published_at)
  values (orange, 'Drop-ins', '2026-03-05', '2026-03-26', '16:00', '17:00', 8, 9000, 9000, 2000, 2500, '2026-02-01', '2026-02-02', 'published', '2026-02-01') returning id into c;

  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (a, k1, MARIA, 'in', 'parent', true, 14500) returning id into g;
  insert into public.payments (junior_signup_id, account_id, kind, amount_cents, status, livemode) values (g, MARIA, 'session_fee', 14500, 'succeeded', true) returning id into p;
  insert into public.payments (account_id, kind, amount_cents, status, livemode, refunds_payment_id) values (MARIA, 'refund', 1000, 'succeeded', true, p);
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (a, k2, ROB, 'in', 'parent', false, 18000) returning id into g;
  insert into public.payments (junior_signup_id, account_id, kind, amount_cents, status, livemode, stripe_dispute_id, dispute_status, dispute_amount_cents, dispute_withdrawn_cents, disputed_at, dispute_event_at)
  values (g, ROB, 'session_fee', 18000, 'succeeded', true, 'dp_rep', 'lost', 18000, 18000, now(), now());
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents, canceled_at)
  values (b, k1, MARIA, 'canceled', 'parent', true, 9000, '2026-03-10') returning id into g;
  insert into public.payments (junior_signup_id, account_id, kind, amount_cents, status, livemode) values (g, MARIA, 'session_fee', 9000, 'succeeded', true);
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents, canceled_at)
  values (b, k2, ROB, 'canceled', 'parent', false, 9000, '2026-03-10') returning id into g;
  insert into public.payments (junior_signup_id, account_id, kind, amount_cents, status, livemode) values (g, ROB, 'session_fee', 700, 'succeeded', false);
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at)
  values (c, k2, ROB, '2026-03-05', 'approved', false, 2500, '2026-03-04') returning id into d;
  insert into public.payments (junior_dropin_id, account_id, kind, amount_cents, status, livemode) values (d, ROB, 'dropin_fee', 2500, 'succeeded', true);

  insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, internal_capacity, status)
  values ('Rep clinic', 'coed', '2026-03-03 18:00 America/New_York', '2026-03-03 19:00 America/New_York', 60, '2026-02-26', '2026-02-27', 8, 'published') returning id into cl;
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
  values (cl, 'a0000000-0000-0000-0000-000000000001', 'in', 'self', 2200, true, 60) returning id into r;
  insert into public.payments (registration_id, account_id, kind, amount_cents, status, livemode) values (r, MARIA, 'clinic_fee', 2200, 'succeeded', true);

  insert into _probe_result values ('r1_rows_in_order', 'ok:Spring A|0|0|32500|13500 ; Rep clinic|1|0|2200|2200 ; Orange Dot|0|0|0|9000',
    pg_temp.as_user(TARA, 'select string_agg(clinic_name || ''|'' || member_attendances || ''|'' || nonmember_attendances || ''|'' || fees_due_cents || ''|'' || collected_cents, '' ; '') from ' || rpt));
  insert into _probe_result values ('r2_rows_add_up', 'ok:34700|24700',
    pg_temp.as_user(TARA, 'select sum(fees_due_cents) || ''|'' || sum(collected_cents) from ' || rpt));
  insert into _probe_result values ('r3_to_the_total', 'ok:34700|24700',
    pg_temp.as_user(TARA, 'select fees_due_cents || ''|'' || collected_cents from public.admin_board_report(''2026-03-01'', ''2026-03-07'')'));
  insert into _probe_result values ('r4_dated_by_the_first_class', 'ok:2026-03-02 16:00',
    pg_temp.as_user(TARA, format('select to_char(starts_at at time zone ''America/New_York'', ''YYYY-MM-DD HH24:MI'') from %s where clinic_id = %L', rpt, a)));
  insert into _probe_result values ('r5_a_pro_cannot_read_it', 'err:not_authorized', pg_temp.as_user(CASEY, 'select count(*) from ' || rpt));
  insert into _probe_result values ('r6_a_player_cannot_read_it', 'err:not_authorized', pg_temp.as_user(MARIA, 'select count(*) from ' || rpt));
end $$;

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    when expected ~ '[A-Za-z]' and strpos(actual, expected) > 0 then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
