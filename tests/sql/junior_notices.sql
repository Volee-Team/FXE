-- junior_notices.sql
--
-- 20261210000006. Question 186's two silent moments, in the words John
-- approved 2026-12-10, written from those words, not the code:
--
--   a sign-up    "Quinn is in Red Dot, Mondays at 4:00 PM, starting Jan 4."
--   a decline    "Quinn's drop-in on Mon Jan 11 wasn't approved."
--                (pinned in junior_dropins.sql, d6i)
--
--   s1  The parent's own sign-up: one notice to the parent, about the child.
--   s2  A program named by its weekday does not say the weekday twice.
--   s3  Tara adding the child tells the parent the same way, and not Tara.
--   s4  A deleted account is told nothing.
--   s5  A late join names the next class, not a first class already past.
-- Expected dates are built from arrays, never to_char, so a formatting
-- mistake in the migration cannot agree with its own test.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create function pg_temp.as_user(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, true);
$f$;
-- "Jan 4" for a date, by hand.
create function pg_temp.mon_d(d date) returns text language sql as $f$
  select (array['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'])[extract(month from d)::int]
         || ' ' || extract(day from d)::int;
$f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  g_plain uuid; g_day uuid;
  quinn uuid; theo uuid; gone uuid;
  monday date; tuesday date; dob date;
  s_plain uuid; s_day uuid; s_tara uuid; s_late uuid;
  v text; n int;
begin
  dob := (current_date - interval '8 years 1 month')::date;
  -- The first Monday at least a week out, and the Tuesday after it.
  monday := current_date + 7 + ((8 - extract(isodow from current_date + 7)::int) % 7);
  tuesday := monday + 1;

  insert into public.waivers (version, kind, title, organizer, body)
  values ('p3-notices', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p3-notices')
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242'
   where id in (MARIA, ROB);
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Notice Dot', '', false, 90) returning id into g_plain;
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Notice Dot Tuesdays', '', false, 91) returning id into g_day;

  perform pg_temp.as_user(MARIA);
  select id into quinn from public.add_my_child('Quinn', 'Notice', dob);
  perform public.accept_child_waiver(quinn, 'p3-notices', 'Maria Probe');
  perform pg_temp.as_user(ROB);
  select id into theo from public.add_my_child('Theo', 'Notice', dob);
  perform public.accept_child_waiver(theo, 'p3-notices', 'Rob Probe');
  select id into gone from public.add_my_child('Gone', 'Notice', dob);

  perform pg_temp.as_user(TARA);
  select id into s_plain from public.admin_save_junior_session(null, g_plain, 'Plain', monday, monday + 21, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_day from public.admin_save_junior_session(null, g_day, 'Day', tuesday, tuesday + 21, '09:30', '10:30',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_tara from public.admin_save_junior_session(null, g_plain, 'Tara', monday, monday + 21, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  perform public.admin_publish_junior_session(s) from unnest(array[s_plain, s_day, s_tara]) s;

  -- ------------------------------------------------------------ s1, s2
  perform pg_temp.as_user(MARIA);
  perform public.junior_sign_up(s_plain, quinn);
  select string_agg(type || '|' || entity_type || '|' || (entity_id = quinn) || '|' || body, ',') into v
    from public.notifications where account_id = MARIA and type = 'session_signed_up';
  insert into _probe_result values ('s1_parent_hears_the_sign_up',
    'session_signed_up|player|true|Quinn is in Notice Dot, Mondays at 4:00 PM, starting ' || pg_temp.mon_d(monday) || '.',
    coalesce(v, 'NONE'));
  perform public.junior_sign_up(s_day, quinn);
  select body into v from public.notifications
   where account_id = MARIA and type = 'session_signed_up' and body like '%Tuesdays%';
  insert into _probe_result values ('s2_the_weekday_once',
    'Quinn is in Notice Dot Tuesdays at 9:30 AM, starting ' || pg_temp.mon_d(tuesday) || '.', coalesce(v, 'NONE'));

  -- ------------------------------------------------------------ s3
  perform pg_temp.as_user(TARA);
  perform public.admin_add_to_session(s_tara, theo);
  select string_agg(body, ',') into v from public.notifications where account_id = ROB and type = 'session_signed_up';
  insert into _probe_result values ('s3_taras_add_tells_the_parent',
    'Theo is in Notice Dot, Mondays at 4:00 PM, starting ' || pg_temp.mon_d(monday) || '.', coalesce(v, 'NONE'));
  select count(*) into n from public.notifications where account_id = TARA and type = 'session_signed_up';
  insert into _probe_result values ('s3b_not_tara', '0', n::text);

  -- ------------------------------------------------------------ s5
  -- Joining a session already under way: "starting" names the next class,
  -- not the first one (the sql-auditor, 2026-12-10). A session that began
  -- two weeks ago today runs weekly, so its next class is today.
  perform pg_temp.as_user(TARA);
  select id into s_late from public.admin_save_junior_session(null, g_plain, 'Late', current_date - 14, current_date + 14, '23:58', '23:59',
      8, 16000, 18000, 2000, 2500, now() - interval '20 days', now() - interval '19 days', true);
  perform public.admin_publish_junior_session(s_late);
  perform public.admin_add_to_session(s_late, quinn);
  select body into v from public.notifications
   where account_id = MARIA and type = 'session_signed_up' and entity_id = quinn and body like '%11:58 PM%';
  insert into _probe_result values ('s5_a_late_join_names_the_next_class',
    'Quinn is in Notice Dot, ' || (array['Sundays','Mondays','Tuesdays','Wednesdays','Thursdays','Fridays','Saturdays'])[extract(dow from current_date)::int + 1]
      || ' at 11:58 PM, starting ' || pg_temp.mon_d(current_date) || '.', coalesce(v, 'NONE'));

  -- ------------------------------------------------------------ s4
  -- A sign-up row for an account deleted since (data only: the app's paths
  -- refuse a deleted account before they get here).
  perform pg_temp.as_user(null);
  update public.accounts set deleted_at = now() where id = ROB;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s_plain, gone, ROB, 'in', 'tara', false, 18000);
  select count(*) into n from public.notifications where account_id = ROB and type = 'session_signed_up' and body like 'Gone%';
  insert into _probe_result values ('s4_deleted_account_told_nothing', '0', n::text);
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
