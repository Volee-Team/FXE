-- Decision 0071 (20261226000001). Tara, 2026-12-26: "they can sign up for the
-- session or members get first dibs Thursday 8am - Friday noon for the
-- following week to drop in to elite. At noon Friday, nonmembers can drop in
-- for the following week." Of every other group, 2026-12-01: "Drop ins
-- anytime". Written from those words; every date below is a literal read off
-- a 2027 calendar, New York time, weeks Sunday to Saturday:
--
--   class                 its week        members           everyone else
--   Mon Jan 11            Jan 10 to 16    Thu Jan 7, 8 AM   Fri Jan 8, noon
--   Sat Jan 16, 9 PM      Jan 10 to 16    Thu Jan 7, 8 AM   Fri Jan 8, noon
--   Sun Jan 17            Jan 17 to 23    Thu Jan 14, 8 AM  Fri Jan 15, noon
--   Mon Jan 18            Jan 17 to 23    Thu Jan 14, 8 AM  Fri Jan 15, noon
--   Mon Mar 15 (clocks changed Sun Mar 14)
--                         Mar 14 to 20    Thu Mar 11, 8 AM  Fri Mar 12, noon
--
--   w1  A member: refused at Thursday 7:59:59, in at 8:00:00.
--   w2  A non-member: refused on Thursday and at Friday 11:59:59, in at noon.
--   w3  Only the following week: the week after is still closed, and one
--       closed date refuses the whole call with nothing written.
--   w4  A Saturday evening class and a Sunday one belong to their own weeks.
--   w5  The week the clocks change.
--   w6  What a parent is offered: only the open dates, and a session with
--       none open is still listed with its first and last class.
--   w7  A signed-up child keeps every date (Can't Attend picks from them);
--       a canceled sign-up does not.
--   w8  A session without the switch: any date, any time, as before.
--   w9  Only Tara sets the switch.
--   w10 Saving: off unless asked; a save that does not send it (a page opened
--       before this shipped) leaves it alone; her list shows it.
--   w11 Her approval is unchanged (decision 0070): Elite dates wait for her,
--       a program that needs none is approved at once.
--   w14 Decision 0072 point 11: "Before a week's Elite drop-ins open" a parent
--       reads when they do. True only with the switch on, a class still to
--       come and none of them open to this family: not once a date opens, not
--       when nothing is left to open, not for a signed-up child.
--
-- The clock: the two functions read now(). Here, and only inside this
-- transaction, they look in public before pg_catalog and find public.now()
-- below, so their real bodies run at the moment written in the row. Nothing
-- else sees it: pg_catalog comes first everywhere else.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create function public.now() returns timestamptz language sql stable as $f$
  select pg_catalog.current_setting('probe.now')::timestamptz;
$f$;
alter function public.junior_request_dropins(uuid, uuid, date[]) set search_path = public, pg_catalog, pg_temp;
alter function public.junior_sessions_for_child(uuid) set search_path = public, pg_catalog, pg_temp;

create function pg_temp.as_user(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, true);
$f$;
-- A wall-clock moment in New York.
create function pg_temp.at(p text) returns void language sql as $f$
  select set_config('probe.now', p || ' America/New_York', true);
$f$;
-- What a parent asking the server directly is told: each date's status, or the refusal.
create function pg_temp.ask(p_session uuid, p_child uuid, p_dates date[]) returns text language plpgsql as $f$
declare v text;
begin
  select string_agg(r.status, ',' order by r.class_date) into v
    from public.junior_request_dropins(p_session, p_child, p_dates) r;
  return coalesce(v, 'null');
exception when others then
  return sqlerrm;
end $f$;
create function pg_temp.offered(p_session uuid, p_child uuid) returns text language sql as $f$
  select coalesce((select x.first_date || ' to ' || x.last_date || ': ' || array_to_string(x.class_dates, ',')
                     from public.junior_sessions_for_child(p_child) x where x.session_id = p_session), 'not listed');
$f$;
-- Is this family told when drop-ins open? Run as text, so that before the
-- column existed these rows failed by themselves.
create function pg_temp.told_when(p_session uuid, p_child uuid) returns text language plpgsql as $f$
declare v text;
begin
  execute 'select x.dropins_open_later::text from public.junior_sessions_for_child($1) x where x.session_id = $2'
     into v using p_child, p_session;
  return coalesce(v, 'not listed');
exception when others then
  return sqlerrm;
end $f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';   -- a member
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';   -- not a member
  elite uuid; dot uuid;
  s_mon uuid; s_sat uuid; s_sun uuid; s_dst uuid; s_off uuid; s_dot uuid; s_nov uuid; s_new uuid;
  ava uuid; bo uuid; cy uuid; fay uuid; gil uuid;
  dob constant date := (now() - interval '9 years')::date;
  v text; n int;
begin
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Week Probe Elite', '', true, 90) returning id into elite;
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Week Probe Dot', '', false, 91) returning id into dot;
  insert into public.waivers (version, kind, title, organizer, body)
  values ('p-week', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p-week')
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242'
   where id in (MARIA, ROB);

  -- Whole-session sign-up opened to everyone in December on all of them.
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at, dropins_by_week)
  select p.g, p.title, p.f, p.l, p.st, p.et, 8, 30000, 34000, 4000, 4500,
         '2026-12-03 13:00Z', '2026-12-04 17:00Z', 'published', '2026-12-01 13:00Z', p.w
    from (values (elite, 'Week Mon', date '2027-01-11', date '2027-02-01', time '16:00', time '17:00', true),
                 (elite, 'Week Sat', date '2027-01-16', date '2027-01-23', time '21:00', time '22:00', true),
                 (elite, 'Week Sun', date '2027-01-17', date '2027-01-24', time '10:00', time '11:00', true),
                 (elite, 'Week DST', date '2027-03-15', date '2027-03-22', time '16:00', time '17:00', true),
                 (elite, 'Week Nov', date '2027-11-08', date '2027-11-15', time '16:00', time '17:00', true),
                 (elite, 'Week Off', date '2027-01-11', date '2027-02-01', time '16:00', time '17:00', false),
                 (dot,   'Week Dot', date '2027-01-11', date '2027-02-01', time '16:00', time '17:00', true)
         ) p(g, title, f, l, st, et, w);
  select id into s_mon from public.junior_sessions where title = 'Week Mon';
  select id into s_sat from public.junior_sessions where title = 'Week Sat';
  select id into s_sun from public.junior_sessions where title = 'Week Sun';
  select id into s_dst from public.junior_sessions where title = 'Week DST';
  select id into s_nov from public.junior_sessions where title = 'Week Nov';
  select id into s_off from public.junior_sessions where title = 'Week Off';
  select id into s_dot from public.junior_sessions where title = 'Week Dot';

  perform pg_temp.as_user(MARIA);
  select id into ava from public.add_my_child('Ava', 'Weekly', dob);
  select id into bo  from public.add_my_child('Bo', 'Weekly', dob);
  select id into cy  from public.add_my_child('Cy', 'Weekly', dob);
  perform public.accept_child_waiver(x, 'p-week', 'Maria Alvarez') from unnest(array[ava, bo, cy]) x;
  perform pg_temp.as_user(ROB);
  select id into fay from public.add_my_child('Fay', 'Weekly', dob);
  select id into gil from public.add_my_child('Gil', 'Weekly', dob);
  perform public.accept_child_waiver(x, 'p-week', 'Rob Delgado') from unnest(array[fay, gil]) x;

  -- ---------------------------------------------------------------- w6, w1
  perform pg_temp.as_user(MARIA);
  perform pg_temp.at('2027-01-07 07:59:59');
  insert into _probe_result values ('w6a_member_thu_0759_listed_no_dates', '2027-01-11 to 2027-02-01: ', pg_temp.offered(s_mon, ava));
  insert into _probe_result values ('w1a_member_thu_0759_refused', 'dropin_not_open_yet', pg_temp.ask(s_mon, ava, '{2027-01-11}'));
  select count(*) into n from public.junior_dropins d where d.player_id = ava;
  insert into _probe_result values ('w1b_nothing_written', '0', n::text);
  perform pg_temp.at('2027-01-07 08:00:00');
  insert into _probe_result values ('w6b_member_thu_0800_the_following_week', '2027-01-11 to 2027-02-01: 2027-01-11', pg_temp.offered(s_mon, ava));
  -- ---------------------------------------------------------------- w3
  insert into _probe_result values ('w3a_the_week_after_is_closed', 'dropin_not_open_yet', pg_temp.ask(s_mon, ava, '{2027-01-18}'));
  insert into _probe_result values ('w3b_one_closed_date_refuses_all', 'dropin_not_open_yet', pg_temp.ask(s_mon, ava, '{2027-01-11,2027-01-18}'));
  select count(*) into n from public.junior_dropins d where d.player_id = ava;
  insert into _probe_result values ('w3c_nothing_written', '0', n::text);
  insert into _probe_result values ('w1c_member_thu_0800_in', 'requested', pg_temp.ask(s_mon, ava, '{2027-01-11}'));
  perform pg_temp.at('2027-01-14 08:00:00');
  insert into _probe_result values ('w3d_next_thursday_opens_the_next_week', 'requested', pg_temp.ask(s_mon, ava, '{2027-01-18}'));
  insert into _probe_result values ('w6c_an_open_date_stays_open', '2027-01-11 to 2027-02-01: 2027-01-11,2027-01-18', pg_temp.offered(s_mon, bo));

  -- ---------------------------------------------------------------- w2
  perform pg_temp.as_user(ROB);
  perform pg_temp.at('2027-01-07 08:00:00');
  insert into _probe_result values ('w2a_nonmember_thu_0800_refused', 'dropin_not_open_yet', pg_temp.ask(s_mon, fay, '{2027-01-11}'));
  insert into _probe_result values ('w6d_nonmember_thu_0800_no_dates', '2027-01-11 to 2027-02-01: ', pg_temp.offered(s_mon, fay));
  perform pg_temp.at('2027-01-08 11:59:59');
  insert into _probe_result values ('w2b_nonmember_fri_1159_refused', 'dropin_not_open_yet', pg_temp.ask(s_mon, fay, '{2027-01-11}'));
  perform pg_temp.at('2027-01-08 12:00:00');
  insert into _probe_result values ('w6e_nonmember_fri_noon_the_following_week', '2027-01-11 to 2027-02-01: 2027-01-11', pg_temp.offered(s_mon, fay));
  insert into _probe_result values ('w2c_nonmember_fri_noon_in', 'requested', pg_temp.ask(s_mon, fay, '{2027-01-11}'));

  -- ---------------------------------------------------------------- w4
  -- Saturday 9 PM in New York is already Sunday in UTC: still this week's.
  perform pg_temp.as_user(MARIA);
  perform pg_temp.at('2027-01-07 07:59:59');
  insert into _probe_result values ('w4a_saturday_member_0759_refused', 'dropin_not_open_yet', pg_temp.ask(s_sat, ava, '{2027-01-16}'));
  perform pg_temp.at('2027-01-07 08:00:00');
  insert into _probe_result values ('w4b_saturday_member_0800_in', 'requested', pg_temp.ask(s_sat, ava, '{2027-01-16}'));
  -- Sunday Jan 17 starts the next week.
  insert into _probe_result values ('w4c_sunday_is_the_next_week', 'dropin_not_open_yet', pg_temp.ask(s_sun, ava, '{2027-01-17}'));
  perform pg_temp.at('2027-01-14 08:00:00');
  insert into _probe_result values ('w4d_sunday_opens_its_own_thursday', 'requested', pg_temp.ask(s_sun, ava, '{2027-01-17}'));
  perform pg_temp.as_user(ROB);
  perform pg_temp.at('2027-01-08 11:59:59');
  insert into _probe_result values ('w4e_saturday_nonmember_1159_refused', 'dropin_not_open_yet', pg_temp.ask(s_sat, fay, '{2027-01-16}'));
  perform pg_temp.at('2027-01-08 12:00:00');
  insert into _probe_result values ('w4f_saturday_nonmember_noon_in', 'requested', pg_temp.ask(s_sat, fay, '{2027-01-16}'));

  -- ---------------------------------------------------------------- w5
  perform pg_temp.as_user(MARIA);
  perform pg_temp.at('2027-03-11 07:59:59');
  insert into _probe_result values ('w5a_dst_member_0759_refused', 'dropin_not_open_yet', pg_temp.ask(s_dst, ava, '{2027-03-15}'));
  perform pg_temp.at('2027-03-11 08:00:00');
  insert into _probe_result values ('w5b_dst_member_0800_in', 'requested', pg_temp.ask(s_dst, ava, '{2027-03-15}'));
  perform pg_temp.as_user(ROB);
  perform pg_temp.at('2027-03-12 11:59:59');
  insert into _probe_result values ('w5c_dst_nonmember_1159_refused', 'dropin_not_open_yet', pg_temp.ask(s_dst, fay, '{2027-03-15}'));
  perform pg_temp.at('2027-03-12 12:00:00');
  insert into _probe_result values ('w5d_dst_nonmember_noon_in', 'requested', pg_temp.ask(s_dst, fay, '{2027-03-15}'));

  -- Clocks go back on Sunday Nov 7: opens Thursday Nov 4 and Friday Nov 5.
  perform pg_temp.as_user(MARIA);
  perform pg_temp.at('2027-11-04 07:59:59');
  insert into _probe_result values ('w5e_november_member_0759_refused', 'dropin_not_open_yet', pg_temp.ask(s_nov, ava, '{2027-11-08}'));
  perform pg_temp.at('2027-11-04 08:00:00');
  insert into _probe_result values ('w5f_november_member_0800_in', 'requested', pg_temp.ask(s_nov, ava, '{2027-11-08}'));
  perform pg_temp.as_user(ROB);
  perform pg_temp.at('2027-11-05 11:59:59');
  insert into _probe_result values ('w5g_november_nonmember_1159_refused', 'dropin_not_open_yet', pg_temp.ask(s_nov, fay, '{2027-11-08}'));
  perform pg_temp.at('2027-11-05 12:00:00');
  insert into _probe_result values ('w5h_november_nonmember_noon_in', 'requested', pg_temp.ask(s_nov, fay, '{2027-11-08}'));

  -- ---------------------------------------------------------------- w12
  -- The morning of the class itself, still open.
  perform pg_temp.at('2027-01-11 09:00:00');
  insert into _probe_result values ('w12_open_on_the_day_itself', 'requested', pg_temp.ask(s_mon, gil, '{2027-01-11}'));

  -- ---------------------------------------------------------------- w7
  perform pg_temp.as_user(null);
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s_mon, bo, MARIA, 'in', 'tara', true, 30000);
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents, canceled_at)
  values (s_mon, cy, MARIA, 'canceled', 'tara', true, 30000, now());
  perform pg_temp.as_user(MARIA);
  perform pg_temp.at('2027-01-07 07:59:59');
  insert into _probe_result values ('w7a_signed_up_child_every_date',
    '2027-01-11 to 2027-02-01: 2027-01-11,2027-01-18,2027-01-25,2027-02-01', pg_temp.offered(s_mon, bo));
  insert into _probe_result values ('w7b_canceled_sign_up_no_dates', '2027-01-11 to 2027-02-01: ', pg_temp.offered(s_mon, cy));

  -- ---------------------------------------------------------------- w14
  insert into _probe_result values ('w14a_member_thu_0759_told', 'true', pg_temp.told_when(s_mon, cy));
  insert into _probe_result values ('w14b_signed_up_child_not', 'false', pg_temp.told_when(s_mon, bo));
  insert into _probe_result values ('w14c_switch_off_not', 'false', pg_temp.told_when(s_off, cy));
  perform pg_temp.at('2027-01-07 08:00:00');
  insert into _probe_result values ('w14d_member_thu_0800_not', 'false', pg_temp.told_when(s_mon, cy));
  -- This week's class has started, next week's opens on Thursday.
  perform pg_temp.at('2027-01-11 15:59:59');
  insert into _probe_result values ('w14e_until_the_class_starts_not', 'false', pg_temp.told_when(s_mon, cy));
  perform pg_temp.at('2027-01-11 16:00:00');
  insert into _probe_result values ('w14f_then_told_again', 'true', pg_temp.told_when(s_mon, cy));
  -- The last class, Monday Feb 1, has started: nothing is left to open.
  perform pg_temp.at('2027-02-01 16:30:00');
  insert into _probe_result values ('w14g_nothing_left_to_open_not', 'false', pg_temp.told_when(s_mon, cy));
  perform pg_temp.as_user(ROB);
  perform pg_temp.at('2027-01-08 11:59:59');
  insert into _probe_result values ('w14h_nonmember_fri_1159_told', 'true', pg_temp.told_when(s_mon, gil));
  perform pg_temp.at('2027-01-08 12:00:00');
  insert into _probe_result values ('w14i_nonmember_fri_noon_not', 'false', pg_temp.told_when(s_mon, gil));

  -- ---------------------------------------------------------------- w8
  perform pg_temp.as_user(ROB);
  perform pg_temp.at('2027-01-01 09:00:00');
  insert into _probe_result values ('w8a_switch_off_every_date_offered',
    '2027-01-11 to 2027-02-01: 2027-01-11,2027-01-18,2027-01-25,2027-02-01', pg_temp.offered(s_off, gil));
  insert into _probe_result values ('w8b_switch_off_any_date_any_time', 'requested', pg_temp.ask(s_off, gil, '{2027-02-01}'));

  -- ---------------------------------------------------------------- w13
  -- Turned on after a date was asked for: that date stays, and can be canceled.
  perform pg_temp.as_user(null);
  update public.junior_sessions set dropins_by_week = true where id = s_off;
  perform pg_temp.as_user(ROB);
  insert into _probe_result values ('w13a_turned_on_later_no_dates_yet', '2027-01-11 to 2027-02-01: ', pg_temp.offered(s_off, gil));
  select string_agg(d.class_date || ' ' || d.status, ',') into v from public.junior_dropins d where d.session_id = s_off;
  insert into _probe_result values ('w13b_the_asked_date_stays', '2027-02-01 requested', v);
  perform public.junior_cancel_dropin(d.id) from public.junior_dropins d where d.session_id = s_off;
  select string_agg(d.class_date || ' ' || d.status, ',') into v from public.junior_dropins d where d.session_id = s_off;
  insert into _probe_result values ('w13c_and_can_be_canceled', '2027-02-01 canceled', v);

  -- ---------------------------------------------------------------- w11
  perform pg_temp.as_user(TARA);
  perform public.admin_preapprove_program(gil, elite);
  perform pg_temp.as_user(ROB);
  perform pg_temp.at('2027-01-08 12:00:00');
  insert into _probe_result values ('w11b_no_approval_program_in_at_once', 'approved', pg_temp.ask(s_dot, gil, '{2027-01-11}'));
  insert into _probe_result values ('w11c_no_approval_program_still_opens_by_week', 'dropin_not_open_yet', pg_temp.ask(s_dot, gil, '{2027-01-18}'));
  -- Where no brother or sister holds the class, which would send it to her too.
  perform pg_temp.at('2027-01-15 12:00:00');
  insert into _probe_result values ('w11a_elite_waits_for_tara_even_when_approved', 'requested', pg_temp.ask(s_sun, gil, '{2027-01-17}'));

  -- ---------------------------------------------------------------- w9
  begin
    perform public.admin_save_junior_session(s_mon, elite, 'Week Mon', '2027-01-11', '2027-02-01', '16:00', '17:00', 8,
      30000, 34000, 4000, 4500, '2026-12-03 13:00Z', '2026-12-04 17:00Z', true, false);
    v := 'saved';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('w9a_parent_save_refused', 'not_authorized', v);
  set local role authenticated;
  begin
    update public.junior_sessions set dropins_by_week = false where id = s_mon;
    v := 'updated';
  exception when others then v := sqlerrm;
  end;
  reset role;
  insert into _probe_result values ('w9b_parent_update_refused', 'permission denied for table junior_sessions', v);
  select j.dropins_by_week::text into v from public.junior_sessions j where j.id = s_mon;
  insert into _probe_result values ('w9c_still_on', 'true', v);

  -- ---------------------------------------------------------------- w10
  -- Named arguments, as the laptop sends them.
  perform pg_temp.as_user(TARA);
  select id into s_new from public.admin_save_junior_session(p_id => null, p_program => elite, p_title => 'Week New',
    p_first_date => '2027-01-11', p_last_date => '2027-02-01', p_start_time => '18:00', p_end_time => '19:00', p_capacity => 8,
    p_member_price_cents => 1, p_nonmember_price_cents => 1, p_dropin_member_price_cents => 1, p_dropin_nonmember_price_cents => 1,
    p_member_opens_at => '2026-12-03 13:00Z', p_public_opens_at => '2026-12-04 17:00Z', p_signup_open => true);
  select x.dropins_by_week::text into v from public.admin_junior_sessions() x where x.id = s_new;
  insert into _probe_result values ('w10a_new_session_off_unless_asked', 'false', v);
  perform public.admin_save_junior_session(p_id => s_new, p_program => elite, p_title => 'Week New',
    p_first_date => '2027-01-11', p_last_date => '2027-02-01', p_start_time => '18:00', p_end_time => '19:00', p_capacity => 8,
    p_member_price_cents => 1, p_nonmember_price_cents => 1, p_dropin_member_price_cents => 1, p_dropin_nonmember_price_cents => 1,
    p_member_opens_at => '2026-12-03 13:00Z', p_public_opens_at => '2026-12-04 17:00Z', p_signup_open => true, p_dropins_by_week => true);
  select x.dropins_by_week::text into v from public.admin_junior_sessions() x where x.id = s_new;
  insert into _probe_result values ('w10b_turned_on', 'true', v);
  perform public.admin_save_junior_session(p_id => s_new, p_program => elite, p_title => 'Week New',
    p_first_date => '2027-01-11', p_last_date => '2027-02-01', p_start_time => '18:00', p_end_time => '19:00', p_capacity => 9,
    p_member_price_cents => 1, p_nonmember_price_cents => 1, p_dropin_member_price_cents => 1, p_dropin_nonmember_price_cents => 1,
    p_member_opens_at => '2026-12-03 13:00Z', p_public_opens_at => '2026-12-04 17:00Z', p_signup_open => true);
  select x.dropins_by_week || '|' || x.capacity into v from public.admin_junior_sessions() x where x.id = s_new;
  insert into _probe_result values ('w10c_an_older_page_leaves_it_on', 'true|9', v);
  perform public.admin_save_junior_session(p_id => s_new, p_program => elite, p_title => 'Week New',
    p_first_date => '2027-01-11', p_last_date => '2027-02-01', p_start_time => '18:00', p_end_time => '19:00', p_capacity => 9,
    p_member_price_cents => 1, p_nonmember_price_cents => 1, p_dropin_member_price_cents => 1, p_dropin_nonmember_price_cents => 1,
    p_member_opens_at => '2026-12-03 13:00Z', p_public_opens_at => '2026-12-04 17:00Z', p_signup_open => true, p_dropins_by_week => false);
  select x.dropins_by_week::text into v from public.admin_junior_sessions() x where x.id = s_new;
  insert into _probe_result values ('w10d_turned_off', 'false', v);
end $$;

-- One version only: with two, a call that leaves the switch out is ambiguous.
insert into _probe_result
select 'w10e_one_version_of_the_save', '1', count(*)::text from pg_proc p
 where p.pronamespace = 'public'::regnamespace and p.proname = 'admin_save_junior_session';

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
