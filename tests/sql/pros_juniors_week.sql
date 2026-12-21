-- pros_juniors_week.sql
--
-- Juniors phase 3, part 1 (decision 0068, 20261210000001). From Tara's spec,
-- section 05: "Pros can see child names, ages and parent contact
-- information; mark Came / No-show; see reported absences and
-- cancellations ... Keep pending requests separate from confirmed
-- attendees." And "Only Tara controls money".
--
--   w1  A pro sees each session class today and the six days after, never
--       the seventh: every child with age, parent and phone, as Session,
--       Drop-In, a pending request or a canceled drop-in; never a declined
--       date. A Can't Attend shows as absent.
--   w2  Only a pro: a parent and Tara (an admin, not a pro) are refused.
--   w3  Came / No-show on a session child: today's class once started,
--       both ways, the row kept (hard rule 4), nobody else's date. Every
--       refusal about a row the pro may not mark is one word, not_today.
--   w4  On a drop-in: approved only. Once Tara charges any drop-in on a
--       class, every mark on it is refused alike, so no family is singled
--       out (the sql-auditor's finding, 2026-12-09).
--   w6  The contract: the column list, drafts and canceled sessions,
--       canceled sign-ups, days off, and a canceled drop-in hidden once the
--       child is back on that class.
--   w5  A parent cannot mark; nobody reads the no-show table directly.
--   w7  Tara's session roster lists the dates a pro marked a child No-show,
--       and drops a date the pro set back to Came (launch checklist J11,
--       20261211000002).

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
update public.junior_programs set age_guidance = '';
create function pg_temp.try(q text) returns text language plpgsql as $f$
begin
  execute q;
  return 'ok';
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
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  orange uuid;
  ava uuid; eli uuid; cal uuid;
  today date; dob date;
  s_now uuid; s_late uuid; s_week uuid; s_tom uuid; sg_tom uuid;
  sg_ava uuid; sg_late uuid; d_eli uuid; d_req uuid; d_can uuid; d_dec uuid; d_cal uuid; d_back uuid;
  n int; v text;
begin
  today := (now() at time zone 'America/New_York')::date;
  -- Ten years and a month old on every day the suite runs: age 10.
  dob := (today - interval '10 years 1 month')::date;
  select id into orange from public.junior_programs where name = 'Orange Dot';

  insert into public.waivers (version, kind, title, organizer, body)
  values ('p3-pros', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p3-pros')
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242'
   where id in (MARIA, ROB);
  update public.accounts set phone = '704-555-0102' where id = MARIA;

  perform pg_temp.as_user(MARIA);
  select id into ava from public.add_my_child('Ava', 'Pro', dob);
  select id into eli from public.add_my_child('Eli', 'Pro', dob);
  perform public.accept_child_waiver(ava, 'p3-pros', 'Maria Probe');
  perform public.accept_child_waiver(eli, 'p3-pros', 'Maria Probe');
  perform pg_temp.as_user(ROB);
  select id into cal from public.add_my_child('Cal', 'Pro', dob);
  perform public.accept_child_waiver(cal, 'p3-pros', 'Rob Probe');

  perform pg_temp.as_user(TARA);
  -- Today and a week today: started at 00:00, ends 23:59 New York.
  select id into s_now from public.admin_save_junior_session(null, orange, 'Now', today, today + 7, '00:00', '23:59',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  -- Today, not started until 23:58.
  select id into s_late from public.admin_save_junior_session(null, orange, 'Late', today, today, '23:58', '23:59',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  -- Six days from today: inside the week.
  select id into s_week from public.admin_save_junior_session(null, orange, 'Week', today + 6, today + 6, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  -- From tomorrow, all day: today is no class date of it.
  select id into s_tom from public.admin_save_junior_session(null, orange, 'Tomorrow', today + 1, today + 1, '00:00', '23:59',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  perform public.admin_publish_junior_session(s) from unnest(array[s_now, s_late, s_week, s_tom]) s;

  -- This probe keeps pending requests apart from approved ones, so its
  -- program asks Tara for every date (decision 0070); Ava, signed up
  -- below, is approved for it. Rolled back with the rest.
  update public.junior_programs set needs_approval = true where id = orange;
  perform public.admin_preapprove_program(ava, orange);

  perform pg_temp.as_user(MARIA);
  select signup_id into sg_ava from public.junior_sign_up(s_now, ava);
  select signup_id into sg_late from public.junior_sign_up(s_late, ava);
  select signup_id into sg_tom from public.junior_sign_up(s_tom, ava);
  perform public.junior_cant_attend(sg_ava, today + 7);
  -- A started class takes no request (class_started), so Eli asks for next
  -- week's and the approved row is moved to today below, data only.
  perform public.junior_request_dropins(s_now, eli, array[today + 7]);
  perform public.junior_request_dropins(s_week, eli, array[today + 6]);
  perform pg_temp.as_user(ROB);
  perform public.junior_request_dropins(s_now, cal, array[today + 7]);
  perform public.junior_request_dropins(s_week, cal, array[today + 6]);
  select id into d_eli from public.junior_dropins where player_id = eli and session_id = s_now;
  select id into d_req from public.junior_dropins where player_id = eli and session_id = s_week;
  select id into d_dec from public.junior_dropins where player_id = cal and session_id = s_week;
  select id into d_can from public.junior_dropins where player_id = cal and session_id = s_now;
  perform pg_temp.as_user(TARA);
  perform public.admin_decide_dropin(d_eli, true);
  perform public.admin_decide_dropin(d_can, true);
  perform public.admin_decide_dropin(d_dec, false);
  perform pg_temp.as_user(ROB);
  perform public.junior_cancel_dropin(d_can);
  perform pg_temp.as_user(null);
  update public.junior_dropins set class_date = today where id = d_eli;

  -- ------------------------------------------------------------ w1
  perform pg_temp.as_user(CASEY);
  select string_agg(w.session_title || '/' || (w.class_date - today) || '/' || coalesce(w.kind, '-') || '/'
                    || coalesce(w.first_name, '-') || '/' || coalesce(w.age::text, '-') || '/' || w.absent,
                    ',' order by w.class_date, w.session_title, w.kind, w.first_name) into v
    from public.pro_junior_week() w where w.session_id in (s_now, s_late, s_week);
  -- Today: Now has Ava (session) and Eli (approved drop-in); Late has Ava.
  -- Day 6: Week has Eli pending; Cal's declined date is not there.
  -- Day 7 (Ava's Can't Attend, Cal's canceled drop-in) is past the week.
  insert into _probe_result values ('w1a_the_week_and_only_it',
    'Late/0/session/Ava/10/false,Now/0/dropin/Eli/10/false,Now/0/session/Ava/10/false,Week/6/requested/Eli/10/false', v);
  -- A count, not text: the harness passes any actual that contains a
  -- lettered expected, so extra rows after w1a's would not fail it.
  select count(*) into n from public.pro_junior_week() w where w.session_id in (s_now, s_late, s_week);
  insert into _probe_result values ('w1e_four_rows_exactly', '4', n::text);
  select w.parent_first_name || ' ' || w.parent_phone into v
    from public.pro_junior_week() w where w.row_id = sg_ava and w.class_date = today;
  insert into _probe_result values ('w1b_parent_and_phone', 'Maria 704-555-0102', v);
  select count(*) into n from public.pro_junior_week() w where w.row_id = d_dec;
  insert into _probe_result values ('w1c_declined_not_shown', '0', n::text);

  -- Move the week back one day so day 7 is day 6: the absence and the
  -- canceled drop-in come into view. Done by moving the session, as Tara would not; data only.
  perform pg_temp.as_user(null);
  update public.junior_sessions set first_date = first_date - 1, last_date = last_date - 1 where id = s_now;
  update public.junior_session_absences set class_date = class_date - 1 where signup_id = sg_ava;
  update public.junior_dropins set class_date = class_date - 1 where id in (d_eli, d_can);
  perform pg_temp.as_user(CASEY);
  select string_agg(w.kind || '/' || w.first_name || '/' || w.absent, ',' order by w.kind, w.first_name) into v
    from public.pro_junior_week() w where w.session_id = s_now and w.class_date = today + 6;
  insert into _probe_result values ('w1d_absent_and_canceled_shown', 'canceled/Cal/false,session/Ava/true', v);
  -- Cal asks for that day again: the canceled row gives way to the live one.
  perform pg_temp.as_user(ROB);
  select x.dropin_id into d_back from public.junior_request_dropins(s_now, cal, array[today + 6]) x;
  perform pg_temp.as_user(CASEY);
  select string_agg(w.kind, ',') into v
    from public.pro_junior_week() w where w.session_id = s_now and w.class_date = today + 6 and w.first_name = 'Cal';
  insert into _probe_result values ('w6e_canceled_hidden_when_back', 'requested', v);
  select count(*) into n
    from public.pro_junior_week() w where w.session_id = s_now and w.class_date = today + 6 and w.first_name = 'Cal';
  insert into _probe_result values ('w6f_cal_once', '1', n::text);
  -- Rob takes it back before Tara answers: a request canceled unanswered
  -- is no cancellation to show.
  perform pg_temp.as_user(ROB);
  perform public.junior_cancel_dropin(d_back);
  perform pg_temp.as_user(CASEY);
  select count(*) into n from public.pro_junior_week() w where w.row_id = d_back;
  insert into _probe_result values ('w6h_unanswered_cancel_not_shown', '0', n::text);
  perform pg_temp.as_user(null);
  update public.junior_sessions set first_date = first_date + 1, last_date = last_date + 1 where id = s_now;
  update public.junior_session_absences set class_date = class_date + 1 where signup_id = sg_ava;
  update public.junior_dropins set class_date = class_date + 1 where id in (d_eli, d_can, d_back);

  -- ------------------------------------------------------------ w6
  perform pg_temp.as_user(CASEY);
  insert into _probe_result values ('w6a_columns_are_the_contract',
    'TABLE(session_id uuid, program_name text, session_title text, class_date date, starts_at timestamp with time zone, ends_at timestamp with time zone, kind text, row_id uuid, child_id uuid, first_name text, last_name text, age integer, parent_first_name text, parent_last_name text, parent_phone text, absent boolean, no_show boolean)',
    pg_get_function_result('public.pro_junior_week()'::regprocedure));
  perform pg_temp.as_user(null);
  update public.junior_sessions set status = 'draft' where id = s_week;
  perform pg_temp.as_user(CASEY);
  select count(*) into n from public.pro_junior_week() w where w.session_id = s_week;
  insert into _probe_result values ('w6b_draft_not_shown', '0', n::text);
  perform pg_temp.as_user(null);
  update public.junior_sessions set status = 'canceled' where id = s_week;
  perform pg_temp.as_user(CASEY);
  select count(*) into n from public.pro_junior_week() w where w.session_id = s_week;
  insert into _probe_result values ('w6c_canceled_session_not_shown', '0', n::text);
  perform pg_temp.as_user(null);
  update public.junior_sessions set status = 'published' where id = s_week;
  update public.junior_session_signups set status = 'canceled' where id = sg_late;
  perform pg_temp.as_user(CASEY);
  select string_agg(coalesce(w.kind, '-'), ',') into v from public.pro_junior_week() w where w.session_id = s_late;
  insert into _probe_result values ('w6d_canceled_signup_leaves_the_class_alone', '-', v);
  perform pg_temp.as_user(null);
  update public.junior_session_signups set status = 'in' where id = sg_late;
  -- Data only: Tara's admin_add_session_skip refuses a day with drop-ins on it.
  perform pg_temp.as_user(null);
  insert into public.junior_session_skips (session_id, skip_date) values (s_week, today + 6);
  perform pg_temp.as_user(CASEY);
  select count(*) into n from public.pro_junior_week() w where w.session_id = s_week;
  insert into _probe_result values ('w6g_day_off_not_shown', '0', n::text);
  perform pg_temp.as_user(null);
  update public.junior_session_skips set removed_at = now() where session_id = s_week;

  -- ------------------------------------------------------------ w2
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('w2a_parent_refused', 'not_authorized',
    pg_temp.try('select public.pro_junior_week()'));
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('w2b_admin_is_not_a_pro', 'not_authorized',
    pg_temp.try('select public.pro_junior_week()'));

  -- ------------------------------------------------------------ w3
  perform pg_temp.as_user(CASEY);
  insert into _probe_result values ('w3a_mark_no_show', 'ok',
    pg_temp.try(format('select public.pro_set_junior_no_show(%L, null, %L, true)', sg_ava, today)));
  select string_agg(w.no_show::text, ',') into v
    from public.pro_junior_week() w where w.row_id = sg_ava and w.class_date = today;
  insert into _probe_result values ('w3b_shows_no_show', 'true', v);
  select count(*) into n from public.junior_session_no_shows where signup_id = sg_ava and class_date = today and marked_by = CASEY;
  insert into _probe_result values ('w3c_one_row_by_the_pro', '1', n::text);
  perform public.pro_set_junior_no_show(sg_ava, null, today, true);
  select count(*) into n from public.junior_session_no_shows where signup_id = sg_ava;
  insert into _probe_result values ('w3d_twice_still_one', '1', n::text);
  perform pg_temp.as_user(TARA);
  select array_to_string(r.no_shows, ',') into v
    from public.admin_junior_session_roster(s_now) r where r.signup_id = sg_ava;
  insert into _probe_result values ('w7a_tara_sees_the_no_show', today::text, v);
  perform pg_temp.as_user(CASEY);
  perform public.pro_set_junior_no_show(sg_ava, null, today, false);
  select count(*) || ':' || bool_or(no_show) into v from public.junior_session_no_shows where signup_id = sg_ava;
  insert into _probe_result values ('w3e_came_again_row_kept', '1:false', v);
  perform pg_temp.as_user(TARA);
  select coalesce(array_to_string(r.no_shows, ','), 'null') into v
    from public.admin_junior_session_roster(s_now) r where r.signup_id = sg_ava;
  insert into _probe_result values ('w7c_came_again_off_her_roster', '', v);
  perform pg_temp.as_user(CASEY);
  insert into _probe_result values ('w3f_next_week_not_today', 'not_today',
    pg_temp.try(format('select public.pro_set_junior_no_show(%L, null, %L, true)', sg_ava, today + 7)));
  insert into _probe_result values ('w3g_not_a_class_date', 'not_today',
    pg_temp.try(format('select public.pro_set_junior_no_show(%L, null, %L, true)', sg_ava, today + 1)));
  -- Today, started at 00:00 had it been a class: refused for the date alone.
  insert into _probe_result values ('w3k_today_but_not_its_class_date', 'not_today',
    pg_temp.try(format('select public.pro_set_junior_no_show(%L, null, %L, true)', sg_tom, today)));
  insert into _probe_result values ('w3h_not_started', 'class_not_started',
    pg_temp.try(format('select public.pro_set_junior_no_show(%L, null, %L, true)', sg_late, today)));
  insert into _probe_result values ('w3i_one_of_the_two', 'invalid_argument',
    pg_temp.try(format('select public.pro_set_junior_no_show(%L, %L, %L, true)', sg_ava, d_eli, today)));
  select count(*) || ':' || bool_or(no_show) into v from public.junior_session_no_shows;
  insert into _probe_result values ('w3j_refusals_wrote_nothing', '1:false', v);

  -- ------------------------------------------------------------ w4
  insert into _probe_result values ('w4a_pending_refused', 'not_today',
    pg_temp.try(format('select public.pro_set_junior_no_show(null, %L, null, true)', d_req)));
  perform pg_temp.as_user(TARA);
  perform public.admin_decide_dropin(d_req, true);
  perform pg_temp.as_user(CASEY);
  insert into _probe_result values ('w4f_approved_other_day_not_today', 'not_today',
    pg_temp.try(format('select public.pro_set_junior_no_show(null, %L, null, true)', d_req)));
  -- A second approved drop-in on today's class, Cal's, left uncharged.
  perform pg_temp.as_user(ROB);
  select x.dropin_id into d_cal from public.junior_request_dropins(s_now, cal, array[today + 7]) x;
  -- Still a request, on today's started class: refused for that alone.
  perform pg_temp.as_user(null);
  update public.junior_dropins set class_date = today where id = d_cal;
  perform pg_temp.as_user(CASEY);
  insert into _probe_result values ('w4j_pending_today_refused', 'not_today',
    pg_temp.try(format('select public.pro_set_junior_no_show(null, %L, null, true)', d_cal)));
  perform pg_temp.as_user(null);
  update public.junior_dropins set class_date = today + 7 where id = d_cal;
  perform pg_temp.as_user(TARA);
  perform public.admin_decide_dropin(d_cal, true);
  perform pg_temp.as_user(null);
  update public.junior_dropins set class_date = today where id = d_cal;
  perform pg_temp.as_user(CASEY);
  insert into _probe_result values ('w4b_approved_marked', 'ok',
    pg_temp.try(format('select public.pro_set_junior_no_show(null, %L, null, true)', d_eli)));
  select no_show::text into v from public.junior_dropins where id = d_eli;
  insert into _probe_result values ('w4c_drop_in_no_show', 'true', v);
  perform pg_temp.as_user(null);
  insert into public.payments (junior_dropin_id, account_id, kind, amount_cents, status, livemode)
  values (d_eli, MARIA, 'dropin_fee', 2000, 'succeeded', true);
  perform pg_temp.as_user(CASEY);
  insert into _probe_result values ('w4d_charged_is_locked', 'clinic_locked',
    pg_temp.try(format('select public.pro_set_junior_no_show(null, %L, null, false)', d_eli)));
  select no_show::text into v from public.junior_dropins where id = d_eli;
  insert into _probe_result values ('w4e_still_no_show', 'true', v);
  -- The uncharged drop-in and the session child answer the same: nothing
  -- tells the pro which family was charged.
  insert into _probe_result values ('w4g_uncharged_drop_in_same_answer', 'clinic_locked',
    pg_temp.try(format('select public.pro_set_junior_no_show(null, %L, null, true)', d_cal)));
  insert into _probe_result values ('w4h_session_child_same_answer', 'clinic_locked',
    pg_temp.try(format('select public.pro_set_junior_no_show(%L, null, %L, true)', sg_ava, today)));
  select (select no_show from public.junior_dropins where id = d_cal) || ':'
      || (select no_show from public.junior_session_no_shows where signup_id = sg_ava and class_date = today) into v;
  insert into _probe_result values ('w4i_nothing_moved', 'false:false', v);

  -- ------------------------------------------------------------ w5
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('w5a_parent_cannot_mark', 'not_authorized',
    pg_temp.try(format('select public.pro_set_junior_no_show(%L, null, %L, true)', sg_ava, today)));
  select coalesce(string_agg(r || ':' || pr, ','), '') into v
    from unnest(array['anon', 'authenticated']) r,
         unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER']) pr
   where has_table_privilege(r, 'public.junior_session_no_shows', pr);
  insert into _probe_result values ('w5b_no_direct_table_access', '', v);
  select (has_function_privilege('authenticated', 'public.pro_junior_class_locked(uuid, date)', 'execute')
       or has_function_privilege('anon', 'public.pro_junior_week()', 'execute')
       or has_function_privilege('anon', 'public.pro_set_junior_no_show(uuid, uuid, date, boolean)', 'execute'))::text into v;
  insert into _probe_result values ('w5c_function_grants', 'false', v);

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
