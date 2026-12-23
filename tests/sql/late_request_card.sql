-- late_request_card.sql
--
-- The late door asks what the other doors ask, and a past request is past
-- (20261223000004). Written from decisions 0012 ("Cannot sign up without
-- proper, transactional card"), 0024 and question 107, which hold for
-- Register and Accept, and from audit findings B5, B9 and S10.
--
--   k  no saved card: card_required. A declined one: card_declined, with the
--      bank's code in the hint as Register gives it. A customer with no card
--      is not a card. Nothing is written. A good card: the request is made.
--      Payments off, or cards not required: nobody is asked.
--   w  a message stops at 280 characters.
--   p  approving a late request after the clinic is over: clinic_ended,
--      nobody placed, nobody told; Decline still works. A drop-in is still
--      approved after its class, so Tara can charge a child who played, and
--      the parent is not told "See you then"; before the end they are.
--   r  a request for a class gone by does not keep a parent from removing a
--      child; one Tara can still approve does, until the clinic ends.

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
  MARIA_P constant uuid := 'a0000000-0000-0000-0000-000000000001';
  KEN_P constant uuid := 'a0000000-0000-0000-0000-000000000002';
  c_on uuid; c uuid; c_old uuid; c_jr_old uuid; c_jr uuid; q1 uuid; q2 uuid; kid uuid; kid2 uuid; orange uuid; s uuid; d uuid; d2 uuid; d3 uuid;
  today date; ask text; h text;
begin
  today := (now() at time zone 'America/New_York')::date;
  insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, closes_at, internal_capacity, status)
  values ('Late probe', 'coed', now() + interval '2 hours', now() + interval '3 hours', 60, now() - interval '3 days', now() - interval '2 days', now() - interval '1 hour', 8, 'published') returning id into c;
  insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, closes_at, internal_capacity, status)
  values ('Late probe over', 'coed', now() - interval '3 hours', now() - interval '2 hours', 60, now() - interval '3 days', now() - interval '2 days', now() - interval '6 hours', 8, 'published') returning id into c_old;
  ask := format('select left(message, 3) || length(message) from public.request_late_spot(%L, %L, %L)', c, MARIA_P, repeat('a', 5000));
  update public.app_settings set value = 'true' where key in ('payments_enabled', 'card_required');

  -- ------------------------------------------------------------ k
  update public.accounts set stripe_customer_id = null, card_last4 = null, card_declined_at = null where id = MARIA;
  insert into _probe_result values ('k1_no_card', 'err:card_required', pg_temp.as_user(MARIA, ask));
  update public.accounts set stripe_customer_id = 'cus_late' where id = MARIA;
  insert into _probe_result values ('k2_a_customer_is_not_a_card', 'err:card_required', pg_temp.as_user(MARIA, ask));
  update public.accounts set card_last4 = '4242' where id = MARIA;
  update public.accounts set card_declined_at = now(), card_decline_code = 'insufficient_funds' where id = MARIA;
  insert into _probe_result values ('k3_declined_card', 'err:card_declined', pg_temp.as_user(MARIA, ask));
  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);
  begin
    perform public.request_late_spot(c, MARIA_P, null);
  exception when others then get stacked diagnostics h = pg_exception_hint;
  end;
  perform set_config('request.jwt.claims', '', true);
  insert into _probe_result values ('k4_the_banks_code_rides_along', 'insufficient_funds', coalesce(h, 'none'));
  insert into _probe_result values ('k5_nothing_written', '0', pg_temp.q(format('select count(*) from public.late_requests where clinic_id = %L', c)));
  update public.app_settings set value = 'false' where key = 'card_required';
  insert into _probe_result values ('k6_cards_not_required', 'ok:aaa280', pg_temp.as_user(MARIA, ask));
  delete from public.late_requests where clinic_id = c;
  update public.app_settings set value = 'true' where key = 'card_required';
  update public.app_settings set value = 'false' where key = 'payments_enabled';
  insert into _probe_result values ('k7_payments_off', 'ok:aaa280', pg_temp.as_user(MARIA, ask));
  delete from public.late_requests where clinic_id = c;
  update public.app_settings set value = 'true' where key = 'payments_enabled';
  update public.accounts set card_declined_at = null, card_decline_code = null where id = MARIA;
  insert into _probe_result values ('k8_a_good_card_asks_and_w1_message_stops_at_280', 'ok:aaa280', pg_temp.as_user(MARIA, ask));

  -- ------------------------------------------------------------ p
  insert into public.late_requests (clinic_id, player_id) values (c_old, MARIA_P) returning id into q1;
  insert into public.late_requests (clinic_id, player_id) values (c_old, KEN_P) returning id into q2;
  delete from public.notifications;
  insert into _probe_result values ('p1_approve_after_the_end', 'err:clinic_ended',
    pg_temp.as_user(TARA, format('select status from public.resolve_late_request(%L, true)', q1)));
  insert into _probe_result values ('p2_nobody_placed_or_told_and_still_waiting', '0|0|pending',
    pg_temp.q(format('select (select count(*) from public.registrations where clinic_id = %L) || ''|'' || (select count(*) from public.notifications) || ''|'' || (select status from public.late_requests where id = %L)', c_old, q1)));
  insert into _probe_result values ('p3_decline_still_works', 'ok:declined',
    pg_temp.as_user(TARA, format('select status from public.resolve_late_request(%L, false)', q2)));
  select id into orange from public.junior_programs where name = 'Orange Dot';
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (MARIA, 'junior', 'Ivy', 'Late', current_date - interval '9 years') returning id into kid;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity, member_price_cents, nonmember_price_cents,
      dropin_member_price_cents, dropin_nonmember_price_cents, member_opens_at, public_opens_at, status, published_at)
  values (orange, 'Late', today - 7, today + 14, '16:00', '17:00', 8, 9000, 9000, 2000, 2500, now() - interval '20 days', now() - interval '19 days', 'published', now()) returning id into s;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents) values (s, kid, MARIA, today - 7, 'requested', true, 2000) returning id into d;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents) values (s, kid, MARIA, today + 7, 'requested', true, 2000) returning id into d2;
  delete from public.notifications;
  insert into _probe_result values ('p4_past_dropin_approved', 'ok:approved', pg_temp.as_user(TARA, format('select status from public.admin_decide_dropin(%L, true)', d)));
  insert into _probe_result values ('p5_nobody_told_see_you_then', '0', pg_temp.q('select count(*) from public.notifications'));
  insert into _probe_result values ('p6_and_it_can_be_charged', 'ok:2000', pg_temp.as_user(TARA, format('select public.admin_charge_junior_dropin(%L) ->> ''amount_cents''', d)));
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents) values (s, kid, MARIA, today - 14, 'requested', true, 2000) returning id into d3;
  insert into _probe_result values ('p6b_past_dropin_declined', 'ok:declined', pg_temp.as_user(TARA, format('select status from public.admin_decide_dropin(%L, false)', d3)));
  delete from public.notifications;
  insert into _probe_result values ('p7_coming_dropin_approved', 'ok:approved', pg_temp.as_user(TARA, format('select status from public.admin_decide_dropin(%L, true)', d2)));

  insert into _probe_result values ('p8_and_the_parent_is_told', 'dropin_approved', pg_temp.q(format('select string_agg(type, '','') from public.notifications where account_id = %L', MARIA)));

  -- ------------------------------------------------------------ r
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (MARIA, 'junior', 'Jon', 'Late', current_date - interval '9 years') returning id into kid2;
  insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, closes_at, internal_capacity, status)
  values ('Jr over', 'juniors', now() - interval '3 hours', now() - interval '2 hours', 60, now() - interval '3 days', now() - interval '2 days', now() - interval '6 hours', 8, 'published') returning id into c_jr_old;
  insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, closes_at, internal_capacity, status)
  values ('Jr to come', 'juniors', now() + interval '2 hours', now() + interval '3 hours', 60, now() - interval '3 days', now() - interval '2 days', now() - interval '1 hour', 8, 'published') returning id into c_jr;
  insert into public.late_requests (clinic_id, player_id) values (c_jr_old, kid2), (c_jr, kid2);
  insert into _probe_result values ('r1_a_request_to_come_keeps_the_child', 'err:child_has_upcoming', pg_temp.as_user(MARIA, format('select public.remove_my_child(%L)::text', kid2)));
  delete from public.late_requests where clinic_id = c_jr;
  insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, closes_at, internal_capacity, status)
  values ('Jr on now', 'juniors', now() - interval '10 minutes', now() + interval '50 minutes', 60, now() - interval '3 days', now() - interval '2 days', now() - interval '4 hours', 8, 'published') returning id into c_on;
  insert into public.late_requests (clinic_id, player_id) values (c_on, kid2);
  insert into _probe_result values ('r1b_nor_one_for_a_clinic_on_now', 'err:child_has_upcoming', pg_temp.as_user(MARIA, format('select public.remove_my_child(%L)::text', kid2)));
  delete from public.late_requests where clinic_id = c_on;
  insert into _probe_result values ('r2_a_past_one_does_not', 'ok:', pg_temp.as_user(MARIA, format('select public.remove_my_child(%L)::text', kid2)));
  insert into _probe_result values ('r3_child_archived', 'false', pg_temp.q(format('select is_active::text from public.players where id = %L', kid2)));
end $$;

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
