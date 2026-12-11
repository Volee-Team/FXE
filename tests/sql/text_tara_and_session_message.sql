-- text_tara_and_session_message.sql
--
-- 20261211000003, from Tara's spec of 2026-11-07 (section 02) and John's
-- answers of 2026-12-11 (A1: a number Tara types once; C1: the group is
-- every parent with a child signed up or an approved drop-in still to come,
-- plus every pro). Written from those words, not the code.
--
--   t1  Nobody signed out reads the number; a signed-in parent reads it.
--   t2  Only Tara sets it: digits kept, a US number only, empty clears it.
--   g1  The group: a signed-up child's parent and a parent with an approved
--       drop-in today or later are in, once each (two children, or a
--       sign-up and a drop-in, still once), with every pro; a parent whose
--       only drop-ins are asking, declined, canceled or already played is
--       out, and so are a canceled sign-up, a deleted account and Tara
--       herself. The parent is whoever holds the child now, not the account
--       that booked. A pro's notice names a player they own.
--   g2  Her count is the number told, and each is told her words once.
--   g3  Only Tara; never an empty or overlong message (2000 is fine); never
--       a draft, canceled or missing session, for the count as well; nobody
--       signed out calls any of it; the recipient rule is no client's to
--       call. (The race with a deletion: junior_session_message_race.sh.)

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create function pg_temp.as_user(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, true);
$f$;
create function pg_temp.try(q text) returns text language plpgsql as $f$
begin
  execute q;
  return 'ok';
exception when others then
  return sqlerrm;
end;
$f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  PRIYA constant uuid := '55555555-5555-5555-5555-555555555555';
  DANA  constant uuid := '66666666-6666-6666-6666-666666666666';
  LENA  constant uuid := '88888888-8888-8888-8888-888888888888';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  THEO  constant uuid := '99999999-9999-9999-9999-999999999999';
  GINA  constant uuid := 'abababab-abab-abab-abab-abababababab';
  k_tara uuid; k_rob2 uuid; k_gina uuid; k_moved uuid; s_canceled uuid;
  prog uuid; s uuid; s_draft uuid;
  k_maria1 uuid; k_maria2 uuid; k_rob uuid; k_dana uuid; k_ken uuid; k_priya uuid; k_lena uuid;
  today date; first date; dob date;
  pros int; v text; n int;
begin
  today := public.new_york_date(now());
  first := today - 14;
  dob := (today - interval '8 years')::date;

  -- ---------------------------------------------------------------- t1, t2
  delete from public.app_settings where key = 'tara_text_phone';
  perform pg_temp.as_user(MARIA);
  select coalesce(public.tara_text_phone(), 'null') into v;
  insert into _probe_result values ('t1a_unset_reads_null', 'null', v);
  insert into _probe_result values ('t2a_a_parent_cannot_set_it', 'not_authorized',
    pg_temp.try('select public.admin_set_tara_text_phone(''7045550199'')'));
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('t2b_digits_kept', '7045550199', public.admin_set_tara_text_phone('(704) 555-0199'));
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('t1b_a_parent_reads_it', '7045550199', coalesce(public.tara_text_phone(), 'null'));
  perform pg_temp.as_user(null);
  insert into _probe_result values ('t1c_signed_out_reads_nothing', 'null', coalesce(public.tara_text_phone(), 'null'));
  -- The grant, not a call as anon: an anon call to a function anon cannot
  -- run crashes the local backend (CLAUDE.md, known local defect).
  insert into _probe_result values ('t1d_anon_cannot_call_it', 'false',
    has_function_privilege('anon', 'public.tara_text_phone()', 'EXECUTE')::text);
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('t2c_seven_digits_refused', 'invalid_phone',
    pg_temp.try('select public.admin_set_tara_text_phone(''555-0199'')'));
  insert into _probe_result values ('t2d_eleven_not_starting_1_refused', 'invalid_phone',
    pg_temp.try('select public.admin_set_tara_text_phone(''27045550199'')'));
  select value into v from public.app_settings where key = 'tara_text_phone';
  insert into _probe_result values ('t2e_a_refusal_keeps_the_number', '7045550199', v);
  insert into _probe_result values ('t2f_a_leading_1_kept', '17045550199', public.admin_set_tara_text_phone('+1 704 555 0199'));
  perform public.admin_set_tara_text_phone('7045550199');
  insert into _probe_result values ('t2g_null_clears', 'null', coalesce(public.admin_set_tara_text_phone(null), 'null'));
  perform public.admin_set_tara_text_phone('7045550199');
  insert into _probe_result values ('t2g2_empty_clears', 'null', coalesce(public.admin_set_tara_text_phone('  '), 'null'));
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('t2h_cleared_reads_null', 'null', coalesce(public.tara_text_phone(), 'null'));

  -- ---------------------------------------------------------------- fixture
  perform pg_temp.as_user(null);
  update public.accounts set account_type = 'both' where id in (MARIA, ROB, DANA, KEN, PRIYA, LENA, GINA, TARA);
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Group Dot', '', false, 92) returning id into prog;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (prog, 'Group', first, first + 28, '16:00', '17:00', 8, 16000, 18000, 2000, 2500,
          now() - interval '30 days', now() - interval '29 days', 'published', now() - interval '30 days')
  returning id into s;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status)
  values (prog, 'Draft', today + 7, today + 35, '16:00', '17:00', 8, 16000, 18000, 2000, 2500,
          now(), now(), 'draft')
  returning id into s_draft;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (prog, 'Canceled', today + 7, today + 35, '16:00', '17:00', 8, 16000, 18000, 2000, 2500,
          now(), now(), 'canceled', now())
  returning id into s_canceled;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (MARIA, 'junior', 'Gm1', 'Probe', dob) returning id into k_maria1;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (MARIA, 'junior', 'Gm2', 'Probe', dob) returning id into k_maria2;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (ROB, 'junior', 'Gr', 'Probe', dob) returning id into k_rob;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (DANA, 'junior', 'Gd', 'Probe', dob) returning id into k_dana;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (KEN, 'junior', 'Gk', 'Probe', dob) returning id into k_ken;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (PRIYA, 'junior', 'Gp', 'Probe', dob) returning id into k_priya;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (LENA, 'junior', 'Gl', 'Probe', dob) returning id into k_lena;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (TARA, 'junior', 'Gt', 'Probe', dob) returning id into k_tara;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (ROB, 'junior', 'Gr2', 'Probe', dob) returning id into k_rob2;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (GINA, 'junior', 'Gg', 'Probe', dob) returning id into k_gina;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (PRIYA, 'junior', 'Gmv', 'Probe', dob) returning id into k_moved;
  -- Maria: two children signed up (told once). Rob: an approved drop-in
  -- still to come. Dana: an approved drop-in already played. Ken: a drop-in
  -- still asking. Priya: a canceled sign-up. Lena: signed up, account deleted.
  -- Tara: her own child signed up (the sender is never told). Rob: a
  -- second child signed up as well as the drop-in (still once). Gina: an
  -- approved drop-in today. Priya's moved child: booked and paid by Ken,
  -- held by Priya now (Priya is told, Ken is not).
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents) values
    (s, k_maria1, MARIA, 'in', 'tara', true, 16000),
    (s, k_maria2, MARIA, 'in', 'tara', true, 16000),
    (s, k_lena, LENA, 'in', 'tara', true, 16000),
    (s, k_tara, TARA, 'in', 'tara', true, 16000),
    (s, k_rob2, ROB, 'in', 'tara', true, 16000),
    (s, k_moved, KEN, 'in', 'tara', true, 16000);
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents, canceled_at) values
    (s, k_priya, PRIYA, 'canceled', 'tara', true, 16000, now());
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents) values
    (s, k_rob, ROB, first + 21, 'approved', true, 2000),
    (s, k_dana, DANA, first, 'approved', true, 2000),
    (s, k_ken, KEN, first + 21, 'requested', true, 2000),
    (s, k_gina, GINA, today, 'approved', true, 2000);
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at) values
    (s, k_ken, KEN, first + 28, 'declined', true, 2000, now());
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, canceled_at) values
    (s, k_ken, KEN, today, 'canceled', true, 2000, now());
  update public.accounts set deleted_at = now() where id = LENA;
  -- Two pros, one of them deleted: the live one is told, the deleted one not.
  perform pg_temp.as_user(TARA);
  perform public.admin_set_pro(THEO, true);
  perform pg_temp.as_user(null);
  update public.accounts set deleted_at = now() where id = CASEY;
  select count(*) into pros from public.accounts where role = 'pro' and deleted_at is null;
  insert into _probe_result values ('g1d_one_live_pro_in_the_fixture', '1', pros::text);

  -- ---------------------------------------------------------------- g1, g2
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('g2a_count_is_four_parents_and_the_pros', (4 + pros)::text,
    public.admin_junior_session_message_count(s)::text);
  insert into _probe_result values ('g2b_send_tells_that_many', (4 + pros)::text,
    public.admin_message_junior_session(s, '  Rained out. Makeup is Saturday at 9.  ')::text);
  perform pg_temp.as_user(null);
  select string_agg(a.first_name || ':' || n.c, ',' order by a.first_name) into v
    from (select account_id, count(*) c from public.notifications
           where type = 'clinic_message' and body = 'Rained out. Makeup is Saturday at 9.' group by account_id) n
    join public.accounts a on a.id = n.account_id
   where a.role <> 'pro';
  insert into _probe_result values ('g1a_parents_told_once_each', 'Gina:1,Maria:1,Priya:1,Rob:1', v);
  select count(*) into n from public.notifications n
    join public.accounts a on a.id = n.account_id
   where a.role = 'pro' and n.body = 'Rained out. Makeup is Saturday at 9.';
  insert into _probe_result values ('g1b_every_pro_told', pros::text, n::text);
  select count(*) into n from public.notifications
   where account_id = MARIA and body = 'Rained out. Makeup is Saturday at 9.'
     and entity_type = 'player' and entity_id in (k_maria1, k_maria2);
  insert into _probe_result values ('g1c_about_her_child', '1', n::text);
  select count(*) into n from public.notifications nn
   where nn.account_id = THEO and nn.body = 'Rained out. Makeup is Saturday at 9.'
     and nn.entity_type = 'player'
     and nn.entity_id = (select p.id from public.players p where p.account_id = THEO
                          order by (p.kind = 'adult') desc, p.is_active desc, p.created_at, p.id limit 1);
  insert into _probe_result values ('g1e_a_pros_notice_names_their_player', '1', n::text);

  -- ---------------------------------------------------------------- g3
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('g3a_a_parent_cannot_send', 'not_authorized',
    pg_temp.try(format('select public.admin_message_junior_session(%L, %L)', s, 'hi')));
  insert into _probe_result values ('g3b_a_parent_cannot_count', 'not_authorized',
    pg_temp.try(format('select public.admin_junior_session_message_count(%L)', s)));
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('g3c_empty_refused', 'message_empty',
    pg_temp.try(format('select public.admin_message_junior_session(%L, %L)', s, E' \n ')));
  insert into _probe_result values ('g3d_too_long_refused', 'message_too_long',
    pg_temp.try(format('select public.admin_message_junior_session(%L, %L)', s, repeat('x', 2001))));
  insert into _probe_result values ('g3e_draft_refused', 'session_not_live',
    pg_temp.try(format('select public.admin_message_junior_session(%L, %L)', s_draft, 'hi')));
  insert into _probe_result values ('g3e2_canceled_refused', 'session_not_live',
    pg_temp.try(format('select public.admin_message_junior_session(%L, %L)', s_canceled, 'hi')));
  insert into _probe_result values ('g3e3_missing_refused', 'session_not_found',
    pg_temp.try(format('select public.admin_message_junior_session(%L, %L)', gen_random_uuid(), 'hi')));
  insert into _probe_result values ('g3e4_count_on_a_draft_refused', 'session_not_live',
    pg_temp.try(format('select public.admin_junior_session_message_count(%L)', s_draft)));
  insert into _probe_result values ('g3h_2000_characters_sent', (4 + pros)::text,
    public.admin_message_junior_session(s, repeat('y', 2000))::text);
  perform pg_temp.as_user(null);
  select count(*) into n from public.notifications where body in ('hi', repeat('x', 2001));
  insert into _probe_result values ('g3f_refusals_told_nobody', '0', n::text);
  insert into _probe_result values ('g3g_rule_not_callable_by_clients', 'false',
    has_function_privilege('authenticated', 'public.junior_session_recipients(uuid)', 'EXECUTE')::text);
  select string_agg(f || ':' || has_function_privilege('anon', f, 'EXECUTE')::text, ',' order by f) into v
    from unnest(array['public.admin_set_tara_text_phone(text)', 'public.admin_message_junior_session(uuid,text)',
                      'public.admin_junior_session_message_count(uuid)', 'public.junior_session_recipients(uuid)']) f;
  insert into _probe_result values ('g3i_nothing_for_anon',
    'public.admin_junior_session_message_count(uuid):false,public.admin_message_junior_session(uuid,text):false,public.admin_set_tara_text_phone(text):false,public.junior_session_recipients(uuid):false', v);
end;
$$;

select check_name, expected, actual,
       case when actual is not distinct from expected then 'PASS' else 'FAIL' end as result
  from _probe_result order by check_name;

rollback;
