-- junior_tara_answers_1201.sql
--
-- Tara's answers of 2026-12-01 (decision 0063, "Tara's answers";
-- 20261203000004), the two not already pinned by junior_dropins.sql:
--
--   186  An approved drop-in reads "We have space today at 4pm! See you
--        then": "today" when the class is today in New York, otherwise
--        "on <Weekday>, <Month> <day>"; the time as 4pm, or 4:30pm when it
--        is not on the hour.
--   185  "Junior shows": a junior session's fees count on the board report,
--        dated by the session's first class. "Is it easy to NOT show drop
--        ins tho on the report?": drop-in fees stay off.
--
-- Expected values are worked out by hand from those rules. 2027-01-11 is a
-- Monday (2027-01-10 is a Sunday, tests/sql/copy_week.sql). The report runs
-- over 2025-01-05 to 2025-01-11, a week the seed (dated from now) never
-- reaches, so only this probe's rows are in it.
--
-- Expected: every row reads PASS.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated, anon;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KID   constant uuid := 'a0000000-0000-0000-0000-0000000001f1';
  prog uuid; s_half uuid; s_hour uuid; s_today uuid; s_past uuid; s_late uuid;
  sg uuid; sg_late uuid; dr uuid; today date := (now() at time zone 'America/New_York')::date;
  r record;
begin
  select id into prog from public.junior_programs order by id limit 1;

  insert into public.players (id, account_id, kind, first_name, last_name, date_of_birth)
  values (KID, MARIA, 'junior', 'Probe', 'Answers', '2016-05-01');

  insert into public.junior_sessions (id, program_id, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values
    (gen_random_uuid(), prog, '2027-01-11', '2027-01-25', '16:30', '17:30', 8, 1, 1, 1, 1, now(), now(), 'published', now()),
    (gen_random_uuid(), prog, '2027-01-11', '2027-01-25', '16:00', '17:00', 8, 1, 1, 1, 1, now(), now(), 'published', now()),
    (gen_random_uuid(), prog, today, today, '00:00', '00:30', 8, 1, 1, 1, 1, now(), now(), 'published', now()),
    -- The report's week: first class Monday 2025-01-06, long over.
    (gen_random_uuid(), prog, '2025-01-06', '2025-01-27', '16:00', '17:00', 8, 14500, 16500, 2000, 2500,
     '2024-12-01', '2024-12-02', 'published', '2024-12-01'),
    -- First class the week after: not in the report's week.
    (gen_random_uuid(), prog, '2025-01-13', '2025-01-27', '16:00', '17:00', 8, 14500, 16500, 2000, 2500,
     '2024-12-01', '2024-12-02', 'published', '2024-12-01');
  select id into s_half  from public.junior_sessions where first_date = '2027-01-11' and start_time = '16:30';
  select id into s_hour  from public.junior_sessions where first_date = '2027-01-11' and start_time = '16:00';
  select id into s_today from public.junior_sessions where first_date = today and start_time = '00:00';
  select id into s_past  from public.junior_sessions where first_date = '2025-01-06';
  select id into s_late  from public.junior_sessions where first_date = '2025-01-13';

  -- ------------------------------------------------------------ 186
  insert into _probe_result values ('t1_another_day_half_hour',
    'We have space on Monday, January 11 at 4:30pm! See you then',
    public.junior_dropin_approved_text(s_half, '2027-01-11'));
  insert into _probe_result values ('t2_another_day_on_the_hour',
    'We have space on Monday, January 18 at 4pm! See you then',
    public.junior_dropin_approved_text(s_hour, '2027-01-18'));
  insert into _probe_result values ('t3_today_midnight',
    'We have space today at 12am! See you then',
    public.junior_dropin_approved_text(s_today, today));
  insert into _probe_result values ('t4_no_client_may_call_it', 'false|false',
    has_function_privilege('anon', 'public.junior_dropin_approved_text(uuid,date)', 'execute')::text || '|'
      || has_function_privilege('authenticated', 'public.junior_dropin_approved_text(uuid,date)', 'execute')::text);

  -- ------------------------------------------------------------ 185
  -- Maria's child: a session sign-up at $145 paid, an approved drop-in at
  -- $20 paid, and a sign-up on the next week's session at $145 paid.
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s_past, KID, MARIA, 'in', 'tara', true, 14500) returning id into sg;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s_late, KID, MARIA, 'in', 'tara', true, 14500) returning id into sg_late;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s_past, KID, MARIA, '2025-01-06', 'approved', true, 2000) returning id into dr;
  insert into public.payments (junior_signup_id, account_id, kind, amount_cents, status, livemode)
  values (sg, MARIA, 'session_fee', 14500, 'succeeded', true),
         (sg_late, MARIA, 'session_fee', 14500, 'succeeded', true);
  insert into public.payments (junior_dropin_id, account_id, kind, amount_cents, status, livemode)
  values (dr, MARIA, 'dropin_fee', 2000, 'succeeded', true);

  perform set_config('request.jwt.claims', json_build_object('sub', TARA)::text, true);
  perform set_config('role', 'authenticated', true);
  select * into r from public.admin_board_report('2025-01-05', '2025-01-11');
  perform set_config('role', 'postgres', true);

  insert into _probe_result values ('b1_session_fee_collected_dropin_not', '14500', r.collected_cents::text);
  insert into _probe_result values ('b2_session_owes_once_begun', '14500', r.fees_due_cents::text);
  insert into _probe_result values ('b3_attendance_counts_unchanged', '0|0|0',
    r.member_attendances || '|' || r.nonmember_attendances || '|' || r.clinics);

  -- A test-mode session fee is not income (as for clinics).
  update public.payments set livemode = false where junior_signup_id = sg;
  perform set_config('role', 'authenticated', true);
  select * into r from public.admin_board_report('2025-01-05', '2025-01-11');
  perform set_config('role', 'postgres', true);
  insert into _probe_result values ('b4_test_mode_not_income', '0', r.collected_cents::text);

  -- A canceled sign-up owes nothing.
  update public.junior_session_signups set status = 'canceled', canceled_at = now() where id = sg;
  perform set_config('role', 'authenticated', true);
  select * into r from public.admin_board_report('2025-01-05', '2025-01-11');
  perform set_config('role', 'postgres', true);
  insert into _probe_result values ('b5_canceled_signup_owes_nothing', '0', r.fees_due_cents::text);
end $$;

select check_name,
       case when expected = actual then 'PASS' else 'FAIL' end as result,
       expected, actual
  from _probe_result;

rollback;
