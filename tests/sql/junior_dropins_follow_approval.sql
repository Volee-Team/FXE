-- junior_dropins_follow_approval.sql
--
-- Decision 0070 (20261213000001). Tara, 2026-12-13: "The only players that
-- need approval is junior elite and elite. Not red dot." Written from the
-- rule, not the code; every expected value worked out by hand below.
--
--   a1  A program that does not need approval, a date with space: the date
--       is approved when asked (decided at that moment, by nobody), the
--       parent's answer says approved, Tara is told nothing, and the
--       parent gets Tara's approval words once (dropin_approved, as her
--       own approval sends), nobody else anything.
--   a2  The same program, a full date: requested, and Tara is told, naming
--       that date; the parent gets no approval words.
--   a3  One call with a full date and an open one: one requested, one
--       approved; Tara's words name only the full date.
--   a4  A program that needs approval: every date requested and Tara told,
--       with space, even for a child she approved for the program.
--   a5  Space on a date = the cap, less children signed up ('in') who have
--       not said they can't attend that date, less approved drop-ins that
--       date, less walk-ins not yet linked to a child that date. A canceled
--       sign-up, a requested, canceled or declined drop-in, a removed walk-in
--       and a linked one take no place (each rule has a date of its own
--       that turns the other way when the rule is broken).
--   a6  A date approved this way is charged after class by Tara's tap
--       exactly as one she approved (admin_charge_junior_dropin).
--   a7  One account, two children, one open class: the first is approved,
--       the second asks Tara (else a parent reads the cap off the answers);
--       Tara is told once, naming only the second.
--   a8  Before this family could register for a session with sign-up
--       open, every date asks Tara: a member before the member opening, a
--       non-member before the public one. A member after the member
--       opening is approved; a drop-in-only session has no window.
--   a9  A second tap on a waiting date after a place opens changes nothing:
--       still requested, undecided, Tara told once.
--   a5 also: a Can't Attend frees no place when the same child came anyway
--       (a live walk-in linked to them), C8.
--
-- Two parents taking the last place at once: junior_dropin_space_race.sh.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create function pg_temp.as_user(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, true);
$f$;
create function pg_temp.val(q text) returns text language plpgsql as $f$
declare v text;
begin
  execute q into v;
  return v;
exception when others then
  return sqlerrm;
end $f$;
-- How many notifications of one type are about one child, to anyone.
create function pg_temp.told(p_type text, p_child uuid) returns text language sql as $f$
  select count(*)::text from public.notifications nt where nt.type = p_type and nt.entity_id = p_child;
$f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  dot uuid; elite uuid;
  s_open uuid; s_full uuid; s_cap uuid; s_elite uuid;
  ava uuid; bo uuid; cy uuid; dee uuid; fay uuid; eve uuid; k1 uuid; k2 uuid; k3 uuid;
  s_fam uuid; s_early uuid; s_mid uuid; s_dronly uuid; gil uuid; hal uuid; ida uuid; jo uuid;
  sg1 uuid; sg2 uuid; sg3 uuid; d_ava uuid; d_link uuid;
  first date; dob date; v text; n int;
begin
  dob := (public.new_york_date(now()) - interval '9 years')::date;
  -- A week from today and weekly after it: every class still to come.
  first := public.new_york_date(now()) + 7;

  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Follow Probe Dot', '', false, 90) returning id into dot;
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Follow Probe Elite', '', true, 91) returning id into elite;

  insert into public.waivers (version, kind, title, organizer, body)
  values ('p-follow', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p-follow')
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242'
   where id in (MARIA, ROB);

  -- Sessions (data, as Tara's laptop would publish them). Maria is a member:
  -- her children's drop-in price is the member one, 2000.
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (dot, 'Follow Open', first, first + 21, '16:00', '17:00', 8, 16000, 18000, 2000, 2500,
          now() - interval '2 days', now() - interval '1 day', 'published', now() - interval '2 days')
  returning id into s_open;
  -- Cap 1 with one child in: every date full.
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (dot, 'Follow Full', first, first + 21, '17:00', '18:00', 1, 16000, 18000, 2000, 2500,
          now() - interval '2 days', now() - interval '1 day', 'published', now() - interval '2 days')
  returning id into s_full;
  -- Cap 3, two children in, one canceled: one place left on a plain date.
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (dot, 'Follow Cap', first, first + 49, '15:00', '16:00', 3, 16000, 18000, 2000, 2500,
          now() - interval '2 days', now() - interval '1 day', 'published', now() - interval '2 days')
  returning id into s_cap;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (elite, 'Follow Elite', first, first + 21, '18:00', '19:00', 8, 30000, 34000, 4000, 4500,
          now() - interval '2 days', now() - interval '1 day', 'published', now() - interval '2 days')
  returning id into s_elite;

  -- Ken's three fill places (rows as data; his sign-up notices are his).
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (KEN, 'junior', 'Kay', 'Follow', dob) returning id into k1;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (KEN, 'junior', 'Kit', 'Follow', dob) returning id into k2;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (KEN, 'junior', 'Kim', 'Follow', dob) returning id into k3;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (KEN, 'junior', 'Eve', 'Follow', dob) returning id into eve;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s_full, k1, KEN, 'in', 'tara', true, 16000);
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s_cap, k1, KEN, 'in', 'tara', true, 16000) returning id into sg1;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s_cap, k2, KEN, 'in', 'tara', true, 16000) returning id into sg2;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents,
                                             canceled_at)
  values (s_cap, k3, KEN, 'canceled', 'tara', true, 16000, now()) returning id into sg3;

  perform pg_temp.as_user(MARIA);
  select id into ava from public.add_my_child('Ava', 'Follow', dob);
  select id into bo  from public.add_my_child('Bo', 'Follow', dob);
  select id into cy  from public.add_my_child('Cy', 'Follow', dob);
  select id into dee from public.add_my_child('Dee', 'Follow', dob);
  perform public.accept_child_waiver(x, 'p-follow', 'Maria Alvarez') from unnest(array[ava, bo, cy, dee]) x;
  perform pg_temp.as_user(ROB);
  select id into fay from public.add_my_child('Fay', 'Follow', dob);
  perform public.accept_child_waiver(fay, 'p-follow', 'Rob Delgado');

  -- ---------------------------------------------------------------- a1
  perform pg_temp.as_user(MARIA);
  select string_agg(r.status || ':' || r.price_cents, ',') into v
    from public.junior_request_dropins(s_open, ava, array[first]) r;
  insert into _probe_result values ('a1a_open_date_answers_approved', 'approved:2000', coalesce(v, 'null'));
  perform pg_temp.as_user(null);
  select d.id, d.status || '|' || (d.decided_at is not null) || '|' || coalesce(d.decided_by::text, 'nobody')
    into d_ava, v
    from public.junior_dropins d where d.player_id = ava;
  insert into _probe_result values ('a1b_stored_approved_decided_by_nobody', 'approved|true|nobody', coalesce(v, 'no row'));
  insert into _probe_result values ('a1c_tara_told_nothing', '0', pg_temp.told('dropin_request', ava));
  -- Tara's words for an approval (question 186), written out by hand: the
  -- class is at 16:00 on first, a week from today.
  select string_agg(nt.type || '|' || nt.body, ' || ') into v
    from public.notifications nt where nt.account_id = MARIA and nt.entity_id = ava;
  insert into _probe_result values ('a1d_parent_told_once_in_taras_words',
    'dropin_approved|We have space on ' || trim(to_char(first, 'Day')) || ', ' || trim(to_char(first, 'Month'))
      || ' ' || extract(day from first)::int || ' at 4pm! See you then', coalesce(v, 'none'));
  select count(*) into n from public.notifications nt where nt.entity_id = ava;
  insert into _probe_result values ('a1e_nobody_else_told_anything', '1', n::text);

  -- ---------------------------------------------------------------- a2
  perform pg_temp.as_user(MARIA);
  select string_agg(r.status, ',') into v from public.junior_request_dropins(s_full, bo, array[first + 7]) r;
  insert into _probe_result values ('a2a_full_date_answers_requested', 'requested', coalesce(v, 'null'));
  perform pg_temp.as_user(null);
  select d.status || '|' || (d.decided_at is null) into v from public.junior_dropins d where d.player_id = bo;
  insert into _probe_result values ('a2b_stored_requested_undecided', 'requested|true', coalesce(v, 'no row'));
  insert into _probe_result values ('a2c_tara_told_once', '1', pg_temp.told('dropin_request', bo));
  -- A waiting date sends the parent nothing: no approval words yet.
  insert into _probe_result values ('a2e_parent_not_told_approved', '0', pg_temp.told('dropin_approved', bo));
  select string_agg(nt.body, ' | ') into v from public.notifications nt
   where nt.type = 'dropin_request' and nt.entity_id = bo and nt.account_id = TARA;
  insert into _probe_result values ('a2d_her_words_name_the_date',
    'Maria Alvarez asked to drop Bo into Follow Probe Dot on ' || to_char(first + 7, 'Dy Mon FMDD') || '.',
    coalesce(v, 'no row'));

  -- ---------------------------------------------------------------- a3
  -- One call is one session: s_open at cap 1, with Eve approved on first + 14
  -- (full) and nobody on first + 7 (one place).
  perform pg_temp.as_user(null);
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at)
  values (s_open, eve, KEN, first + 14, 'approved', true, 2000, now());
  update public.junior_sessions set capacity = 1 where id = s_open;
  perform pg_temp.as_user(MARIA);
  select string_agg(r.status, ',' order by r.class_date) into v
    from public.junior_request_dropins(s_open, cy, array[first + 14, first + 7]) r;
  -- first + 7: nobody on it, cap 1, approved. first + 14: Eve, full, requested.
  insert into _probe_result values ('a3a_one_of_each', 'approved,requested', coalesce(v, 'null'));
  insert into _probe_result values ('a3b_tara_told_once', '1', pg_temp.told('dropin_request', cy));
  perform pg_temp.as_user(null);
  select string_agg(nt.body, ' | ') into v from public.notifications nt
   where nt.type = 'dropin_request' and nt.entity_id = cy and nt.account_id = TARA;
  insert into _probe_result values ('a3c_her_words_name_only_the_full_date',
    'Maria Alvarez asked to drop Cy into Follow Probe Dot on ' || to_char(first + 14, 'Dy Mon FMDD') || '.',
    coalesce(v, 'no row'));
  update public.junior_sessions set capacity = 8 where id = s_open;

  -- ---------------------------------------------------------------- a4
  perform pg_temp.as_user(TARA);
  perform public.admin_preapprove_program(fay, elite);
  perform pg_temp.as_user(ROB);
  select string_agg(r.status, ',' order by r.class_date) into v
    from public.junior_request_dropins(s_elite, fay, array[first, first + 7]) r;
  insert into _probe_result values ('a4a_needs_approval_every_date_requested', 'requested,requested', coalesce(v, 'null'));
  insert into _probe_result values ('a4b_tara_told_once', '1', pg_temp.told('dropin_request', fay));
  perform pg_temp.as_user(null);
  select string_agg(nt.body, ' | ') into v from public.notifications nt
   where nt.type = 'dropin_request' and nt.entity_id = fay and nt.account_id = TARA;
  insert into _probe_result values ('a4c_her_words_both_dates',
    'Rob Delgado asked to drop Fay into Follow Probe Elite on '
      || to_char(first, 'Dy Mon FMDD') || ' and ' || to_char(first + 7, 'Dy Mon FMDD') || '.',
    coalesce(v, 'no row'));
  select count(*) into n from public.junior_dropins d where d.player_id = fay and d.status = 'approved';
  insert into _probe_result values ('a4d_none_approved', '0', n::text);

  -- ---------------------------------------------------------------- a5
  -- s_cap: cap 3; Kay (sg1) and Kit (sg2) in; Kim (sg3) canceled. Per date,
  -- by hand, 3 - (in - absent) - approved - unlinked walk-ins:
  --   C1 first        nothing else                       3-2-0-0 = 1  approved
  --   C2 first + 7    Kay can't attend, Eve approved     3-1-1-0 = 1  approved
  --   C3 first + 14   Eve approved                       3-2-1-0 = 0  requested
  --   C4 first + 21   Eve requested, a canceled and a
  --                   declined drop-in (other children)  3-2-0-0 = 1  approved
  --   C5 first + 28   one unlinked walk-in               3-2-0-1 = 0  requested
  --   C6 first + 35   a removed walk-in, and Kay's
  --                   linked walk-in (she is signed up)  3-2-0-0 = 1  approved
  --   C7 first + 42   Kim (canceled) can't attend,
  --                   Eve approved                       3-2-1-0 = 0  requested
  --   C8 first + 49   Kay can't attend but came (her
  --                   linked walk-in), Eve approved      3-2-1-0 = 0  requested
  -- Counting a canceled sign-up turns C1 (and every date); ignoring
  -- absences, C2; ignoring approved drop-ins, C3 (and C7); counting
  -- requested drop-ins, C4; ignoring walk-ins, C5; counting removed or
  -- linked walk-ins, C6; counting a canceled sign-up's absence, C7;
  -- freeing a place for a child who came anyway, C8.
  perform pg_temp.as_user(null);
  insert into public.junior_session_absences (signup_id, class_date) values
    (sg1, first + 7), (sg3, first + 42), (sg1, first + 49);
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at) values
    (s_cap, eve, KEN, first + 7,  'approved',  true, 2000, now()),
    (s_cap, eve, KEN, first + 14, 'approved',  true, 2000, now()),
    (s_cap, eve, KEN, first + 21, 'requested', true, 2000, null),
    (s_cap, k3,  KEN, first + 21, 'canceled',  true, 2000, now()),
    (s_cap, ava, MARIA, first + 21, 'declined', true, 2000, now()),
    (s_cap, eve, KEN, first + 42, 'approved',  true, 2000, now()),
    (s_cap, eve, KEN, first + 49, 'approved',  true, 2000, now());
  insert into public.junior_walkins (session_id, class_date, child_first_name, child_last_name, parent_name, parent_phone)
  values (s_cap, first + 28, 'Walk', 'In', 'Probe Parent', '555-0100');
  insert into public.junior_walkins (session_id, class_date, child_first_name, child_last_name, parent_name, parent_phone,
                                     removed_at)
  values (s_cap, first + 35, 'Gone', 'Away', 'Probe Parent', '555-0100', now());
  insert into public.junior_walkins (session_id, class_date, player_id, child_first_name, child_last_name, linked_at)
  values (s_cap, first + 35, k1, 'Kay', 'Follow', now()), (s_cap, first + 49, k1, 'Kay', 'Follow', now());
  perform pg_temp.as_user(MARIA);
  select string_agg(r.status, ',' order by r.class_date) into v
    from public.junior_request_dropins(s_cap, dee,
           array[first, first + 7, first + 14, first + 21, first + 28, first + 35, first + 42, first + 49]) r;
  insert into _probe_result values ('a5a_space_per_date',
    'approved,approved,requested,approved,requested,approved,requested,requested', coalesce(v, 'null'));
  perform pg_temp.as_user(null);
  select string_agg(nt.body, ' | ') into v from public.notifications nt
   where nt.type = 'dropin_request' and nt.entity_id = dee and nt.account_id = TARA;
  insert into _probe_result values ('a5b_her_words_the_four_full_dates',
    'Maria Alvarez asked to drop Dee into Follow Probe Dot on '
      || to_char(first + 14, 'Dy Mon FMDD') || ', ' || to_char(first + 28, 'Dy Mon FMDD')
      || ', ' || to_char(first + 42, 'Dy Mon FMDD')
      || ' and ' || to_char(first + 49, 'Dy Mon FMDD') || '.',
    coalesce(v, 'no row'));

  -- ---------------------------------------------------------------- a7
  -- s_fam: cap 8, nobody on it. Rob's Gil then Hal, the same date.
  perform pg_temp.as_user(null);
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (dot, 'Follow Family', first, first + 21, '12:00', '13:00', 8, 16000, 18000, 2000, 2500,
          now() - interval '2 days', now() - interval '1 day', 'published', now() - interval '2 days')
  returning id into s_fam;
  perform pg_temp.as_user(ROB);
  select id into gil from public.add_my_child('Gil', 'Follow', dob);
  select id into hal from public.add_my_child('Hal', 'Follow', dob);
  perform public.accept_child_waiver(x, 'p-follow', 'Rob Delgado') from unnest(array[gil, hal]) x;
  select string_agg(r.status, ',') into v from public.junior_request_dropins(s_fam, gil, array[first]) r;
  insert into _probe_result values ('a7a_first_child_approved', 'approved', coalesce(v, 'null'));
  select string_agg(r.status, ',') into v from public.junior_request_dropins(s_fam, hal, array[first]) r;
  insert into _probe_result values ('a7b_second_child_same_class_asks_tara', 'requested', coalesce(v, 'null'));
  insert into _probe_result values ('a7c_tara_not_told_about_the_first', '0', pg_temp.told('dropin_request', gil));
  perform pg_temp.as_user(null);
  select count(*) || '|' || string_agg(nt.body, ' | ') into v from public.notifications nt
   where nt.type = 'dropin_request' and nt.entity_id = hal and nt.account_id = TARA;
  insert into _probe_result values ('a7d_tara_told_once_naming_the_second',
    '1|Rob Delgado asked to drop Hal into Follow Probe Dot on ' || to_char(first, 'Dy Mon FMDD') || '.', coalesce(v, 'none'));
  -- Another date of the same session is its own class: Hal is approved there.
  perform pg_temp.as_user(ROB);
  select string_agg(r.status, ',') into v from public.junior_request_dropins(s_fam, hal, array[first + 7]) r;
  insert into _probe_result values ('a7e_another_class_approved', 'approved', coalesce(v, 'null'));

  -- ---------------------------------------------------------------- a8
  -- Maria is a member, Rob is not. Cap 8, nobody on any of them.
  --   s_early  sign-up open, members tomorrow, everyone the day after
  --   s_mid    sign-up open, members since yesterday, everyone tomorrow
  --   s_dronly drop-in only, both openings tomorrow (no sign-up, no window)
  perform pg_temp.as_user(null);
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, signup_open, status, published_at) values
    (dot, 'Follow Early', first, first + 21, '09:00', '10:00', 8, 16000, 18000, 2000, 2500,
     now() + interval '1 day', now() + interval '2 days', true, 'published', now()),
    (dot, 'Follow Mid', first, first + 21, '10:00', '11:00', 8, 16000, 18000, 2000, 2500,
     now() - interval '1 day', now() + interval '1 day', true, 'published', now()),
    (dot, 'Follow Drop Only', first, first + 21, '11:00', '12:00', 8, 16000, 18000, 2000, 2500,
     now() + interval '1 day', now() + interval '2 days', false, 'published', now());
  select id into s_early  from public.junior_sessions where title = 'Follow Early';
  select id into s_mid    from public.junior_sessions where title = 'Follow Mid';
  select id into s_dronly from public.junior_sessions where title = 'Follow Drop Only';
  perform pg_temp.as_user(MARIA);
  select id into ida from public.add_my_child('Ida', 'Follow', dob);
  perform public.accept_child_waiver(ida, 'p-follow', 'Maria Alvarez');
  select string_agg(r.status, ',') into v from public.junior_request_dropins(s_early, ida, array[first]) r;
  insert into _probe_result values ('a8a_member_before_member_opening_asks', 'requested', coalesce(v, 'null'));
  select string_agg(r.status, ',') into v from public.junior_request_dropins(s_mid, ida, array[first]) r;
  insert into _probe_result values ('a8b_member_after_member_opening_approved', 'approved', coalesce(v, 'null'));
  perform pg_temp.as_user(ROB);
  select id into jo from public.add_my_child('Jo', 'Follow', dob);
  perform public.accept_child_waiver(jo, 'p-follow', 'Rob Delgado');
  select string_agg(r.status, ',') into v from public.junior_request_dropins(s_mid, jo, array[first]) r;
  insert into _probe_result values ('a8c_nonmember_before_public_opening_asks', 'requested', coalesce(v, 'null'));
  select string_agg(r.status, ',') into v from public.junior_request_dropins(s_dronly, jo, array[first]) r;
  insert into _probe_result values ('a8d_drop_in_only_has_no_window', 'approved', coalesce(v, 'null'));

  -- ---------------------------------------------------------------- a9
  -- Bo's date on s_full waits for Tara (a2). A place opens (data: the cap
  -- raised); Maria taps the same date again.
  perform pg_temp.as_user(null);
  update public.junior_sessions set capacity = 8 where id = s_full;
  perform pg_temp.as_user(MARIA);
  select string_agg(r.status, ',') into v from public.junior_request_dropins(s_full, bo, array[first + 7]) r;
  insert into _probe_result values ('a9a_second_tap_still_requested', 'requested', coalesce(v, 'null'));
  perform pg_temp.as_user(null);
  select count(*) || '|' || bool_and(d.decided_at is null) into v from public.junior_dropins d where d.player_id = bo;
  insert into _probe_result values ('a9b_one_row_undecided', '1|true', coalesce(v, 'none'));
  insert into _probe_result values ('a9c_tara_still_told_once', '1', pg_temp.told('dropin_request', bo));

  -- ---------------------------------------------------------------- a6
  -- Ava's approved date, moved two weeks back so its class is over (data
  -- only: a request is refused after class, which junior_dropins.sql pins).
  update public.junior_sessions set first_date = first_date - 14, last_date = last_date - 14 where id = s_open;
  update public.junior_dropins set class_date = class_date - 14 where session_id = s_open;
  update public.app_settings set value = 'true' where key = 'payments_enabled';
  perform pg_temp.as_user(TARA);
  v := pg_temp.val(format('select x->>''kind'' || ''/'' || (x->>''amount_cents'') from public.admin_charge_junior_dropin(%L) x', d_ava));
  insert into _probe_result values ('a6a_charged_like_any_approved_drop_in', 'dropin_fee/2000', coalesce(v, 'null'));
  perform pg_temp.as_user(null);
  select p.kind || '/' || p.status || '/' || (p.account_id = MARIA) into v
    from public.payments p where p.junior_dropin_id = d_ava;
  insert into _probe_result values ('a6b_one_pending_fee_on_the_parent', 'dropin_fee/pending/true', coalesce(v, 'none'));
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
