-- tara_answers_1209.sql
--
-- Tara's answers of 2026-12-09 (decision 0069), each with a database
-- consequence, from her words:
--
--   t1  Question 174, "Let me charge it. So no not automatically": a
--       session sign-up writes no charge; her tap does.
--   t2  Question 181, "Yes kids under members get member pricing": a
--       member parent who does not play (no rating, decision 0067) gets the
--       member price for their child.
--   t3  Question 191, "They do not need to sign adult waiver unless they
--       play": a parent with no adult waiver signs a child up; registering
--       for a clinic themselves is still refused, and so are a late
--       request and accepting an invitation (20261210000002: the apps' wall
--       had been the only thing asking on those two).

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
  orange uuid; s uuid; kid uuid; sg uuid; c uuid; c_late uuid; r_inv uuid; me uuid; tp uuid; r_tara uuid; today date; v text; n int;
begin
  today := (now() at time zone 'America/New_York')::date;
  select id into orange from public.junior_programs where name = 'Orange Dot';
  insert into public.waivers (version, kind, title, organizer, body)
  values ('t1209', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 't1209')
  on conflict (key) do update set value = excluded.value;

  -- Maria as a member parent who does not play, with no adult waiver.
  update public.players set adult_rating = null, is_member = true where account_id = MARIA and kind = 'adult';
  delete from public.waiver_acceptances where account_id = MARIA;
  update public.accounts set stripe_customer_id = 'cus_probe_t1209', card_last4 = '4242' where id = MARIA;

  perform pg_temp.as_user(TARA);
  select id into s from public.admin_save_junior_session(null, orange, 'Answers', today + 7, today + 28, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  perform public.admin_publish_junior_session(s);
  select id into c from public.admin_upsert_clinic(null, 'Answers Probe Coed', 'coed', now() + interval '3 days', 60, 8,
      null, null, now() - interval '2 days', now() - interval '1 day', null);
  -- Closed an hour ago, starts in a day: late requests only.
  select id into c_late from public.admin_upsert_clinic(null, 'Answers Probe Late', 'coed', now() + interval '1 day', 60, 8,
      null, null, now() - interval '3 days', now() - interval '2 days', now() - interval '1 hour');
  perform pg_temp.as_user(null);
  update public.clinics set status = 'published' where id in (c, c_late);
  select id into me from public.players where account_id = MARIA and kind = 'adult';
  -- An invitation waiting for Maria, data only.
  insert into public.registrations (clinic_id, player_id, status, source)
  values (c, me, 'response_needed', 'admin') returning id into r_inv;

  perform pg_temp.as_user(MARIA);
  select id into kid from public.add_my_child('Tess', 'Answers', (today - interval '8 years')::date);
  perform public.accept_child_waiver(kid, 't1209', 'Maria Answers');

  -- t3a: the child signs up without the parent's adult waiver.
  insert into _probe_result values ('t3a_child_signs_up_without_adult_waiver', 'ok',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s, kid)));
  select id into sg from public.junior_session_signups where session_id = s and player_id = kid and status = 'in';

  -- t2: the member price, though the parent has no rating.
  select price_cents::text || ':' || was_member into v from public.junior_session_signups where id = sg;
  insert into _probe_result values ('t2_member_price_for_a_parent_who_does_not_play', '16000:true', v);

  -- t1: nothing charged at sign-up.
  select count(*) into n from public.payments where junior_signup_id = sg;
  insert into _probe_result values ('t1_sign_up_charges_nothing', '0', n::text);

  -- t3b: the parent registering for a clinic themselves is refused, and no row.
  insert into _probe_result values ('t3b_parent_playing_needs_the_waiver', 'waiver_required',
    pg_temp.try(format('select public.register_for_clinic(%L, (select id from public.players where account_id = %L and kind = ''adult''))', c, MARIA)));
  select count(*) into n from public.registrations where clinic_id = c and status = 'in';
  insert into _probe_result values ('t3c_and_no_registration', '0', n::text);
  insert into _probe_result values ('t3d_late_request_needs_the_waiver', 'waiver_required',
    pg_temp.try(format('select public.request_late_spot(%L, %L, null)', c_late, me)));
  select count(*) into n from public.late_requests where clinic_id = c_late;
  insert into _probe_result values ('t3e_and_no_late_request', '0', n::text);
  insert into _probe_result values ('t3f_accept_needs_the_waiver', 'waiver_required',
    pg_temp.try(format('select public.respond_to_invitation(%L, true)', r_inv)));
  select status::text into v from public.registrations where id = r_inv;
  insert into _probe_result values ('t3g_still_response_needed', 'response_needed', v);
  -- Declining needs no waiver, and lands on the Waitlist.
  insert into _probe_result values ('t3h_decline_needs_none', 'ok',
    pg_temp.try(format('select public.respond_to_invitation(%L, false)', r_inv)));
  select status::text into v from public.registrations where id = r_inv;
  insert into _probe_result values ('t3k_declined_back_to_the_waitlist', 'pool', v);

  -- Tara signs no waiver and is exempt, as at register_for_clinic: her own
  -- adult player (none is seeded) asks late and accepts.
  perform pg_temp.as_user(null);
  insert into public.players (account_id, kind, first_name, last_name, is_member, is_active)
  values (TARA, 'adult', 'Tara', 'Answers', true, true) returning id into tp;
  insert into public.registrations (clinic_id, player_id, status, source)
  values (c, tp, 'response_needed', 'admin') returning id into r_tara;
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('t3i_tara_asks_late_unsigned', 'ok',
    pg_temp.try(format('select public.request_late_spot(%L, %L, null)', c_late, tp)));
  insert into _probe_result values ('t3j_tara_accepts_unsigned', 'ok',
    pg_temp.try(format('select public.respond_to_invitation(%L, true)', r_tara)));
  select (select count(*) from public.late_requests where clinic_id = c_late and player_id = tp) || ':'
      || (select status::text from public.registrations where id = r_tara) into v;
  insert into _probe_result values ('t3l_and_both_landed', '1:in', v);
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
