-- junior_one_class_one_fee.sql (20261228000006)
--
-- The rule: one child in one class owes one fee. In a session with a single
-- class, a yes to the sign-up covers the child's drop-in for it, also while
-- the class is on. In a longer session a drop-in already begun is still owed
-- (question 178's default). Money already taken is never hidden.
--
--   o1  a waiting child added at the gate, then approved: one thing owed
--   o2  the same by Tara's Add
--   o3  the drop-in was paid already: it stays
--   o5  the drop-in was charged by card already: it stays
--   o6  with the drop-in paid or charged, charging the sign-up is refused
--   o7  otherwise the sign-up can be charged, also in a longer session with a
--       drop-in already paid
--   o8  her Add on a child who is waiting covers it too
--   o9  the pro's walk-in no longer hangs on the canceled drop-in
--   o10 with no saved card, neither fee can be queued; with one, both can
--   o11 the drop-in's card is declined after her yes: whichever she charges
--       next, the other is refused, in both orders
--   o12 after a full refund of one, the other can be charged
--   o13 in a longer session both are still owed
--   o4  a two-class session: today's drop-in stays, next week's goes
begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create function pg_temp.as_user(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, true);
$f$;
create function pg_temp.charge(g uuid, dropin boolean default false) returns text language plpgsql as $f$
begin
  if dropin then perform public.admin_charge_junior_dropin(g); else perform public.admin_charge_junior_signup(g); end if;
  return 'ok';
exception when others then return sqlerrm;
end $f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  orange uuid; today date; dob date; s_one uuid; s_two uuid; s_past uuid;
  kid uuid[]; k uuid; g uuid; v text;
begin
  today := (now() at time zone 'America/New_York')::date;
  dob := (today - interval '10 years 1 month')::date;
  select id into orange from public.junior_programs where name = 'Orange Dot';
  insert into public.waivers (version, kind, title, organizer, body)
  values ('one-class', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'one-class')
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_one', card_last4 = '4242' where id = MARIA;

  perform pg_temp.as_user(MARIA);
  for i in 1..6 loop
    select id into k from public.add_my_child('Kid' || chr(64 + i), 'Oneclass', dob);
    perform public.accept_child_waiver(k, 'one-class', 'Maria Probe');
    kid := kid || k;
  end loop;

  perform pg_temp.as_user(TARA);
  select id into s_one from public.admin_save_junior_session(null, orange, 'OneClass', today, today, '00:00', '23:59',
      8, 3500, 4000, 3500, 4000, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_two from public.admin_save_junior_session(null, orange, 'TwoClass', today, today + 7, '00:00', '23:59',
      8, 7000, 8000, 3500, 4000, now() - interval '2 days', now() - interval '1 day', true);
  perform public.admin_publish_junior_session(s) from unnest(array[s_one, s_two]) s;

  -- Waiting for Tara since before the class: data, as a started class sends
  -- no request here.
  perform pg_temp.as_user(null);
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  select s, c, MARIA, 'requested', 'parent', true, 3500
    from (values (s_one, kid[1]), (s_one, kid[3]), (s_one, kid[6]), (s_two, kid[4])) x(s, c);

  perform pg_temp.as_user(CASEY);
  perform public.pro_add_walkin(s_one, today, c) from unnest(kid[1:3] || kid[5:6]) c;
  perform public.pro_add_walkin(s_two, today, kid[4]);

  perform pg_temp.as_user(null);
  -- Kid D's too, in the longer session: there it is a class of its own.
  update public.junior_dropins set paid_at = now() where player_id in (kid[3], kid[4]);
  insert into public.payments (junior_dropin_id, account_id, kind, amount_cents, status)
  select d.id, MARIA, 'dropin_fee', 3500, 'succeeded' from public.junior_dropins d where d.player_id = kid[5];
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s_two, kid[4], MARIA, today + 7, 'approved', true, 3500);

  perform pg_temp.as_user(TARA);
  perform public.admin_add_to_session(s_one, kid[6]);   -- waiting: the other way to say yes
  for g in select id from public.junior_session_signups where status = 'requested' and session_id in (s_one, s_two) loop
    perform public.admin_decide_signup(g, true);
  end loop;
  perform public.admin_add_to_session(s_one, kid[2]);
  perform public.admin_add_to_session(s_one, kid[5]);

  for i in 1..6 loop
    select (select string_agg(x.status, ',') from public.junior_session_signups x where x.player_id = kid[i]) || '|' ||
           (select string_agg(d.status, ',' order by d.class_date) from public.junior_dropins d where d.player_id = kid[i]) into v;
    insert into _probe_result values
      ((array['o1_gate_then_yes_owes_once', 'o2_taras_add_owes_once', 'o3_paid_dropin_is_not_hidden', 'o4_longer_session_unchanged', 'o5_charged_dropin_is_not_hidden', 'o8_add_on_a_waiting_child'])[i],
       (array['in|canceled', 'in|canceled', 'in|approved', 'in|approved,canceled', 'in|approved', 'in|canceled'])[i], v);
  end loop;

  insert into public.app_settings (key, value) values ('payments_enabled', 'true')
  on conflict (key) do update set value = 'true';
  select string_agg(pg_temp.charge(x.id), ',' order by array_position(kid, x.player_id)) into v
    from public.junior_session_signups x where x.player_id in (kid[3], kid[5]);
  insert into _probe_result values ('o6_paid_once_is_never_charged_again', 'already_charged,already_charged', v);
  select string_agg(pg_temp.charge(x.id), ',') into v
    from public.junior_session_signups x where x.player_id in (kid[1], kid[4]);
  insert into _probe_result values ('o7_everything_else_can_be_charged', 'ok,ok', v);
  select string_agg((w.dropin_id is null)::text, ',' order by array_position(kid, w.player_id)) into v
    from public.junior_walkins w where w.player_id in (kid[1], kid[3]);
  insert into _probe_result values ('o9_walkin_lets_go_of_a_canceled_dropin', 'true,false', v);

  -- Last week's class, as the drop-in stood (a request is refused after class).
  select id into s_past from public.admin_save_junior_session(null, orange, 'PastClass', today - 7, today - 7, '10:00', '11:00',
      8, 3500, 4000, 3500, 4000, now() - interval '20 days', now() - interval '19 days', true);
  perform public.admin_publish_junior_session(s_past);
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s_past, kid[1], MARIA, today - 7, 'approved', true, 3500) returning id into k;
  select x.id into g from public.junior_session_signups x where x.player_id = kid[2];
  -- Somebody else's card is no help: only the family's own counts.
  update public.accounts set stripe_customer_id = 'cus_probe_other', card_last4 = '1111'
   where id = '44444444-4444-4444-4444-444444444444';
  update public.accounts set card_last4 = null where id = MARIA;
  v := pg_temp.charge(g) || ',' || pg_temp.charge(k, true);
  update public.accounts set card_last4 = '4242', stripe_customer_id = null where id = MARIA;
  v := v || ',' || pg_temp.charge(g) || ',' || pg_temp.charge(k, true);
  update public.accounts set stripe_customer_id = 'cus_probe_one' where id = MARIA;
  v := v || ',' || pg_temp.charge(g) || ',' || pg_temp.charge(k, true);
  insert into _probe_result values ('o10_no_card_no_queued_fee',
    'no_card_on_file,no_card_on_file,no_card_on_file,no_card_on_file,ok,ok', v);

  -- The state a declined card leaves after her yes: an In sign-up and an
  -- approved drop-in for one class, neither paid. Kid A and Kid C, on another
  -- finished day.
  select id into s_past from public.admin_save_junior_session(null, orange, 'Declined', today - 14, today - 14, '10:00', '11:00',
      8, 3500, 4000, 3500, 4000, now() - interval '30 days', now() - interval '29 days', true);
  perform public.admin_publish_junior_session(s_past);
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  select s_past, c, MARIA, 'in', 'parent', true, 3500 from unnest(array[kid[1], kid[3]]) c;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  select s_past, c, MARIA, today - 14, 'approved', true, 3500 from unnest(array[kid[1], kid[3]]) c;
  insert into public.payments (junior_dropin_id, account_id, kind, amount_cents, status, failure_reason)
  select d.id, MARIA, 'dropin_fee', 3500, 'failed', 'card_declined' from public.junior_dropins d where d.session_id = s_past;
  select pg_temp.charge(x.id) into v from public.junior_session_signups x where x.session_id = s_past and x.player_id = kid[1];
  v := v || ',' || (select pg_temp.charge(d.id, true) from public.junior_dropins d where d.session_id = s_past and d.player_id = kid[1]);
  v := v || ',' || (select pg_temp.charge(d.id, true) from public.junior_dropins d where d.session_id = s_past and d.player_id = kid[3]);
  v := v || ',' || (select pg_temp.charge(x.id) from public.junior_session_signups x where x.session_id = s_past and x.player_id = kid[3]);
  insert into _probe_result values ('o11_declined_then_only_one_is_taken', 'ok,already_charged,ok,already_charged', v);

  -- Kid A's sign-up fee goes through and is refunded in full.
  update public.payments p set status = 'succeeded' from public.junior_session_signups x
   where x.id = p.junior_signup_id and x.session_id = s_past and x.player_id = kid[1];
  insert into public.payments (junior_signup_id, account_id, kind, amount_cents, status, refunds_payment_id)
  select p.junior_signup_id, MARIA, 'refund', 3500, 'processing', p.id from public.payments p
    join public.junior_session_signups x on x.id = p.junior_signup_id
   where x.session_id = s_past and x.player_id = kid[1] and p.kind = 'session_fee';
  -- As Stripe answers: processing, then succeeded, which is what clears Paid.
  update public.payments set status = 'succeeded' where kind = 'refund' and status = 'processing' and account_id = MARIA;
  select pg_temp.charge(d.id, true) into v from public.junior_dropins d where d.session_id = s_past and d.player_id = kid[1];
  insert into _probe_result values ('o12_refunded_in_full_frees_the_other', 'ok', v);

  select id into s_past from public.admin_save_junior_session(null, orange, 'LongerPast', today - 21, today - 14, '10:00', '11:00',
      8, 7000, 8000, 3500, 4000, now() - interval '30 days', now() - interval '29 days', true);
  perform public.admin_publish_junior_session(s_past);
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s_past, kid[1], MARIA, 'in', 'parent', true, 7000) returning id into g;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s_past, kid[1], MARIA, today - 21, 'approved', true, 3500) returning id into k;
  insert into _probe_result values ('o13_longer_session_owes_both', 'ok,ok', pg_temp.charge(g) || ',' || pg_temp.charge(k, true));
end $$;

select check_name, expected, actual, case when actual = expected then 'PASS' else 'FAIL' end as result
from _probe_result order by check_name;
rollback;
