-- junior_sessions.sql
--
-- Juniors phase 2, school-year sessions (decision 0063, 20261203000002).
-- Written from the rules John gave on 2026-11-30, not from the functions:
--
--   s1  A draft session is nobody's: no listing, no sign-up.
--   s2  A parent sees a published session for their own child with that
--       child's price and opening: member or non-member by the FAMILY's
--       membership (an active adult member on the account).
--   s3  Members open at the member time, everyone else at the public time.
--   s4  The child needs the current junior waiver signed (and there must be
--       one), and the account a saved card that is not declined.
--   s5  Only the parent's own active child; signed out is nobody.
--   s6  The cap: full is full (session_full), no waitlist row, no offer.
--       The same child twice is one sign-up.
--   s7  A program that needs approval (Junior Elite) waits for Tara, unless
--       she approved the child before (decision 0073).
--   s8  signup_open false is drop-in only.
--   s9  Days off: Tara's skip dates leave the class dates; taking one back
--       archives it.
--   s10 The price is a snapshot. Tara's later price edit changes no
--       sign-up; her own per-child price wins and is marked as hers.
--   s11 Tara adds a child past the cap herself (capacity never blocks Tara),
--       and removes one (canceled, the row kept).
--   s12 Can't Attend: own sign-up, a class date, before class; no refund.
--   s13 Membership follows the family: Tara making the parent a member
--       moves the child's unpaid sign-up to the member price.
--   s14 Tara cancels a session: its sign-ups are canceled, nobody signs up.
--   s15 Parents see no count, cap or other child; Tara's functions refuse
--       a parent.
--
-- Fixtures: Maria (member) and Rob (non-member) as parents, Ken (member,
-- no card). Every expected value is the literal answer of the rule.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;

-- A program's ages are junior_ages.sql's (decision 0065). This probe's
-- children have fixed birthdays and would age out of "Ages 6-10" with the
-- calendar, so the ages are cleared inside this rolled-back transaction.
update public.junior_programs set age_guidance = '';

-- Runs one statement as whoever the JWT says, returns 'ok' or the error.
create function pg_temp.try(q text) returns text language plpgsql as $f$
begin
  execute q;
  return 'ok';
exception when others then
  return sqlerrm;
end $f$;
create function pg_temp.val(q text) returns text language plpgsql as $f$
declare v text;
begin
  execute q into v;
  return v;
exception when others then
  return sqlerrm;
end $f$;
create function pg_temp.as_user(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, true);
$f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  ROB_P constant uuid := 'a0000000-0000-0000-0000-000000000003';
  orange uuid; jre uuid;
  ava uuid; bea uuid; eli uuid; cal uuid; dee uuid;
  mon date;
  s_draft uuid; s_mem uuid; s_pub uuid; s_w uuid; s_jre uuid; s_drop uuid; s_late uuid;
  sg uuid; sg_cal uuid; n int; v text; r record;
begin
  mon := current_date + ((8 - extract(isodow from current_date)::int) % 7) + 7;  -- a Monday 7 to 13 days out
  select id into orange from public.junior_programs where name = 'Orange Dot';
  select id into jre    from public.junior_programs where name = 'Junior Elite';

  -- The junior waiver text, and cards for Maria and Rob (not Ken).
  insert into public.waivers (version, kind, title, organizer, body)
  values ('p2-sessions', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p2-sessions')
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242',
         card_declined_at = null
   where id in (MARIA, ROB);

  perform pg_temp.as_user(MARIA);
  select id into ava from public.add_my_child('Ava', 'Probe', date '2016-01-01');
  select id into bea from public.add_my_child('Bea', 'Probe', date '2017-01-01');   -- never signed
  select id into eli from public.add_my_child('Eli', 'Probe', date '2015-01-01');
  perform public.accept_child_waiver(ava, 'p2-sessions', 'Maria Probe');
  perform public.accept_child_waiver(eli, 'p2-sessions', 'Maria Probe');
  perform pg_temp.as_user(ROB);
  select id into cal from public.add_my_child('Cal', 'Probe', date '2016-02-02');
  perform public.accept_child_waiver(cal, 'p2-sessions', 'Rob Probe');
  perform pg_temp.as_user(KEN);
  select id into dee from public.add_my_child('Dee', 'Probe', date '2016-03-03');
  perform public.accept_child_waiver(dee, 'p2-sessions', 'Ken Probe');

  -- Tara's sessions: Monday 4 to 5 pm, four Mondays.
  perform pg_temp.as_user(TARA);
  select id into s_draft from public.admin_save_junior_session(null, orange, 'Draft', mon, mon + 21, '16:00', '17:00',
      2, 16000, 18000, 2000, 2500, now() - interval '1 day', now() - interval '1 hour', true);
  -- Members' window open now, public tomorrow.
  select id into s_mem from public.admin_save_junior_session(null, orange, 'Members now', mon, mon + 21, '16:00', '17:00',
      2, 16000, 18000, 2000, 2500, now() - interval '1 day', now() + interval '1 day', true);
  -- Open to everyone, cap 2.
  select id into s_pub from public.admin_save_junior_session(null, orange, 'Open', mon, mon + 21, '17:00', '18:00',
      2, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_jre from public.admin_save_junior_session(null, jre, 'JE', mon, mon + 21, '18:00', '19:00',
      8, 30000, 34000, 4000, 4500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_drop from public.admin_save_junior_session(null, orange, 'Day to day', mon, mon + 21, '15:00', '16:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', false);
  -- Open to everyone, room to spare: where refusals are tried, so a broken
  -- rule shows on its own row and leaves s_pub as the cap rows expect.
  select id into s_w from public.admin_save_junior_session(null, orange, 'Refusals', mon, mon + 21, '19:00', '20:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  -- Opens for nobody until next week.
  select id into s_late from public.admin_save_junior_session(null, orange, 'Later', mon, mon + 21, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() + interval '5 days', now() + interval '6 days', true);
  perform public.admin_publish_junior_session(s) from unnest(array[s_mem, s_pub, s_jre, s_drop, s_late, s_w]) s;

  -- ------------------------------------------------------------ s1
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('s1a_draft_not_signable', 'session_not_found',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_draft, ava)));
  select count(*) into n from public.junior_session_signups where session_id = s_draft;
  insert into _probe_result values ('s1b_and_no_row', '0', n::text);
  select count(*) into n from public.junior_sessions_for_child(ava) x where x.session_id = s_draft;
  insert into _probe_result values ('s1c_draft_not_listed', '0', n::text);

  -- ------------------------------------------------------------ s2, s3
  select x.price_cents::text || '/' || x.dropin_price_cents || '/' || (x.signup_opens_at < now())::text
    into v from public.junior_sessions_for_child(ava) x where x.session_id = s_mem;
  insert into _probe_result values ('s2a_member_family_sees_member_price_and_open', '16000/2000/true', v);
  perform pg_temp.as_user(ROB);
  select x.price_cents::text || '/' || x.dropin_price_cents || '/' || (x.signup_opens_at < now())::text
    into v from public.junior_sessions_for_child(cal) x where x.session_id = s_mem;
  insert into _probe_result values ('s2b_nonmember_family_sees_nonmember_price_and_later_open', '18000/2500/false', v);

  insert into _probe_result values ('s3a_nonmember_before_public_open', 'registration_not_open',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_mem, cal)));
  select count(*) into n from public.junior_session_signups where player_id = cal;
  insert into _probe_result values ('s3b_and_no_row', '0', n::text);
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('s3c_member_before_member_open', 'registration_not_open',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_late, ava)));
  v := pg_temp.val(format('select x.status || ''/'' || x.price_cents from public.junior_sign_up(%L, %L) x', s_mem, ava));
  insert into _probe_result values ('s3d_member_in_member_window', 'in/16000', v);
  select s.was_member::text || '/' || s.price_cents || '/' || s.account_id::text || '/' || s.source
    into v from public.junior_session_signups s where s.session_id = s_mem and s.player_id = ava;
  insert into _probe_result values ('s3e_snapshot_stored', 'true/16000/' || MARIA || '/parent', v);

  -- ------------------------------------------------------------ s4
  insert into _probe_result values ('s4a_unsigned_child', 'junior_waiver_required',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_w, bea)));
  select count(*) into n from public.junior_session_signups where player_id = bea;
  insert into _probe_result values ('s4b_and_no_row', '0', n::text);
  delete from public.app_settings where key = 'junior_waiver_version';
  insert into _probe_result values ('s4c_no_waiver_text', 'junior_waiver_not_available',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_w, eli)));
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p2-sessions');
  perform pg_temp.as_user(KEN);
  insert into _probe_result values ('s4d_no_card', 'card_required',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_w, dee)));
  select count(*) into n from public.junior_session_signups where player_id = dee;
  insert into _probe_result values ('s4e_and_no_row', '0', n::text);
  perform pg_temp.as_user(null);   -- a fixture write, as the Stripe pipeline makes it
  update public.accounts set card_declined_at = now(), card_decline_code = 'insufficient_funds' where id = MARIA;
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('s4f_declined_card', 'card_declined',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_w, eli)));
  select count(*) into n from public.junior_session_signups where player_id = eli;
  insert into _probe_result values ('s4g_and_no_row', '0', n::text);
  perform pg_temp.as_user(null);
  update public.accounts set card_declined_at = null, card_decline_code = null where id = MARIA;

  -- ------------------------------------------------------------ s5
  perform pg_temp.as_user(ROB);
  insert into _probe_result values ('s5a_not_your_child_sign_up', 'not_your_child',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_w, ava)));
  select count(*) into n from public.junior_session_signups where session_id = s_w;
  insert into _probe_result values ('s5b_and_no_row', '0', n::text);
  insert into _probe_result values ('s5c_not_your_child_list', 'not_your_child',
    pg_temp.try(format('select public.junior_sessions_for_child(%L)', ava)));
  perform pg_temp.as_user(null);
  insert into _probe_result values ('s5d_signed_out', 'not_authenticated',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_w, ava)));
  perform pg_temp.as_user(MARIA);
  update public.players set is_active = false where id = bea;   -- an archived child
  insert into _probe_result values ('s5e_archived_child', 'not_your_child',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_w, bea)));
  update public.players set is_active = true where id = bea;

  -- ------------------------------------------------------------ s6 the cap
  perform pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_pub, ava));
  insert into _probe_result values ('s6a_same_child_twice', 'already_signed_up',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_pub, ava)));
  select count(*) into n from public.junior_session_signups where session_id = s_pub and player_id = ava;
  insert into _probe_result values ('s6b_one_row', '1', n::text);
  perform pg_temp.as_user(ROB);
  v := pg_temp.val(format('select x.status || ''/'' || x.price_cents from public.junior_sign_up(%L, %L) x', s_pub, cal));
  insert into _probe_result values ('s6c_second_place_nonmember_price', 'in/18000', v);
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('s6d_third_child_full', 'session_full',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_pub, eli)));
  select count(*) || '/' || count(*) filter (where status = 'in') into v
    from public.junior_session_signups where session_id = s_pub;
  insert into _probe_result values ('s6e_full_writes_nothing', '2/2', v);

  -- ------------------------------------------------------------ s7 approval
  -- Until 2026-12-27 this was refused (program_approval_required). Tara that
  -- day: "remove the rule that they need approval to sign up". It waits for
  -- her instead (decision 0073; the rest is signup_then_tara_decides.sql).
  insert into _probe_result values ('s7a_junior_elite_waits_for_tara', 'requested/30000',
    pg_temp.val(format('select x.status || ''/'' || x.price_cents from public.junior_sign_up(%L, %L) x', s_jre, eli)));
  select count(*) into n from public.junior_session_signups where session_id = s_jre and status = 'in';
  insert into _probe_result values ('s7b_and_is_not_in', '0', n::text);
  perform pg_temp.try(format('select public.request_program_approval(%L, %L)', ava, jre));
  insert into _probe_result values ('s7c_a_request_is_not_approval', 'requested/30000',
    pg_temp.val(format('select x.status || ''/'' || x.price_cents from public.junior_sign_up(%L, %L) x', s_jre, ava)));
  -- Taken back, so an approved child's own sign-up is a new one (s7d).
  perform pg_temp.try(format('select public.junior_cancel_signup(%L)',
    (select id from public.junior_session_signups where session_id = s_jre and player_id = ava)));
  perform pg_temp.as_user(TARA);
  perform pg_temp.try(format('select public.admin_decide_program_approval(%L, %L, true)', ava, jre));
  perform pg_temp.as_user(MARIA);
  v := pg_temp.val(format('select x.status || ''/'' || x.price_cents from public.junior_sign_up(%L, %L) x', s_jre, ava));
  insert into _probe_result values ('s7d_approved_signs_up', 'in/30000', v);

  -- ------------------------------------------------------------ s8 drop-in only
  insert into _probe_result values ('s8a_drop_in_only_session', 'dropin_only',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_drop, eli)));
  select count(*) into n from public.junior_session_signups where session_id = s_drop;
  insert into _probe_result values ('s8b_and_no_row', '0', n::text);

  -- ------------------------------------------------------------ s9 days off
  perform pg_temp.as_user(TARA);
  perform public.admin_add_session_skip(s_pub, mon + 7, 'Day off');
  select array_to_string(x.class_dates, ',') || '|' || array_to_string(x.days_off, ',')
    into v from public.admin_junior_sessions() x where x.id = s_pub;
  insert into _probe_result values ('s9a_skip_leaves_the_dates',
    mon::text || ',' || (mon + 14)::text || ',' || (mon + 21)::text || '|' || (mon + 7)::text, v);
  insert into _probe_result values ('s9b_skip_must_be_a_class_date', 'not_a_class_date',
    pg_temp.try(format('select public.admin_add_session_skip(%L, %L)', s_pub, mon + 1)));
  insert into _probe_result values ('s9c_same_skip_twice', 'not_a_class_date',
    pg_temp.try(format('select public.admin_add_session_skip(%L, %L)', s_pub, mon + 7)));
  perform pg_temp.as_user(MARIA);
  select array_to_string(x.class_dates, ',') into v from public.junior_sessions_for_child(ava) x where x.session_id = s_pub;
  insert into _probe_result values ('s9d_parent_sees_the_dates', mon::text || ',' || (mon + 14)::text || ',' || (mon + 21)::text, v);
  perform pg_temp.as_user(TARA);
  perform public.admin_remove_session_skip(s_pub, mon + 7);
  select count(*) || '/' || count(*) filter (where removed_at is not null) into v
    from public.junior_session_skips where session_id = s_pub;
  insert into _probe_result values ('s9e_taking_back_archives', '1/1', v);
  select cardinality(x.class_dates) into n from public.admin_junior_sessions() x where x.id = s_pub;
  insert into _probe_result values ('s9f_and_the_date_is_back', '4', n::text);

  -- ------------------------------------------------------------ s10 price
  perform public.admin_save_junior_session(s_pub, orange, 'Open', mon, mon + 21, '17:00', '18:00',
      2, 99900, 99900, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  select string_agg(s.price_cents::text, ',' order by s.price_cents) into v
    from public.junior_session_signups s where s.session_id = s_pub;
  insert into _probe_result values ('s10a_session_edit_keeps_snapshots', '16000,18000', v);
  select sg2.id into sg from public.junior_session_signups sg2 where sg2.session_id = s_pub and sg2.player_id = ava;
  perform public.admin_set_signup_price(sg, 12000);
  select s.price_cents || '/' || s.price_set_by_admin into v from public.junior_session_signups s where s.id = sg;
  insert into _probe_result values ('s10b_taras_price_wins', '12000/true', v);
  insert into _probe_result values ('s10c_no_negative_price', 'invalid_price',
    pg_temp.try(format('select public.admin_set_signup_price(%L, -1)', sg)));

  -- ------------------------------------------------------------ s11 Tara's hand
  v := pg_temp.val(format('select x.status from public.admin_add_to_session(%L, %L) x', s_pub, eli));
  insert into _probe_result values ('s11a_tara_adds_past_the_cap', 'in', v);
  select count(*) into n from public.junior_session_signups where session_id = s_pub and status = 'in';
  insert into _probe_result values ('s11b_three_in_a_cap_of_two', '3', n::text);
  select s.id into sg from public.junior_session_signups s where s.session_id = s_pub and s.player_id = eli;
  perform pg_temp.try(format('select public.admin_cancel_signup(%L)', sg));
  select s.status || '/' || (s.canceled_at is not null) into v from public.junior_session_signups s where s.id = sg;
  insert into _probe_result values ('s11c_tara_removes_row_kept', 'canceled/true', v);
  insert into _probe_result values ('s11d_remove_twice', 'not_signed_up',
    pg_temp.try(format('select public.admin_cancel_signup(%L)', sg)));

  -- ------------------------------------------------------------ s12 Can't Attend
  perform pg_temp.as_user(MARIA);
  select s.id into sg from public.junior_session_signups s where s.session_id = s_pub and s.player_id = ava;
  perform pg_temp.try(format('select public.junior_cant_attend(%L, %L)', sg, mon + 14));
  perform pg_temp.try(format('select public.junior_cant_attend(%L, %L)', sg, mon + 14));
  select count(*) into n from public.junior_session_absences where signup_id = sg;
  insert into _probe_result values ('s12a_cant_attend_once', '1', n::text);
  insert into _probe_result values ('s12b_not_a_class_date', 'not_a_class_date',
    pg_temp.try(format('select public.junior_cant_attend(%L, %L)', sg, mon + 2)));
  select s.price_cents into n from public.junior_session_signups s where s.id = sg;
  insert into _probe_result values ('s12c_no_price_change', '12000', n::text);
  perform pg_temp.as_user(ROB);
  insert into _probe_result values ('s12d_not_your_childs_signup', 'not_your_child',
    pg_temp.try(format('select public.junior_cant_attend(%L, %L)', sg, mon + 21)));
  select count(*) into n from public.junior_session_absences where signup_id = sg;
  insert into _probe_result values ('s12e_and_no_row', '1', n::text);
  perform pg_temp.as_user(TARA);
  select array_to_string(x.cant_attend, ',') into v from public.admin_junior_session_roster(s_pub) x where x.signup_id = sg;
  insert into _probe_result values ('s12f_tara_sees_it', (mon + 14)::text, v);

  -- ------------------------------------------------------------ s13 family membership
  select s.id into sg_cal from public.junior_session_signups s where s.session_id = s_pub and s.player_id = cal;
  perform public.admin_set_membership(ROB_P, true);
  select p.is_member::text into v from public.players p where p.id = cal;
  insert into _probe_result values ('s13a_child_follows_parent', 'true', v);
  select s.was_member || '/' || s.price_cents into v from public.junior_session_signups s where s.id = sg_cal;
  insert into _probe_result values ('s13b_unpaid_signup_reprices', 'true/99900', v);
  perform public.admin_set_membership(cal, false);   -- Tara on the child: the family still decides
  select p.is_member::text into v from public.players p where p.id = cal;
  insert into _probe_result values ('s13c_child_cannot_diverge', 'true', v);
  perform public.admin_set_membership(ROB_P, false);
  select p.is_member || '/' || s.price_cents into v
    from public.players p, public.junior_session_signups s where p.id = cal and s.id = sg_cal;
  insert into _probe_result values ('s13d_and_back', 'false/99900', v);

  -- ------------------------------------------------------------ s14 cancel a session
  perform public.admin_cancel_junior_session(s_mem);
  select string_agg(s.status, ',') into v from public.junior_session_signups s where s.session_id = s_mem;
  insert into _probe_result values ('s14a_signups_canceled', 'canceled', v);
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('s14b_no_sign_up_after', 'session_canceled',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_mem, eli)));
  select count(*) into n from public.junior_sessions_for_child(ava) x where x.session_id = s_mem;
  insert into _probe_result values ('s14c_not_listed', '0', n::text);

  -- ------------------------------------------------------------ s15 hiding
  select count(*) into n from public.my_junior_bookings() b where b.child_id not in (ava, bea, eli);
  insert into _probe_result values ('s15a_bookings_only_own_children', '0', n::text);
  -- 20261228000012: Home drops a session once it is over.
  select count(*) into n from public.my_junior_bookings() b join public.junior_sessions j on j.id = b.session_id
   where (b.first_date, b.last_date) is distinct from (j.first_date, j.last_date);
  insert into _probe_result values ('s15a2_each_with_its_sessions_own_dates', '0', n::text);
  select (count(*) > 0)::text into v from public.my_junior_bookings();
  insert into _probe_result values ('s15a3_and_there_were_some_to_check', 'true', v);
  perform pg_temp.as_user(ROB);
  select count(*) into n from public.my_junior_bookings() b where b.child_id <> cal;
  insert into _probe_result values ('s15b_rob_sees_only_cal', '0', n::text);
  select string_agg(distinct x.my_signup_status, ',') into v from public.junior_sessions_for_child(cal) x;
  insert into _probe_result values ('s15c_list_carries_own_status_only', 'in', v);
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('s15d_parent_no_tara_list', 'not_authorized',
    pg_temp.try('select public.admin_junior_sessions()'));
  insert into _probe_result values ('s15e_parent_no_roster', 'not_authorized',
    pg_temp.try(format('select public.admin_junior_session_roster(%L)', s_pub)));
  insert into _probe_result values ('s15f_parent_no_days', 'not_authorized',
    pg_temp.try(format('select public.admin_junior_session_days(%L)', s_pub)));
  insert into _probe_result values ('s15g_parent_cannot_make_one', 'not_authorized',
    pg_temp.try(format('select public.admin_save_junior_session(null, %L, %L, %L, %L, %L, %L, 1, 1, 1, 1, 1, now(), now(), true)',
                       orange, 'x', mon, mon, '16:00', '17:00')));
  insert into _probe_result values ('s15h_parent_cannot_price', 'not_authorized',
    pg_temp.try(format('select public.admin_set_signup_price(%L, 1)', sg)));
  insert into _probe_result values ('s15i_parent_cannot_add', 'not_authorized',
    pg_temp.try(format('select public.admin_add_to_session(%L, %L)', s_pub, eli)));
  select s.price_cents into n from public.junior_session_signups s where s.id = sg;
  insert into _probe_result values ('s15j_price_unchanged', '12000', n::text);
end $$;

-- s15: no parent function returns a count, a cap or spots, by its signature.
insert into _probe_result
select 's15k_no_count_columns_for_parents', '',
       coalesce(string_agg(p.proname, ', ' order by p.proname), '')
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace
   and p.proname in ('junior_sessions_for_child', 'my_junior_bookings', 'junior_clinics_for_child',
                     'junior_sign_up', 'junior_request_dropins', 'junior_cancel_dropin', 'junior_cant_attend')
   and pg_get_function_result(p.oid) ~* '(capacity|count|signed_up|spots|taken|remaining|requested integer)';

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
