-- tara_answers_1226.sql
--
-- Decision 0072, points 6 to 9, from Tara's answers of 2026-12-26. Point 11's
-- server half is w14 in junior_dropins_by_week.sql.
--
--   f  Point 6: a late request on a full clinic is refused once, with the count
--      for the question, and nothing moves; her yes puts the player in. A call
--      that does not send the yes (app 1.1.2) keeps being refused. Only Tara,
--      never into a canceled or finished clinic, and a player asking for a spot
--      is never told the count.
--   d  Point 7: a deletion tells her once per upcoming spot, as "Deleted
--      Player", never by name, and once per approved drop-in. Not for a clinic
--      already played, one she canceled, a date she had not approved, or a
--      second deletion.
--   c  Point 7: a parent cancels an approved drop-in: she is told, once. A date
--      still waiting for her is not a cancel, and her own cancel is no news.
--   t  Point 8: "Ladies 105 (Tue Jan 12, 9:00 AM) has been canceled.", New York
--      time: Saturday 9 PM there is Sunday in UTC.
--   p  Point 9: an unlinked walk-in's names, phone and note go when the season
--      ends, and what must stay does. The winter season is Tara's own: Mondays
--      to Feb 22, Saturdays to Feb 27, 2027.
--
-- Clinics are in January 2030, read off a calendar: the 14th is a Monday, the
-- 15th a Tuesday, the 19th a Saturday. invite_from_pool and the purge read the
-- clock, so inside this transaction they find public.now() below, as in
-- junior_dropins_by_week.sql.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create function public.now() returns timestamptz language sql stable as $f$
  select coalesce(nullif(pg_catalog.current_setting('probe.now', true), '')::timestamptz, pg_catalog.now());
$f$;
alter function public.invite_from_pool(uuid) set search_path = public, pg_catalog, pg_temp;
do $$ begin
  if to_regprocedure('public.purge_walkin_details()') is not null then
    alter function public.purge_walkin_details() set search_path = public, pg_catalog, pg_temp;
  end if;
end $$;

-- Runs one statement as a signed-in person: 'ok:<value>' or 'err:<message>',
-- with the hint after a bar when the server sent one.
create function pg_temp.as_user(p_uid uuid, p_sql text) returns text language plpgsql as $f$
declare r text; h text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into r;
    r := 'ok:' || coalesce(r, '');
  exception when others then
    get stacked diagnostics h = pg_exception_hint;
    r := 'err:' || sqlerrm || case when h = '' then '' else '|' || h end;
  end;
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
  return r;
end $f$;
create function pg_temp.q(p_sql text) returns text language plpgsql as $f$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, '<null>');
exception when others then
  return 'err:' || sqlerrm;
end $f$;
-- What one account was told since the last look, oldest clinic text first.
create function pg_temp.told(p_account uuid) returns text language plpgsql as $f$
declare r text;
begin
  select string_agg(n.type || ':' || n.entity_type || ':' || n.body, ' / ' order by n.body) into r
    from public.notifications n where n.account_id = p_account;
  delete from public.notifications n where n.account_id = p_account;
  return coalesce(r, 'nothing');
end $f$;
create function pg_temp.clinic(p_name text, p_starts timestamptz, p_cap int) returns uuid language sql as $f$
  insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at,
                              closes_at, internal_capacity, status, published_at)
  values (p_name, 'coed', p_starts, p_starts + interval '90 minutes', 90, now() - interval '9 days', now() - interval '8 days',
          least(p_starts, now()) - interval '1 minute', p_cap, 'published', now() - interval '9 days') returning id;
$f$;
create function pg_temp.reg(p_clinic uuid, p_player uuid, p_status text) returns uuid language sql as $f$
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
  values (p_clinic, p_player, p_status::registration_status, 'self', 1800, true, 90) returning id;
$f$;
create function pg_temp.session(p_program uuid, p_title text, p_first date, p_last date, p_status text) returns uuid language sql as $f$
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (p_program, p_title, p_first, p_last, '16:00', '17:00', 8, 9000, 9000, 2000, 2500,
      now() - interval '20 days', now() - interval '19 days', p_status, now()) returning id;
$f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  MARIA_P constant uuid := 'a0000000-0000-0000-0000-000000000001';
  KEN_P   constant uuid := 'a0000000-0000-0000-0000-000000000002';
  ROB_P   constant uuid := 'a0000000-0000-0000-0000-000000000003';
  DANA_P  constant uuid := 'a0000000-0000-0000-0000-000000000004';
  prog uuid; c uuid; c2 uuid; c3 uuid; q uuid; q2 uuid; q3 uuid; r uuid; s uuid; s2 uuid; s3 uuid;
  kid uuid; kid2 uuid; d1 uuid; d2 uuid; d3 uuid; d4 uuid;
  w_a uuid; w_b uuid; w_gone uuid; w_link uuid; w_fee uuid; w_next uuid; w_sat uuid; w_solo uuid;
  detail text; state text;
begin
  update public.app_settings set value = 'false' where key in ('payments_enabled', 'level_check_enabled');
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Probe Dot Mondays', '', false, 90) returning id into prog;
  delete from public.notifications;

  -- ================================================================ f
  c := pg_temp.clinic('Probe Late', now() + interval '2 hours', 1);
  perform pg_temp.reg(c, KEN_P, 'in');
  insert into public.late_requests (clinic_id, player_id) values (c, ROB_P) returning id into q;
  state := 'select l.status || ''|'' || (select count(*) from public.registrations r where r.clinic_id = l.clinic_id and r.status = ''in'') from public.late_requests l where l.id = %L';
  insert into _probe_result values ('f01_full_is_refused_with_the_count', 'err:clinic_full|1/1',
    pg_temp.as_user(TARA, format('select status from public.resolve_late_request(p_request => %L, p_approve => true)', q)));
  insert into _probe_result values ('f02_nothing_moved', 'pending|1', pg_temp.q(format(state, q)));
  insert into _probe_result values ('f03_a_no_is_still_refused', 'err:clinic_full|1/1',
    pg_temp.as_user(TARA, format('select status from public.resolve_late_request(p_request => %L, p_approve => true, p_even_if_full => false)', q)));
  insert into _probe_result values ('f04_an_empty_answer_is_a_no', 'err:clinic_full|1/1',
    pg_temp.as_user(TARA, format('select status from public.resolve_late_request(p_request => %L, p_approve => true, p_even_if_full => null)', q)));
  insert into _probe_result values ('f05_a_pro_cannot', 'err:not_authorized',
    pg_temp.as_user(CASEY, format('select status from public.resolve_late_request(p_request => %L, p_approve => true, p_even_if_full => true)', q)));
  insert into _probe_result values ('f06_nor_the_player', 'err:not_authorized',
    pg_temp.as_user(ROB, format('select status from public.resolve_late_request(p_request => %L, p_approve => true, p_even_if_full => true)', q)));
  insert into _probe_result values ('f06b_nor_answer_no', 'err:not_authorized',
    pg_temp.as_user(ROB, format('select status from public.resolve_late_request(p_request => %L, p_approve => false)', q)));
  insert into _probe_result values ('f07_still_waiting', 'pending|1', pg_temp.q(format(state, q)));
  insert into _probe_result values ('f08_her_yes_puts_them_in', 'ok:approved',
    pg_temp.as_user(TARA, format('select status from public.resolve_late_request(p_request => %L, p_approve => true, p_even_if_full => true)', q)));
  insert into _probe_result values ('f09_over_the_cap', 'approved|2', pg_temp.q(format(state, q)));
  insert into _probe_result values ('f10_the_player_hears_once', 'LATE_REQUEST_APPROVED:clinic:You''re in for Probe Late.', pg_temp.told(ROB));
  insert into _probe_result values ('f11_a_second_yes_does_nothing', 'err:request_not_pending',
    pg_temp.as_user(TARA, format('select status from public.resolve_late_request(p_request => %L, p_approve => true, p_even_if_full => true)', q)));
  -- A player asking for a spot in a full clinic: refused, and no count.
  insert into _probe_result values ('f12_a_player_gets_no_count', 'err:clinic_full',
    pg_temp.as_user(MARIA, format('select status from public.request_late_spot(%L, %L)', c, MARIA_P)));
  -- Room: one call, as app 1.1.2 sends it.
  c2 := pg_temp.clinic('Probe Room', now() + interval '2 hours', 1);
  insert into public.late_requests (clinic_id, player_id) values (c2, ROB_P) returning id into q2;
  insert into _probe_result values ('f13_room_asks_nothing', 'ok:approved',
    pg_temp.as_user(TARA, format('select status from public.resolve_late_request(p_request => %L, p_approve => true)', q2)));
  -- "No room" on a full clinic needs no yes.
  insert into public.late_requests (clinic_id, player_id) values (c2, MARIA_P) returning id into q2;
  insert into _probe_result values ('f14_no_room_is_not_asked', 'ok:declined',
    pg_temp.as_user(TARA, format('select status from public.resolve_late_request(p_request => %L, p_approve => false)', q2)));
  -- Her yes is to a full clinic, not to one that is off or over.
  insert into public.late_requests (clinic_id, player_id) values (c2, DANA_P) returning id into q3;
  update public.clinics set status = 'canceled', canceled_at = now() where id = c2;
  insert into _probe_result values ('f15_not_into_a_canceled_clinic', 'err:clinic_canceled',
    pg_temp.as_user(TARA, format('select status from public.resolve_late_request(p_request => %L, p_approve => true, p_even_if_full => true)', q3)));
  update public.clinics set status = 'published', canceled_at = null, starts_at = now() - interval '3 hours', ends_at = now() - interval '2 hours' where id = c2;
  insert into _probe_result values ('f16_not_into_a_finished_one', 'err:clinic_ended',
    pg_temp.as_user(TARA, format('select status from public.resolve_late_request(p_request => %L, p_approve => true, p_even_if_full => true)', q3)));
  insert into _probe_result select 'f17_one_version_only', '1', count(*)::text from pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname = 'resolve_late_request';

  -- ================================================================ t
  delete from public.notifications;
  c := pg_temp.clinic('Ladies 105', '2030-01-15 09:00 America/New_York', 8);
  perform pg_temp.reg(c, KEN_P, 'in');
  perform pg_temp.as_user(TARA, format('select public.cancel_clinic(%L)', c));
  insert into _probe_result values ('t1_canceled_says_when', 'clinic_canceled:clinic:Ladies 105 (Tue Jan 15, 9:00 AM) has been canceled.', pg_temp.told(KEN));
  insert into _probe_result values ('t2_the_pro_reads_the_same', 'clinic_canceled:clinic:Ladies 105 (Tue Jan 15, 9:00 AM) has been canceled.', pg_temp.told(CASEY));
  c := pg_temp.clinic('Ladies 105', '2030-01-19 21:30 America/New_York', 8);
  perform pg_temp.reg(c, KEN_P, 'in');
  perform pg_temp.as_user(TARA, format('select public.cancel_clinic(%L, ''Courts are wet.'')', c));
  insert into _probe_result values ('t3_new_york_and_her_message', 'clinic_canceled:clinic:Ladies 105 (Sat Jan 19, 9:30 PM) has been canceled. Courts are wet.', pg_temp.told(KEN));
  c := pg_temp.clinic('Ladies 105', '2030-01-19 21:30 America/New_York', 8);
  perform pg_temp.as_user(MARIA, 'select public.accept_waiver(public.waiver_version(), ''Maria Alvarez'')');
  delete from public.notifications;
  insert into _probe_result values ('t4_invited_by_name', 'ok:response_needed',
    pg_temp.as_user(TARA, format('select status from public.admin_invite_player(%L, %L)', c, MARIA_P)));
  insert into _probe_result values ('t5_a_spot_says_when', 'invitation_received:registration:A spot opened in Ladies 105 (Sat Jan 19, 9:30 PM). Accept or decline.', pg_temp.told(MARIA));
  -- From the Waitlist it is an invitation on the clinic's own day.
  r := pg_temp.reg(c, KEN_P, 'pool');
  perform set_config('probe.now', '2030-01-19 08:00 America/New_York', true);
  insert into _probe_result values ('t6_from_the_waitlist', 'ok:response_needed', pg_temp.as_user(TARA, format('select status from public.invite_from_pool(%L)', r)));
  insert into _probe_result values ('t7_a_spot_says_when', 'invitation_received:registration:A spot opened in Ladies 105 (Sat Jan 19, 9:30 PM). Accept or decline.', pg_temp.told(KEN));
  perform set_config('probe.now', '', true);

  -- ================================================================ c
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth)
  values (ROB, 'junior', 'Ray', 'Probe', current_date - interval '9 years') returning id into kid;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth)
  values (MARIA, 'junior', 'Ana', 'Probe', current_date - interval '9 years') returning id into kid2;
  s := pg_temp.session(prog, 'Ages 6 to 10', '2030-01-14', '2030-02-04', 'published');
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at)
  values (s, kid, ROB, '2030-01-14', 'approved', false, 2500, now()) returning id into d1;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s, kid, ROB, '2030-01-21', 'requested', false, 2500) returning id into d2;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at)
  values (s, kid, ROB, '2030-01-28', 'approved', false, 2500, now()) returning id into d3;
  delete from public.notifications;
  insert into _probe_result values ('c1_not_somebody_elses', 'err:not_your_child', pg_temp.as_user(MARIA, format('select status from public.junior_cancel_dropin(%L)', d1)));
  insert into _probe_result values ('c2_no_news_of_a_refusal', 'nothing', pg_temp.told(TARA));
  insert into _probe_result values ('c3_the_parent_cancels', 'ok:canceled', pg_temp.as_user(ROB, format('select status from public.junior_cancel_dropin(%L)', d1)));
  insert into _probe_result values ('c4_she_is_told', 'player_canceled:player:Ray Probe canceled Probe Dot Mondays on Monday, Jan 14 at 4:00 PM.', pg_temp.told(TARA));
  insert into _probe_result values ('c5_the_parent_is_not', 'nothing', pg_temp.told(ROB));
  insert into _probe_result values ('c6_a_second_tap', 'err:dropin_not_open', pg_temp.as_user(ROB, format('select status from public.junior_cancel_dropin(%L)', d1)));
  insert into _probe_result values ('c7_tells_her_nothing', 'nothing', pg_temp.told(TARA));
  insert into _probe_result values ('c8_a_date_still_waiting', 'ok:canceled', pg_temp.as_user(ROB, format('select status from public.junior_cancel_dropin(%L)', d2)));
  insert into _probe_result values ('c9_is_not_a_cancel', 'nothing', pg_temp.told(TARA));
  insert into _probe_result values ('ca_her_own_cancel', 'ok:canceled', pg_temp.as_user(TARA, format('select status from public.admin_cancel_dropin(%L)', d3)));
  insert into _probe_result values ('cb_is_no_news_to_her', 'nothing', pg_temp.told(TARA));

  -- ================================================================ d
  update public.registrations set status = 'canceled', canceled_at = now()
   where player_id in (MARIA_P, KEN_P) and status <> 'canceled';
  perform pg_temp.reg(pg_temp.clinic('Probe In', '2030-01-15 09:00 America/New_York', 8), MARIA_P, 'in');
  perform pg_temp.reg(pg_temp.clinic('Probe Waiting', '2030-01-19 21:30 America/New_York', 8), MARIA_P, 'pool');
  perform pg_temp.reg(pg_temp.clinic('Probe Invited', '2030-01-16 18:00 America/New_York', 8), MARIA_P, 'response_needed');
  perform pg_temp.reg(pg_temp.clinic('Probe Played', now() - interval '3 days', 8), MARIA_P, 'in');
  c3 := pg_temp.clinic('Probe Off', '2030-01-17 09:00 America/New_York', 8);
  perform pg_temp.reg(c3, MARIA_P, 'in');
  update public.clinics set status = 'canceled', canceled_at = now() where id = c3;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at)
  values (s, kid2, MARIA, '2030-01-14', 'approved', true, 2000, now());
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s, kid2, MARIA, '2030-01-21', 'requested', true, 2000);
  delete from public.notifications;
  perform pg_temp.as_user(MARIA, 'select public.delete_my_account()');
  insert into _probe_result values ('d0_every_spot_is_given_back', '0',
    pg_temp.q(format('select (select count(*) from public.registrations r join public.clinics c on c.id = r.clinic_id where r.player_id = %L and c.starts_at > now() and r.status <> ''canceled'')
                           + (select count(*) from public.junior_dropins d where d.player_id = %L and d.status <> ''canceled'')', MARIA_P, kid2)));
  insert into _probe_result values ('d1_one_notice_each_and_no_name',
    'player_canceled:registration:Deleted Player canceled Probe In on Tuesday, Jan 15 at 9:00 AM. / '
    || 'player_canceled:registration:Deleted Player canceled Probe Invited on Wednesday, Jan 16 at 6:00 PM. / '
    || 'player_canceled:registration:Deleted Player canceled Probe Waiting on Saturday, Jan 19 at 9:30 PM. / '
    || 'player_canceled:player:Deleted Player canceled Probe Dot Mondays on Monday, Jan 14 at 4:00 PM.',
    (select string_agg(x, ' / ' order by x like '%:player:%', x) from unnest(string_to_array(pg_temp.told(TARA), ' / ')) x));
  perform pg_temp.as_user(MARIA, 'select public.delete_my_account()');
  insert into _probe_result values ('d2_deleted_again_says_nothing', 'nothing', pg_temp.told(TARA));
  insert into _probe_result values ('d3_nobody_upcoming_says_nothing', 'ok:' || KEN, pg_temp.as_user(KEN, 'select public.delete_my_account()'));
  insert into _probe_result values ('d4_nothing', 'nothing', pg_temp.told(TARA));

  -- ================================================================ p
  -- As Tara has them: one session per weekday, last classes days apart.
  s  := pg_temp.session(prog, 'Winter Mondays',   '2027-01-04', '2027-02-22', 'published');
  s2 := pg_temp.session(prog, 'Winter Saturdays', '2027-01-09', '2027-02-27', 'published');
  s3 := pg_temp.session(prog, 'Spring Mondays',   '2027-03-01', '2027-04-26', 'published');
  -- Neither a canceled session nor a draft is a season still running.
  perform pg_temp.session(prog, 'Canceled Tuesdays', '2027-01-05', '2027-06-29', 'canceled');
  perform pg_temp.session(prog, 'Draft Tuesdays',    '2027-01-05', '2027-06-29', 'draft');
  insert into public.junior_walkins (session_id, class_date, child_first_name, child_last_name, parent_name, parent_phone, note)
  values (s, '2027-02-01', 'Wanda', 'Probe', 'Pat Probe', '555-0100', 'left early') returning id into w_a;
  insert into public.junior_walkins (session_id, class_date, child_first_name, child_last_name, parent_name, parent_phone)
  values (s, '2027-02-01', 'Wes', 'Probe', 'Pat Probe', '555-0100') returning id into w_b;
  insert into public.junior_walkins (session_id, class_date, child_first_name, child_last_name, parent_name, parent_phone, removed_at)
  values (s, '2027-02-01', 'Wrong', 'Entry', 'Pat Probe', '555-0100', now()) returning id into w_gone;
  insert into public.junior_walkins (session_id, class_date, player_id, child_first_name, child_last_name, parent_name, parent_phone, note, linked_at)
  values (s, '2027-02-01', kid, 'Ray', 'Probe', 'Rob Probe', '555-0103', 'fine', now()) returning id into w_link;
  -- A walk-in's charge hangs on its drop-in. One that has a drop-in stays
  -- whole even if its child was never set.
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at)
  values (s, kid, ROB, '2027-02-08', 'approved', false, 2500, now()) returning id into d4;
  insert into public.payments (account_id, junior_dropin_id, kind, amount_cents, status, requested_by)
  values (ROB, d4, 'dropin_fee', 2500, 'pending', TARA);
  insert into public.junior_walkins (session_id, class_date, dropin_id, child_first_name, child_last_name, parent_name, parent_phone, note)
  values (s, '2027-02-08', d4, 'Fee', 'Probe', 'Rob Probe', '555-0103', 'owes') returning id into w_fee;
  insert into public.junior_walkins (session_id, class_date, child_first_name, child_last_name, parent_name, parent_phone, note)
  values (s3, '2027-03-01', 'Nell', 'Probe', 'Nan Probe', '555-0104', 'new') returning id into w_next;
  insert into public.junior_walkins (session_id, class_date, child_first_name, child_last_name, parent_name, parent_phone, note)
  values (s2, '2027-02-27', 'Sat', 'Probe', 'Sue Probe', '555-0105', 'last day') returning id into w_sat;
  detail := 'select coalesce(child_first_name || '' '' || child_last_name, ''none'') || ''|'' || parent_name || ''|'' || parent_phone || ''|'' || note from public.junior_walkins where id = %L';

  -- Mondays ended on the 22nd; the season's Saturdays have not.
  perform set_config('probe.now', '2027-02-23 02:00 America/New_York', true);
  insert into _probe_result values ('p01_her_own_weekday_is_over_the_season_is_not', '0', pg_temp.q('select public.purge_walkin_details()'));
  perform set_config('probe.now', '2027-02-27 23:59 America/New_York', true);
  insert into _probe_result values ('p02_the_last_evening', '0', pg_temp.q('select public.purge_walkin_details()'));
  insert into _probe_result values ('p03_all_still_there', 'Wanda Probe|Pat Probe|555-0100|left early', pg_temp.q(format(detail, w_a)));
  perform set_config('probe.now', '2027-02-28 00:01 America/New_York', true);
  insert into _probe_result values ('p04_the_day_after', '4', pg_temp.q('select public.purge_walkin_details()'));
  insert into _probe_result values ('p05_cleared', 'none|||', pg_temp.q(format(detail, w_a)));
  insert into _probe_result values ('p06_two_in_one_class', 'none|||', pg_temp.q(format(detail, w_b)));
  insert into _probe_result values ('p07_one_she_had_removed', 'none|||', pg_temp.q(format(detail, w_gone)));
  insert into _probe_result values ('p08_the_last_class_too', 'none|||', pg_temp.q(format(detail, w_sat)));
  insert into _probe_result values ('p09_a_linked_child_is_left_alone', 'Ray Probe|Rob Probe|555-0103|fine', pg_temp.q(format(detail, w_link)));
  insert into _probe_result values ('p10_one_with_a_charge_is_left_alone', 'Fee Probe|Rob Probe|555-0103|owes', pg_temp.q(format(detail, w_fee)));
  insert into _probe_result values ('p11_the_next_season_is_left_alone', 'Nell Probe|Nan Probe|555-0104|new', pg_temp.q(format(detail, w_next)));
  insert into _probe_result values ('p12_the_class_count_stays', '3 came, 1 removed',
    pg_temp.q(format('select count(*) filter (where removed_at is null) || '' came, '' || count(*) filter (where removed_at is not null) || '' removed'' from public.junior_walkins where session_id = %L and class_date = ''2027-02-01''', s)));
  insert into _probe_result values ('p13_run_again_nothing_left', '0', pg_temp.q('select public.purge_walkin_details()'));
  insert into _probe_result values ('p14_her_list_drops_the_cleared', 'ok:Fee,Nell',
    pg_temp.as_user(TARA, format('select string_agg(coalesce(w.child_first_name, ''no name''), '','' order by w.child_first_name) from public.admin_junior_walkins() w where w.session_id in (%L, %L, %L)', s, s2, s3)));
  perform set_config('probe.now', '2027-04-27 00:01 America/New_York', true);
  insert into _probe_result values ('p15_spring_goes_in_its_turn', '1|none|||', pg_temp.q('select public.purge_walkin_details()') || '|' || pg_temp.q(format(detail, w_next)));
  perform set_config('probe.now', '', true);
  -- A walk-in still needs a parent; only a cleared one is without.
  insert into _probe_result values ('p16_a_new_one_still_needs_a_parent', 'refused',
    case when pg_temp.q(format('insert into public.junior_walkins (session_id, class_date, child_first_name, child_last_name) values (%L, ''2027-02-08'', ''No'', ''Parent'') returning id', s))
              = 'err:new row for relation "junior_walkins" violates check constraint "junior_walkin_new_child_has_a_parent"' then 'refused' else 'written' end);
end $$;

insert into _probe_result
select 'x_new_functions_closed_to_clients', '3 false', count(distinct p.oid) || ' ' || coalesce(bool_or(has_function_privilege(r, p.oid, 'EXECUTE'))::text, '')
  from pg_proc p cross join (values ('anon'), ('authenticated')) x(r)
 where p.pronamespace = 'public'::regnamespace and p.proname in ('purge_walkin_details', 'player_canceled_text', 'clinic_with_time');

select check_name, expected, actual,
       case when actual = expected then 'PASS' else 'FAIL' end as result
from _probe_result
order by check_name;
rollback;
