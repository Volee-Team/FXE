-- junior_ages.sql
--
-- A program's ages decide who sees it (decision 0065, 20261207000001).
-- Written from the rules, not from the functions:
--
--   Tara, 2026-12-06: "Shae is 10 and can see the red dot as an option ...
--   she shouldn't see red bc of her age", "Basically anyone 7+ shouldn't
--   see red dot." Red Dot is "Ages 3-6".
--   John, the same night: both directions (a 9-year-old does not see
--   "Ages 10+"); hidden from the parent; only Tara puts a child in one, and
--   her Add asks her to confirm first.
--
--   g1  The ages are read from her text: "Ages 3-6" is 3 to 6, "Ages 10+" is
--       10 and up; anything that is not a range hides nothing.
--   g2  A child of 7 does not see a 3-6 program; one day before turning 7,
--       the child does. A child of 9 does not see "Ages 10+"; on the 10th
--       birthday, the child does. "Level Based" is seen by everyone.
--   g3  The same for the child's sessions and juniors clinics.
--   g4  A parent cannot sign up, ask for a drop-in, register or file a late
--       request for a child outside the ages: age_out_of_range, no row.
--   g5  Tara can: her check says the child is outside, then her Add works,
--       and the child then sees the session and its program (nothing a
--       parent holds disappears). Her approval stands over the ages (the
--       child sees and can book that program); her place_player and her
--       invitation work, and the parent's Accept of it.
--   g7  What keeps a program on an out-of-age child's page: something live
--       (a session not over, a drop-in to come, a clinic Tara placed them
--       in and has not removed them from) or an open or approved answer.
--       An ended session or a declined request does not.
--   g6  Nothing else moves: the old list (list_junior_programs, the 1.1.0
--       app) still lists every program; a parent cannot run Tara's check
--       or read another family's child.
--
-- Birthdays are relative to today, so the probe does not age. Lists are
-- compared in brackets: the harness passes any actual that CONTAINS an
-- expected with a letter, so "Level,Red,Ten" would pass "Level". Every
-- expected value is the literal answer of the rule.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;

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

-- ------------------------------------------------------------------ g1
-- Literal answers, worked out from her text by hand.
insert into _probe_result values
  ('g1a_3_to_6',        '3/6',   pg_temp.val($q$select r.min_age || '/' || r.max_age from public.junior_age_range('Ages 3-6') r$q$)),
  ('g1b_10_plus',       '10/-',  pg_temp.val($q$select r.min_age || '/' || coalesce(r.max_age::text, '-') from public.junior_age_range('Ages 10+') r$q$)),
  ('g1c_dash_and_case', '6/12',  pg_temp.val($q$select r.min_age || '/' || r.max_age from public.junior_age_range('ages 6 – 12') r$q$)),
  ('g1d_and_up',        '10/-',  pg_temp.val($q$select r.min_age || '/' || coalesce(r.max_age::text, '-') from public.junior_age_range('Ages 10 and up') r$q$)),
  ('g1e_level_based',   '-/-',   pg_temp.val($q$select coalesce(r.min_age::text, '-') || '/' || coalesce(r.max_age::text, '-') from public.junior_age_range('Level Based') r$q$)),
  ('g1f_names',         '-/-',   pg_temp.val($q$select coalesce(r.min_age::text, '-') || '/' || coalesce(r.max_age::text, '-') from public.junior_age_range('Junior Elite/Elite') r$q$)),
  ('g1g_empty',         '-/-',   pg_temp.val($q$select coalesce(r.min_age::text, '-') || '/' || coalesce(r.max_age::text, '-') from public.junior_age_range('') r$q$)),
  ('g1h_backwards',     '-/-',   pg_temp.val($q$select coalesce(r.min_age::text, '-') || '/' || coalesce(r.max_age::text, '-') from public.junior_age_range('Ages 9-3') r$q$)),
  -- The age on a given day: born 2019-12-10, 6 on 2026-12-09, 7 on 2026-12-10.
  ('g1i_day_before_7th', 'true',  pg_temp.val($q$select public.junior_age_fits('Ages 3-6', date '2019-12-10', date '2026-12-09')::text$q$)),
  ('g1j_on_7th',         'false', pg_temp.val($q$select public.junior_age_fits('Ages 3-6', date '2019-12-10', date '2026-12-10')::text$q$)),
  -- Today is New York's date, not the database's (UTC turns over at 7 PM).
  ('g1k_today_is_new_york', 'true', pg_temp.val($q$select (pg_get_function_arguments('public.junior_age_fits(text,date,date)'::regprocedure) like '%America/New_York%')::text$q$));

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  red uuid; ten uuid; lvl uuid; teen uuid;
  seven uuid; six uuid; nine uuid; tenyo uuid;
  mon date; starts timestamptz;
  s_red uuid; s_ten uuid; s_lvl uuid; s_teen uuid; s_past uuid; k_red uuid; k_late uuid;
  n int; v text; reg uuid;
  -- Birthdays on New York's date, the date the functions use; on the
  -- database's date the probe would flake between 7 PM and midnight.
  ny date := (now() at time zone 'America/New_York')::date;
begin
  mon := current_date + ((8 - extract(isodow from current_date)::int) % 7) + 7;
  starts := (mon + time '16:00') at time zone 'America/New_York';

  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order) values
    ('Probe Red', 'Ages 3-6', false, 90), ('Probe Ten Up', 'Ages 10+', false, 91),
    ('Probe Level', 'Level Based', false, 92), ('Probe Teen Elite', 'Ages 12-18', true, 93);
  select id into red  from public.junior_programs where name = 'Probe Red';
  select id into ten  from public.junior_programs where name = 'Probe Ten Up';
  select id into lvl  from public.junior_programs where name = 'Probe Level';
  select id into teen from public.junior_programs where name = 'Probe Teen Elite';

  insert into public.waivers (version, kind, title, organizer, body)
  values ('p-ages', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p-ages')
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242',
         card_declined_at = null
   where id = MARIA;

  perform pg_temp.as_user(MARIA);
  select id into seven from public.add_my_child('Seven', 'Ages', (ny - interval '7 years')::date);
  select id into six   from public.add_my_child('Six', 'Ages', (ny - interval '7 years' + interval '1 day')::date);
  select id into nine  from public.add_my_child('Nine', 'Ages', (ny - interval '10 years' + interval '1 day')::date);
  select id into tenyo from public.add_my_child('Ten', 'Ages', (ny - interval '10 years')::date);
  perform public.accept_child_waiver(x, 'p-ages', 'Maria Probe') from unnest(array[seven, six, nine, tenyo]) x;

  perform pg_temp.as_user(TARA);
  select id into s_red from public.admin_save_junior_session(null, red, 'Red', mon, mon + 21, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_ten from public.admin_save_junior_session(null, ten, 'Ten', mon, mon + 21, '17:00', '18:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_lvl from public.admin_save_junior_session(null, lvl, 'Level', mon, mon + 21, '18:00', '19:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_teen from public.admin_save_junior_session(null, teen, 'Teen', mon, mon + 21, '19:00', '20:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  perform public.admin_publish_junior_session(s) from unnest(array[s_red, s_ten, s_lvl, s_teen]) s;
  select id into k_red from public.admin_upsert_clinic(null, 'Red Probe Day', 'juniors', starts, 60, 12,
      null, null, now() - interval '2 days', now() - interval '1 hour', null);
  -- Starts in two hours, closed a minute ago: late requests only.
  select id into k_late from public.admin_upsert_clinic(null, 'Red Probe Late', 'juniors', now() + interval '2 hours', 60, 12,
      null, null, now() - interval '2 days', now() - interval '1 day', now() - interval '1 minute');
  perform public.admin_set_clinic_program(x, red) from unnest(array[k_red, k_late]) x;
  perform public.admin_set_clinic_prices(x, 2500, 3000) from unnest(array[k_red, k_late]) x;
  perform pg_temp.as_user(null);
  update public.clinics set status = 'published' where id in (k_red, k_late);

  -- ------------------------------------------------------------ g2
  perform pg_temp.as_user(MARIA);
  select string_agg(p.name, ',' order by p.name) into v from public.junior_programs_for_child(seven) p where p.name like 'Probe%';
  insert into _probe_result values ('g2a_seven_sees_level_only', '[Probe Level]', '[' || coalesce(v, '') || ']');
  select string_agg(p.name, ',' order by p.name) into v from public.junior_programs_for_child(six) p where p.name like 'Probe%';
  insert into _probe_result values ('g2b_six_sees_red', '[Probe Level,Probe Red]', '[' || coalesce(v, '') || ']');
  select string_agg(p.name, ',' order by p.name) into v from public.junior_programs_for_child(nine) p where p.name like 'Probe%';
  insert into _probe_result values ('g2c_nine_no_ten_up', '[Probe Level]', '[' || coalesce(v, '') || ']');
  select string_agg(p.name, ',' order by p.name) into v from public.junior_programs_for_child(tenyo) p where p.name like 'Probe%';
  insert into _probe_result values ('g2d_ten_sees_ten_up', '[Probe Level,Probe Ten Up]', '[' || coalesce(v, '') || ']');
  -- Seed programs: Junior Elite and Elite have no ages, so a 7-year-old
  -- still sees both (her approval gates them, not an age).
  select string_agg(p.name, ',' order by p.name) into v from public.junior_programs_for_child(seven) p
   where p.name in ('Junior Elite', 'Elite', 'Red Dot', 'Orange Dot', 'Recreational Yellow');
  insert into _probe_result values ('g2e_seven_seed_programs', '[Elite,Junior Elite,Orange Dot]', '[' || coalesce(v, '') || ']');

  -- ------------------------------------------------------------ g3
  select string_agg(x.title, ',' order by x.title) into v from public.junior_sessions_for_child(seven) x
   where x.session_id in (s_red, s_ten, s_lvl);
  insert into _probe_result values ('g3a_seven_sessions', '[Level]', '[' || coalesce(v, '') || ']');
  select string_agg(x.title, ',' order by x.title) into v from public.junior_sessions_for_child(six) x
   where x.session_id in (s_red, s_ten, s_lvl);
  insert into _probe_result values ('g3b_six_sessions', '[Level,Red]', '[' || coalesce(v, '') || ']');
  select string_agg(x.title, ',' order by x.title) into v from public.junior_sessions_for_child(tenyo) x
   where x.session_id in (s_red, s_ten, s_lvl);
  insert into _probe_result values ('g3c_ten_sessions', '[Level,Ten]', '[' || coalesce(v, '') || ']');
  select count(*) into n from public.junior_clinics_for_child(seven) x where x.clinic_id = k_red;
  insert into _probe_result values ('g3d_seven_no_red_clinic', '0', n::text);
  select count(*) into n from public.junior_clinics_for_child(six) x where x.clinic_id = k_red;
  insert into _probe_result values ('g3e_six_sees_red_clinic', '1', n::text);

  -- ------------------------------------------------------------ g4
  insert into _probe_result values ('g4a_signup_refused', 'age_out_of_range',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_red, seven)));
  insert into _probe_result values ('g4b_dropin_refused', 'age_out_of_range',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, array[%L::date])', s_red, seven, mon)));
  insert into _probe_result values ('g4c_register_refused', 'age_out_of_range',
    pg_temp.try(format('select public.register_for_clinic(%L, %L, null)', k_red, seven)));
  insert into _probe_result values ('g4d_late_request_refused', 'age_out_of_range',
    pg_temp.try(format('select public.request_late_spot(%L, %L)', k_late, seven)));
  insert into _probe_result values ('g4e_nine_ten_up_refused', 'age_out_of_range',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_ten, nine)));
  select (select count(*) from public.junior_session_signups where player_id in (seven, nine))
       + (select count(*) from public.junior_dropins where player_id = seven)
       + (select count(*) from public.registrations where player_id = seven)
       + (select count(*) from public.late_requests where player_id = seven) into n;
  insert into _probe_result values ('g4f_no_rows', '0', n::text);
  -- Inside the ages, the same calls work (a drop-in first: a sign-up then
  -- covers it).
  insert into _probe_result values ('g4j_six_asks_dropin', 'ok',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, array[%L::date])', s_red, six, mon)));
  insert into _probe_result values ('g4k_six_asks_late', 'ok',
    pg_temp.try(format('select public.request_late_spot(%L, %L)', k_late, six)));
  insert into _probe_result values ('g4g_six_signs_up', 'ok',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_red, six)));
  insert into _probe_result values ('g4h_six_registers', 'ok',
    pg_temp.try(format('select public.register_for_clinic(%L, %L, null)', k_red, six)));
  insert into _probe_result values ('g4i_ten_signs_up', 'ok',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_ten, tenyo)));

  -- ------------------------------------------------------------ g6 (parent side)
  insert into _probe_result values ('g6a_parent_no_check', 'not_authorized',
    pg_temp.try(format('select * from public.admin_junior_age_check(%L, %L)', s_red, seven)));
  select count(*) into n from public.list_junior_programs() p where p.name like 'Probe%';
  insert into _probe_result values ('g6b_old_list_unchanged', '4', n::text);
  perform pg_temp.as_user(ROB);
  insert into _probe_result values ('g6c_other_family_refused', 'not_your_child',
    pg_temp.try(format('select * from public.junior_programs_for_child(%L)', seven)));

  -- ------------------------------------------------------------ g5
  perform pg_temp.as_user(TARA);
  select c.fits || '/' || c.age || '/' || c.age_guidance into v from public.admin_junior_age_check(s_red, seven) c;
  insert into _probe_result values ('g5a_check_says_outside', 'false/7/Ages 3-6', coalesce(v, 'none'));
  select c.fits || '/' || c.age into v from public.admin_junior_age_check(s_red, six) c;
  insert into _probe_result values ('g5b_check_says_inside', 'true/6', coalesce(v, 'none'));
  insert into _probe_result values ('g5c_tara_adds', 'ok',
    pg_temp.try(format('select public.admin_add_to_session(%L, %L)', s_red, seven)));
  perform public.admin_preapprove_program(seven, teen);
  perform pg_temp.as_user(MARIA);
  select count(*) into n from public.junior_sessions_for_child(seven) x where x.session_id = s_red and x.my_signup_id is not null;
  insert into _probe_result values ('g5d_parent_sees_her_add', '1', n::text);
  select string_agg(p.name, ',' order by p.name) into v from public.junior_programs_for_child(seven) p where p.name like 'Probe%';
  insert into _probe_result values ('g5e_programs_follow_her', '[Probe Level,Probe Red,Probe Teen Elite]', '[' || coalesce(v, '') || ']');
  -- Her approval stands over the ages (decision 0065, default (a)): the
  -- 7-year-old sees the Teen session and can sign up for it.
  select count(*) into n from public.junior_sessions_for_child(seven) x where x.session_id = s_teen;
  insert into _probe_result values ('g5f_approved_sees_session', '1', n::text);
  insert into _probe_result values ('g5g_approved_signs_up', 'ok',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_teen, seven)));
  -- Tara's invitation to a clinic outside the ages: the parent's Accept works.
  perform pg_temp.as_user(TARA);
  perform public.admin_invite_player(k_red, seven);
  -- And her place_player on a clinic outside the ages.
  insert into _probe_result values ('g5h_tara_places', 'ok',
    pg_temp.try(format('select public.place_player(%L, %L, %L)', k_late, tenyo, 'in')));
  perform pg_temp.as_user(MARIA);
  select id into reg from public.registrations where clinic_id = k_red and player_id = seven and status = 'response_needed';
  insert into _probe_result values ('g5i_parent_accepts_her_invite', 'ok',
    pg_temp.try(format('select public.respond_to_invitation(%L, true)', reg)));
  -- A clinic she placed a child in keeps its program on the child's list.
  select string_agg(p.name, ',' order by p.name) into v from public.junior_programs_for_child(tenyo) p where p.name like 'Probe%';
  insert into _probe_result values ('g5j_placed_clinic_keeps_program', '[Probe Level,Probe Red,Probe Ten Up]', '[' || coalesce(v, '') || ']');

  -- ------------------------------------------------------------ g7
  -- What keeps a program on an out-of-age child's page: something live, or
  -- an open answer. Nine is outside Probe Red (3-6) and Teen (12-18).
  perform pg_temp.as_user(null);
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (red, 'Past', ny - 63, ny - 42, '16:00', '17:00', 8, 16000, 18000, 2000, 2500,
          now() - interval '90 days', now() - interval '90 days', 'published', now() - interval '90 days')
  returning id into s_past;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s_past, nine, MARIA, 'in', 'parent', true, 16000);
  perform pg_temp.as_user(MARIA);
  select string_agg(p.name, ',' order by p.name) into v from public.junior_programs_for_child(nine) p where p.name like 'Probe%';
  insert into _probe_result values ('g7a_ended_session_lets_go', '[Probe Level]', '[' || coalesce(v, '') || ']');
  perform public.request_program_approval(nine, teen);
  select string_agg(p.name, ',' order by p.name) into v from public.junior_programs_for_child(nine) p where p.name like 'Probe%';
  insert into _probe_result values ('g7b_open_request_stays', '[Probe Level,Probe Teen Elite]', '[' || coalesce(v, '') || ']');
  perform pg_temp.as_user(TARA);
  perform public.admin_decide_program_approval(nine, teen, false);
  perform pg_temp.as_user(MARIA);
  select string_agg(p.name, ',' order by p.name) into v from public.junior_programs_for_child(nine) p where p.name like 'Probe%';
  insert into _probe_result values ('g7c_declined_goes', '[Probe Level]', '[' || coalesce(v, '') || ']');
  -- A drop-in to come keeps the session and its program (written as Tara's
  -- would be, with nobody signed in).
  perform pg_temp.as_user(null);
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s_red, nine, MARIA, mon, 'requested', true, 2000);
  perform pg_temp.as_user(MARIA);
  select string_agg(p.name, ',' order by p.name) into v from public.junior_programs_for_child(nine) p where p.name like 'Probe%';
  insert into _probe_result values ('g7d_dropin_keeps_program', '[Probe Level,Probe Red]', '[' || coalesce(v, '') || ']');
  select count(*) into n from public.junior_sessions_for_child(nine) x where x.session_id = s_red;
  insert into _probe_result values ('g7e_dropin_keeps_session', '1', n::text);
  -- Asking again for the same date answers as before: nothing new, no error.
  insert into _probe_result values ('g7f_second_tap_harmless', 'ok',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, array[%L::date])', s_red, nine, mon)));
  update public.junior_dropins set status = 'canceled', canceled_at = now() where player_id = nine;
  -- A clinic Tara placed the child in shows; once she removes them, it goes.
  perform pg_temp.as_user(TARA);
  perform public.place_player(k_red, nine, 'in');
  perform pg_temp.as_user(MARIA);
  select count(*) into n from public.junior_clinics_for_child(nine) x where x.clinic_id = k_red;
  insert into _probe_result values ('g7g_placed_clinic_shows', '1', n::text);
  perform pg_temp.as_user(TARA);
  select id into reg from public.registrations where clinic_id = k_red and player_id = nine and status = 'in';
  perform public.cancel_registration(reg, null);
  perform pg_temp.as_user(MARIA);
  select count(*) into n from public.junior_clinics_for_child(nine) x where x.clinic_id = k_red;
  insert into _probe_result values ('g7h_removed_clinic_goes', '0', n::text);
  perform pg_temp.as_user(null);
end;
$$;

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    when expected ~ '[A-Za-z]' and strpos(actual, expected) > 0 then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
