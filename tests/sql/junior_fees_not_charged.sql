-- junior_fees_not_charged.sql (20261228000008)
--
-- The rule: Tara is told of a junior fee once she could charge it and the class
-- is over, and never again once she has.
--
--   n1 a day with two drop-ins and a sign-up still to charge is one row: 3 children, all three prices
--   n2 a longer session's sign-up counts from its first class, under that day; next week's drop-in does not
--   n3 a class that has not ended is not there
--   n4 not there: canceled, asked and declined drop-ins, a fee of zero, a family with no card
--   n5 charging one takes it off; charging the rest takes the row off
--   n6 declined is on the other list, Resolved ends it; neither is here
--   n7 a session she canceled keeps the drop-in already played, and only that
--   n8 nothing while payments are off
--   n9 a parent, a pro and nobody are refused
--   n10 one class booked twice: the first fee charged, the second is not owed
--   n11 "over" is the minute the class ends, New York time
begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create function pg_temp.as_user(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, true);
$f$;
create function pg_temp.owed() returns text language plpgsql as $f$
declare v text;
begin
  select string_agg(x.name || ' ' || (x.class_date - (now() at time zone 'America/New_York')::date) || ': ' || x.children || '/' || x.amount_cents, ', ' order by x.name, x.class_date)
    into v from public.admin_junior_fees_not_charged() x where x.name like 'Nc%';
  return coalesce(v, 'nothing');
exception when others then return sqlerrm;
end $f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  orange uuid; today date; dob date; camp uuid; long uuid; later uuid; gone uuid;
  kid uuid[]; k uuid; kens uuid; d1 uuid; d2 uuid; sg uuid; v text; edge timestamptz;
begin
  today := (now() at time zone 'America/New_York')::date;
  dob := (today - interval '10 years 1 month')::date;
  select id into orange from public.junior_programs where name = 'Orange Dot';
  insert into public.app_settings (key, value) values ('payments_enabled', 'true') on conflict (key) do update set value = 'true';
  update public.accounts set stripe_customer_id = 'cus_nc', card_last4 = '4242' where id = MARIA;
  update public.accounts set stripe_customer_id = null, card_last4 = null where id = KEN;
  perform pg_temp.as_user(MARIA);
  for i in 1..7 loop
    select id into k from public.add_my_child('Nc' || chr(64 + i), 'Probe', dob);
    kid := kid || k;
  end loop;
  perform pg_temp.as_user(KEN);
  select id into kens from public.add_my_child('Nck', 'Probe', dob);

  perform pg_temp.as_user(TARA);
  select id into camp  from public.admin_save_junior_session(null, orange, 'NcCamp',  today - 1, today - 1, '10:00', '11:00', 8, 4000, 4500, 3500, 4000, now() - interval '9 days', now() - interval '8 days', true);
  select id into long  from public.admin_save_junior_session(null, orange, 'NcLong',  today - 7, today + 7, '00:00', '00:01', 8, 9000, 9500, 3500, 4000, now() - interval '9 days', now() - interval '8 days', true);
  select id into later from public.admin_save_junior_session(null, orange, 'NcLater', today + 1, today + 1, '10:00', '11:00', 8, 4000, 4500, 3500, 4000, now() - interval '9 days', now() - interval '8 days', true);
  select id into gone  from public.admin_save_junior_session(null, orange, 'NcGone',  today - 7, today + 7, '10:00', '11:00', 8, 9000, 9500, 3500, 4000, now() - interval '9 days', now() - interval '8 days', true);
  perform public.admin_publish_junior_session(s) from unnest(array[camp, long, later, gone]) s;
  perform pg_temp.as_user(null);

  -- Bookings as they stand after the day (a class already over takes none).
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  select s, c, MARIA, 'in', 'parent', true, p
    from (values (camp, kid[3], 4000), (long, kid[1], 9000), (later, kid[1], 4000), (gone, kid[1], 9000)) x(s, c, p);
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (camp, kid[1], MARIA, today - 1, 'approved', true, 3500), (camp, kid[2], MARIA, today - 1, 'approved', true, 3600),
         (camp, kid[4], MARIA, today - 1, 'canceled', true, 3500), (camp, kid[5], MARIA, today - 1, 'requested', true, 3500),
         (camp, kid[6], MARIA, today - 1, 'declined', true, 3500), (camp, kid[7], MARIA, today - 1, 'approved', true, 0),
         (camp, kens,   KEN,   today - 1, 'approved', false, 4000),
         (long, kid[2], MARIA, today + 7, 'approved', true, 3500), (later, kid[2], MARIA, today + 1, 'approved', true, 3500),
         (gone, kid[2], MARIA, today - 7, 'approved', true, 3500);
  select id into d1 from public.junior_dropins where session_id = camp and player_id = kid[1];
  select id into d2 from public.junior_dropins where session_id = camp and player_id = kid[2];
  select id into sg from public.junior_session_signups where session_id = camp;

  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('n1_to_n4_what_is_owed_and_only_that',
    'NcCamp -1: 3/11100, NcGone -7: 2/12500, NcLong -7: 1/9000', pg_temp.owed());
  perform public.admin_cancel_junior_session(gone);
  insert into _probe_result values ('n7_a_canceled_session_keeps_only_the_class_played',
    'NcCamp -1: 3/11100, NcGone -7: 1/3500, NcLong -7: 1/9000', pg_temp.owed());

  perform public.admin_charge_junior_dropin(d1);
  insert into _probe_result values ('n5_charging_one_takes_it_off',
    'NcCamp -1: 2/7600, NcGone -7: 1/3500, NcLong -7: 1/9000', pg_temp.owed());
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (camp, kid[1], MARIA, 'in', 'parent', true, 4000);
  insert into _probe_result values ('n10_one_class_one_fee',
    'NcCamp -1: 2/7600, NcGone -7: 1/3500, NcLong -7: 1/9000', pg_temp.owed());
  perform public.admin_charge_junior_signup(sg);
  perform public.admin_charge_junior_dropin(d2);
  update public.payments set status = 'failed', failure_code = 'card_declined' where junior_dropin_id = d2;
  insert into _probe_result values ('n6_declined_is_not_here', 'NcGone -7: 1/3500, NcLong -7: 1/9000', pg_temp.owed());
  update public.payments set resolved_at = now() where junior_dropin_id = d2;
  insert into _probe_result values ('n6_resolved_is_not_here', 'NcGone -7: 1/3500, NcLong -7: 1/9000', pg_temp.owed());

  foreach edge in array array[now() - interval '1 minute', now() + interval '1 minute'] loop
    select id into camp from public.admin_save_junior_session(null, orange, case when edge < now() then 'NdOver' else 'NdSoon' end,
      (edge at time zone 'America/New_York')::date, (edge at time zone 'America/New_York')::date, '00:00', (edge at time zone 'America/New_York')::time,
      8, 4000, 4500, 3500, 4000, now() - interval '9 days', now() - interval '8 days', true);
    insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
    values (camp, kid[1], MARIA, (edge at time zone 'America/New_York')::date, 'approved', true, 3500);
  end loop;
  insert into _probe_result values ('n11_over_is_the_minute_it_ends', 'NdOver',
    (select string_agg(x.name, ',') from public.admin_junior_fees_not_charged() x where x.name like 'Nd%'));

  update public.app_settings set value = 'false' where key = 'payments_enabled';
  insert into _probe_result values ('n8_nothing_while_payments_are_off', 'nothing', pg_temp.owed());
  update public.app_settings set value = 'true' where key = 'payments_enabled';
  perform pg_temp.as_user(MARIA); v := pg_temp.owed();
  perform pg_temp.as_user(CASEY); v := v || ',' || pg_temp.owed();
  perform pg_temp.as_user(null);  v := v || ',' || pg_temp.owed();
  insert into _probe_result values ('n9_only_tara', 'not_authorized,not_authorized,not_authorized', v);
end $$;
select check_name, expected, actual, case when expected is not distinct from actual then 'PASS' else 'FAIL' end as verdict
  from _probe_result order by check_name;
rollback;
