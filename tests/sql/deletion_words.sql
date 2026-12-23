-- deletion_words.sql
--
-- Deleting an account takes every word with it (20261223000006). Written from
-- the privacy policy: on deletion the name and phone "are removed", "the
-- notes you left for Tara" too, and history is kept "without your name".
--
--   w  a walk-in linked to the family: child's and parent's names, phone and
--      note gone, the row and its class kept. Another family's: untouched.
--   n  the member's own late-cancel note, late-request message and court
--      partner's name: gone. A note a pro wrote about them stays (decision
--      0039: Tara's notes stay).
--   l  a late request still waiting is closed; Tara can no longer place the
--      account, by approving or by hand.
--   k  linking a walk-in keeps the parent's typed name and phone, the only
--      record of them if the wrong child was picked.
--   b  running the same cleaning over an account deleted earlier (what the
--      migration does once) blanks it and touches nobody else.
--   x  nobody may call the cleaning.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated, anon;
-- Runs one statement as a signed-in person: 'ok:<value>' or 'err:<message>'.
create function pg_temp.as_user(p_uid uuid, p_sql text) returns text language plpgsql as $f$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into r;
    r := 'ok:' || coalesce(r, '');
  exception when others then
    r := 'err:' || sqlerrm;
  end;
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
  return r;
end $f$;
-- The same as the owner, for fixtures and for reading state back.
create function pg_temp.q(p_sql text) returns text language plpgsql as $f$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, '<null>');
exception when others then
  return 'err:' || sqlerrm;
end $f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  MARIA_P constant uuid := 'a0000000-0000-0000-0000-000000000001';
  ROB_P   constant uuid := 'a0000000-0000-0000-0000-000000000003';
  orange uuid; s uuid; k_m uuid; k_r uuid; w_m uuid; w_r uuid; w_new uuid; w_new2 uuid;
  c uuid; c2 uuid; r_own uuid; r_pro uuid; r_rob uuid; q uuid; q_rob uuid; bk uuid; today date; w text;
begin
  today := (now() at time zone 'America/New_York')::date;
  select id into orange from public.junior_programs where name = 'Orange Dot';
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (MARIA, 'junior', 'Ana', 'Alvarez', current_date - interval '9 years') returning id into k_m;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (ROB, 'junior', 'Ray', 'Delgado', current_date - interval '9 years') returning id into k_r;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity, member_price_cents, nonmember_price_cents,
      dropin_member_price_cents, dropin_nonmember_price_cents, member_opens_at, public_opens_at, status, published_at)
  values (orange, 'Words', today - 7, today + 14, '16:00', '17:00', 8, 9000, 9000, 2000, 2500, now() - interval '20 days', now() - interval '19 days', 'published', now()) returning id into s;
  insert into public.junior_walkins (session_id, class_date, child_first_name, child_last_name, parent_name, parent_phone, note)
  values (s, today, 'Annie', 'Alvarez', 'Maria A', '704-555-0101', 'left early') returning id into w_new;
  insert into public.junior_walkins (session_id, class_date, player_id, child_first_name, child_last_name, parent_name, parent_phone, note)
  values (s, today - 7, k_m, 'Annie', 'Alvarez', 'Maria A', '704-555-0101', 'left early') returning id into w_m;
  insert into public.junior_walkins (session_id, class_date, player_id, child_first_name, child_last_name, parent_name, parent_phone, note)
  values (s, today - 7, k_r, 'Ray', 'Delgado', 'Rob D', '704-555-0103', 'fine') returning id into w_r;
  insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, closes_at, internal_capacity, status)
  values ('Words', 'coed', now() + interval '2 hours', now() + interval '3 hours', 60, now() - interval '9 days', now() - interval '8 days', now() - interval '1 hour', 8, 'published') returning id into c;
  insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, internal_capacity, status)
  values ('Words past', 'coed', now() - interval '50 hours', now() - interval '49 hours', 60, now() - interval '9 days', now() - interval '8 days', 8, 'published') returning id into c2;
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes, late_cancel, canceled_at, canceled_by, cancel_note)
  values (c2, MARIA_P, 'canceled', 'self', 1800, true, 60, true, now(), MARIA, 'in hospital') returning id into r_own;
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes, late_cancel, canceled_at, canceled_by, cancel_note)
  values (c, MARIA_P, 'canceled', 'self', 1800, true, 60, true, now(), CASEY, 'texted the pro') returning id into r_pro;
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes, late_cancel, canceled_at, canceled_by, cancel_note)
  values (c2, ROB_P, 'canceled', 'self', 1800, false, 60, true, now(), ROB, 'flat tyre') returning id into r_rob;
  insert into public.late_requests (clinic_id, player_id, message) values (c, MARIA_P, 'please, my knee is better') returning id into q;
  insert into public.late_requests (clinic_id, player_id, message) values (c, ROB_P, 'room for one?') returning id into q_rob;
  insert into public.court_bookings (court, account_id, starts_at, ends_at, playing_with, status)
  values (2, MARIA, now() - interval '3 days', now() - interval '3 days' + interval '1 hour', 'Dana O', 'booked') returning id into bk;

  -- ------------------------------------------------------------ k
  perform pg_temp.as_user(TARA, format('select public.admin_link_walkin(%L, %L)', w_new, k_m));
  insert into _probe_result values ('k1_linking_keeps_the_parents_details', 'true|[Maria A]|[704-555-0101]',
    pg_temp.q(format('select (player_id = %L) || ''|['' || parent_name || '']|['' || parent_phone || '']'' from public.junior_walkins where id = %L', k_m, w_new)));

  -- ------------------------------------------------------------ x
  insert into _probe_result values ('x1_nobody_may_call_the_cleaning', 'false',
    (select bool_or(has_function_privilege(a, p.oid, 'EXECUTE'))::text from pg_proc p, unnest(array['anon', 'authenticated']) a
      where p.pronamespace = 'public'::regnamespace and p.proname in ('forget_account_words', 'accounts_deleted_forget_words')));

  -- ------------------------------------------------------------ the deletion
  perform pg_temp.as_user(MARIA, 'select public.delete_my_account()');
  w := 'select child_first_name || ''|'' || child_last_name || ''|['' || parent_name || ''|'' || parent_phone || ''|'' || note || '']|'' || class_date from public.junior_walkins where id = %L';
  insert into _probe_result values ('w1_walkin_blanked_and_kept', 'Deleted|Player|[||]|' || (today - 7), pg_temp.q(format(w, w_m)));
  insert into _probe_result values ('w2_the_linked_one_too', 'Deleted|Player|[||]|' || today, pg_temp.q(format(w, w_new)));
  insert into _probe_result values ('w3_another_familys_untouched', 'Ray|Delgado|[Rob D|704-555-0103|fine]|' || (today - 7), pg_temp.q(format(w, w_r)));
  insert into _probe_result values ('n1_own_late_cancel_note_gone', '<null>', pg_temp.q(format('select cancel_note from public.registrations where id = %L', r_own)));
  insert into _probe_result values ('n2_a_pros_note_stays', 'texted the pro', pg_temp.q(format('select cancel_note from public.registrations where id = %L', r_pro)));
  insert into _probe_result values ('n3_another_members_note_stays', 'flat tyre', pg_temp.q(format('select cancel_note from public.registrations where id = %L', r_rob)));
  insert into _probe_result values ('n4_court_partner_gone_booking_kept', '<null>|1',
    pg_temp.q(format('select playing_with from public.court_bookings where id = %L', bk)) || '|' || pg_temp.q(format('select count(*) from public.court_bookings where id = %L', bk)));
  insert into _probe_result values ('l1_late_request_closed_and_wordless', 'declined|gone', pg_temp.q(format('select status || ''|'' || coalesce(message, ''gone'') from public.late_requests where id = %L', q)));
  insert into _probe_result values ('l2_another_members_still_waits', 'pending|room for one?', pg_temp.q(format('select status || ''|'' || coalesce(message, ''gone'') from public.late_requests where id = %L', q_rob)));
  -- One that slipped past the deletion is refused at the placement.
  update public.late_requests set status = 'pending', resolved_at = null where id = q;
  insert into _probe_result values ('l3_cannot_be_approved', 'err:player_not_found', pg_temp.as_user(TARA, format('select status from public.resolve_late_request(%L, true)', q)));
  insert into _probe_result values ('l4_cannot_be_placed', 'err:player_not_found', pg_temp.as_user(TARA, format('select status from public.place_player(%L, %L, ''in'')', c, MARIA_P)));
  insert into _probe_result values ('l5_a_live_account_can', 'ok:in', pg_temp.as_user(TARA, format('select status from public.place_player(%L, %L, ''in'')', c, ROB_P)));

  -- ------------------------------------------------------------ b
  update public.junior_walkins set child_first_name = 'Ana', parent_phone = '704-555-0101' where id = w_m;
  perform public.forget_account_words(a.id) from public.accounts a where a.deleted_at is not null;
  insert into _probe_result values ('b1_an_earlier_deletion_is_cleaned', 'Deleted|Player|[||]|' || (today - 7), pg_temp.q(format(w, w_m)));
  insert into _probe_result values ('b2_and_nobody_else', 'Ray|Delgado|[Rob D|704-555-0103|fine]|' || (today - 7), pg_temp.q(format(w, w_r)));
end $$;

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
