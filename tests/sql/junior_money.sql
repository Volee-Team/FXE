-- junior_money.sql
--
-- Juniors phase 2, the money (decision 0063, 20261203000002). From John's
-- rule of 2026-11-30, "there's a sign up and she charges the card", and
-- spec 02 for drop-ins ("Bill after class. No-show is billable; canceled
-- drop-ins are not"):
--
--   m1  Nothing charges by itself: a sign-up or an approved drop-in writes
--       no payments row until Tara taps Charge.
--   m2  Her tap writes ONE pending row in the existing ledger, the kind
--       session_fee or dropin_fee, for the price on the sign-up (her
--       override included), on the account that booked, pointing at the
--       sign-up or drop-in and at no registration. stripe-charge sends any
--       pending row, so nothing else is needed to send it.
--   m3  One live fee per sign-up and per drop-in: a second tap is refused
--       and writes nothing; the database refuses a second live row too.
--   m4  A live success marks it paid; a full refund unmarks it; test-mode
--       money does neither. A refund row finds its sign-up by itself, on
--       either path (Tara's admin_refund_payment, a dashboard refund
--       recorded by stripe-webhook with registration_id null).
--   m5  A failed charge can be charged again; Tara's price is fixed once a
--       fee is on its way.
--   m6  A drop-in is charged after class, approved only, no-show included;
--       a canceled or declined one never.
--   m7  Exactly one parent per payments row, and the kind matches it.
--   m8  Canceling a session cancels the fees not yet sent; a deleted
--       account's running sign-up is given back with its unsent fee.
--   m9  The existing money functions still run with junior rows present,
--       and the clinic fees are untouched.
--   m10 Only Tara charges, and only while payments are on.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;

-- A program's ages are junior_ages.sql's (decision 0065). This probe's
-- children have fixed birthdays and would age out of "Ages 6-10" with the
-- calendar, so the ages are cleared inside this rolled-back transaction.
update public.junior_programs set age_guidance = '';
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
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  orange uuid;
  ava uuid; eli uuid; cal uuid;
  mon date; past date;
  s1 uuid; s_past uuid; s_cancel uuid;
  sg uuid; sg_cal uuid; sg_x uuid; dn uuid; dq uuid; dq2 uuid; dc uuid; pay uuid; pay2 uuid; ref uuid;
  n int; v text; before_clinic_fees text;
begin
  mon := current_date + ((8 - extract(isodow from current_date)::int) % 7) + 7;
  past := (now() at time zone 'America/New_York')::date - 7;
  select id into orange from public.junior_programs where name = 'Orange Dot';
  -- One clinic fee already in the ledger, so m9h has something to protect.
  insert into public.payments (registration_id, account_id, kind, amount_cents, status, livemode)
  select r.id, p.account_id, 'clinic_fee', 2300, 'succeeded', true
    from public.registrations r join public.players p on p.id = r.player_id
   order by r.id limit 1;
  select string_agg(id::text || kind || amount_cents || status, ',' order by id) into before_clinic_fees
    from public.payments where registration_id is not null;

  insert into public.waivers (version, kind, title, organizer, body)
  values ('p2-money', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p2-money')
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242'
   where id in (MARIA, ROB);

  perform pg_temp.as_user(MARIA);
  select id into ava from public.add_my_child('Ava', 'Money', date '2016-01-01');
  select id into eli from public.add_my_child('Eli', 'Money', date '2015-01-01');
  perform public.accept_child_waiver(ava, 'p2-money', 'Maria Probe');
  perform public.accept_child_waiver(eli, 'p2-money', 'Maria Probe');
  perform pg_temp.as_user(ROB);
  select id into cal from public.add_my_child('Cal', 'Money', date '2016-02-02');
  perform public.accept_child_waiver(cal, 'p2-money', 'Rob Probe');

  perform pg_temp.as_user(TARA);
  select id into s1 from public.admin_save_junior_session(null, orange, 'Money', mon, mon + 21, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  -- A session whose one class was last week: its drop-ins are over.
  select id into s_past from public.admin_save_junior_session(null, orange, 'Past', past, past, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '20 days', now() - interval '19 days', true);
  select id into s_cancel from public.admin_save_junior_session(null, orange, 'To cancel', mon, mon + 21, '18:00', '19:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  perform public.admin_publish_junior_session(x) from unnest(array[s1, s_past, s_cancel]) x;

  perform pg_temp.as_user(MARIA);
  select x.signup_id into sg from public.junior_sign_up(s1, ava) x;
  select x.dropin_id into dq2 from public.junior_request_dropins(s1, eli, array[mon]) x;
  perform pg_temp.as_user(ROB);
  select x.signup_id into sg_cal from public.junior_sign_up(s1, cal) x;
  select x.signup_id into sg_x from public.junior_sign_up(s_cancel, cal) x;
  -- Last week's drop-ins, as the requests stood (fixtures: a request is
  -- refused after class, which junior_dropins.sql pins).
  perform pg_temp.as_user(null);
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, no_show)
  values (s_past, eli, MARIA, past, 'approved', true, 2000, true) returning id into dn;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s_past, ava, MARIA, past, 'requested', true, 2000) returning id into dq;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s_past, cal, ROB, past, 'canceled', false, 2500) returning id into dc;

  -- ------------------------------------------------------------ m1
  select count(*) into n from public.payments where junior_signup_id is not null or junior_dropin_id is not null;
  insert into _probe_result values ('m1a_nothing_charges_by_itself', '0', n::text);

  -- ------------------------------------------------------------ m10
  perform pg_temp.as_user(TARA);
  update public.app_settings set value = 'false' where key = 'payments_enabled';
  insert into _probe_result values ('m10a_payments_off', 'payments_disabled',
    pg_temp.try(format('select public.admin_charge_junior_signup(%L)', sg)));
  update public.app_settings set value = 'true' where key = 'payments_enabled';
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('m10b_parent_cannot_charge', 'not_authorized',
    pg_temp.try(format('select public.admin_charge_junior_signup(%L)', sg)));
  insert into _probe_result values ('m10c_parent_cannot_charge_drop_in', 'not_authorized',
    pg_temp.try(format('select public.admin_charge_junior_dropin(%L)', dn)));
  select count(*) into n from public.payments where junior_signup_id is not null or junior_dropin_id is not null;
  insert into _probe_result values ('m10d_and_nothing_written', '0', n::text);

  -- ------------------------------------------------------------ m2
  perform pg_temp.as_user(TARA);
  perform pg_temp.try(format('select public.admin_set_signup_price(%L, 14500)', sg));
  perform pg_temp.try(format('select public.admin_charge_junior_signup(%L)', sg));
  select id into pay from public.payments where junior_signup_id = sg order by created_at, id limit 1;
  select p.kind || '/' || p.amount_cents || '/' || p.status || '/' || (p.account_id = MARIA)
         || '/' || (p.junior_signup_id = sg) || '/' || coalesce(p.registration_id::text, 'none')
         || '/' || coalesce(p.junior_dropin_id::text, 'none') || '/' || (p.requested_by = TARA)
    into v from public.payments p where p.id = pay;
  insert into _probe_result values ('m2a_one_pending_session_fee', 'session_fee/14500/pending/true/true/none/none/true', v);

  -- ------------------------------------------------------------ m3
  insert into _probe_result values ('m3a_second_tap', 'already_charged',
    pg_temp.try(format('select public.admin_charge_junior_signup(%L)', sg)));
  select count(*) into n from public.payments where junior_signup_id = sg;
  insert into _probe_result values ('m3b_still_one_row', '1', n::text);
  perform pg_temp.as_user(null);
  insert into _probe_result values ('m3c_database_refuses_a_second_live_fee', 'duplicate key value violates unique constraint "payments_one_live_session_fee"',
    pg_temp.try(format('insert into public.payments (junior_signup_id, account_id, kind, amount_cents) values (%L, %L, ''session_fee'', 100)', sg, MARIA)));
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('m5a_price_fixed_once_on_its_way', 'already_charged',
    pg_temp.try(format('select public.admin_set_signup_price(%L, 100)', sg)));
  select price_cents into n from public.junior_session_signups where id = sg;
  insert into _probe_result values ('m5b_price_unchanged', '14500', n::text);
  select x.fee_state into v from public.admin_junior_session_roster(s1) x where x.signup_id = sg;
  insert into _probe_result values ('m2b_roster_says_processing', 'processing', v);

  -- ------------------------------------------------------------ m4 (as stripe-charge and the webhook write)
  perform pg_temp.as_user(null);
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_probe_jr1', livemode = true where id = pay;
  update public.payments set status = 'succeeded' where id = pay;
  select (paid_at is not null)::text into v from public.junior_session_signups where id = sg;
  insert into _probe_result values ('m4a_success_marks_paid', 'true', v);
  perform pg_temp.as_user(MARIA);
  select b.paid::text into v from public.my_junior_bookings() b where b.id = sg;
  insert into _probe_result values ('m4b_parent_sees_paid', 'true', v);
  perform pg_temp.as_user(TARA);
  select x.fee_state into v from public.admin_junior_session_roster(s1) x where x.signup_id = sg;
  insert into _probe_result values ('m4c_roster_says_paid', 'paid', v);
  insert into _probe_result values ('m4d_paid_not_charged_again', 'already_charged',
    pg_temp.try(format('select public.admin_charge_junior_signup(%L)', sg)));

  select id into ref from public.admin_refund_payment(pay);
  select coalesce(registration_id::text, 'none') || '/' || (junior_signup_id = sg) || '/' || kind || '/' || amount_cents
    into v from public.payments where id = ref;
  insert into _probe_result values ('m4e_refund_finds_its_signup', 'none/true/refund/14500', v);
  perform pg_temp.as_user(null);
  update public.payments set status = 'processing', stripe_refund_id = 're_probe_jr1', livemode = true where id = ref;
  update public.payments set status = 'succeeded' where id = ref;
  select (paid_at is null)::text into v from public.junior_session_signups where id = sg;
  insert into _probe_result values ('m4f_full_refund_unmarks_paid', 'true', v);

  -- Cal's fee succeeds in test mode: not money, not paid.
  perform pg_temp.as_user(TARA);
  select (x->>'payment_id')::uuid into pay2 from public.admin_charge_junior_signup(sg_cal) x;
  perform pg_temp.as_user(null);
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_probe_jr2', livemode = false where id = pay2;
  update public.payments set status = 'succeeded' where id = pay2;
  select (paid_at is null)::text into v from public.junior_session_signups where id = sg_cal;
  insert into _probe_result values ('m4g_test_mode_is_not_paid', 'true', v);
  -- A dashboard refund as stripe-webhook records it: registration_id
  -- copied from the charge (null), the parent found by the database.
  update public.payments set livemode = true where id = pay2;
  insert into public.payments (registration_id, account_id, kind, amount_cents, currency, refunds_payment_id,
                               stripe_refund_id, status, livemode)
  values (null, ROB, 'refund', 500, 'usd', pay2, 're_probe_dash', 'succeeded', true)
  returning id into ref;
  select (junior_signup_id = sg_cal)::text into v from public.payments where id = ref;
  insert into _probe_result values ('m4h_dashboard_refund_finds_its_signup', 'true', v);

  -- ------------------------------------------------------------ m5 a failed charge
  perform pg_temp.as_user(TARA);
  perform pg_temp.try(format('select public.admin_charge_junior_dropin(%L)', dn));
  select id into pay from public.payments where junior_dropin_id = dn order by created_at, id limit 1;
  perform pg_temp.as_user(null);
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_probe_jr3', livemode = true where id = pay;
  update public.payments set status = 'failed', failure_code = 'card_declined', failure_reason = 'Your card was declined.' where id = pay;
  perform pg_temp.as_user(TARA);
  select x.fee_state into v from public.admin_junior_dropins(s_past) x where x.dropin_id = dn;
  insert into _probe_result values ('m5c_failed_shows_failed', 'failed', v);
  perform pg_temp.try(format('select public.admin_charge_junior_dropin(%L)', dn));
  select count(*) || '/' || count(*) filter (where status = 'pending') into v from public.payments where junior_dropin_id = dn;
  insert into _probe_result values ('m5d_failed_charged_again_once', '2/1', v);

  -- ------------------------------------------------------------ m6 drop-ins
  select p.kind || '/' || p.amount_cents || '/' || (p.account_id = MARIA) into v
    from public.payments p where p.junior_dropin_id = dn and p.status = 'pending';
  insert into _probe_result values ('m6a_no_show_still_billed', 'dropin_fee/2000/true', v);
  insert into _probe_result values ('m6b_requested_not_owed', 'not_owed',
    pg_temp.try(format('select public.admin_charge_junior_dropin(%L)', dq)));
  insert into _probe_result values ('m6c_canceled_not_owed', 'not_owed',
    pg_temp.try(format('select public.admin_charge_junior_dropin(%L)', dc)));
  select count(*) into n from public.payments where junior_dropin_id in (dq, dc);
  insert into _probe_result values ('m6d_and_nothing_written', '0', n::text);
  -- dq2 was approved when asked: Orange Dot needs no approval and the date
  -- had space (decision 0070).
  insert into _probe_result values ('m6e_before_class_ends', 'class_not_over',
    pg_temp.try(format('select public.admin_charge_junior_dropin(%L)', dq2)));
  select count(*) into n from public.payments where junior_dropin_id = dq2;
  insert into _probe_result values ('m6f_and_nothing_written', '0', n::text);

  -- ------------------------------------------------------------ m7 the ledger's shape
  perform pg_temp.as_user(null);
  insert into _probe_result values ('m7a_no_parent', 'new row for relation "payments" violates check constraint "payments_one_parent"',
    pg_temp.try(format('insert into public.payments (account_id, kind, amount_cents) values (%L, ''clinic_fee'', 100)', MARIA)));
  insert into _probe_result values ('m7b_two_parents', 'new row for relation "payments" violates check constraint "payments_one_parent"',
    pg_temp.try(format('insert into public.payments (junior_signup_id, junior_dropin_id, account_id, kind, amount_cents, refunds_payment_id) values (%L, %L, %L, ''refund'', 100, %L)', sg, dn, MARIA, pay)));
  insert into _probe_result values ('m7c_kind_matches_parent', 'new row for relation "payments" violates check constraint "payments_junior_kind"',
    pg_temp.try(format('insert into public.payments (junior_dropin_id, account_id, kind, amount_cents) values (%L, %L, ''session_fee'', 100)', dq2, MARIA)));
  insert into _probe_result values ('m7d_clinic_kind_not_on_a_signup', 'new row for relation "payments" violates check constraint "payments_junior_kind"',
    pg_temp.try(format('insert into public.payments (junior_signup_id, account_id, kind, amount_cents) values (%L, %L, ''clinic_fee'', 100)', sg, MARIA)));

  -- ------------------------------------------------------------ m8
  perform pg_temp.as_user(TARA);
  select (x->>'payment_id')::uuid into pay from public.admin_charge_junior_signup(sg_x) x;
  perform public.admin_cancel_junior_session(s_cancel);
  select status::text || '/' || failure_reason into v from public.payments where id = pay;
  insert into _probe_result values ('m8a_unsent_fee_canceled_with_session', 'canceled/session_canceled', v);
  -- Eli in a running session, charged, then Maria deletes her account.
  perform pg_temp.as_user(TARA);
  select x.signup_id into sg_x from public.admin_add_to_session(s1, eli) x;
  select (x->>'payment_id')::uuid into pay from public.admin_charge_junior_signup(sg_x) x;
  perform pg_temp.as_user(MARIA);
  perform public.delete_my_account();
  select s.status || '/' || p.status || '/' || p.failure_reason into v
    from public.junior_session_signups s, public.payments p where s.id = sg_x and p.id = pay;
  insert into _probe_result values ('m8b_deleted_account_gives_back', 'canceled/canceled/account_deleted', v);

  -- ------------------------------------------------------------ m9
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('m9a_money_summary_runs', 'ok', pg_temp.try('select public.admin_money_summary()'));
  insert into _probe_result values ('m9b_money_clinics_runs', 'ok', pg_temp.try('select public.admin_money_clinics()'));
  insert into _probe_result values ('m9c_board_report_runs', 'ok',
    pg_temp.try('select public.admin_board_report(current_date - 60, current_date + 60)'));
  insert into _probe_result values ('m9d_board_report_clinics_runs', 'ok',
    pg_temp.try('select public.admin_board_report_clinics(current_date - 60, current_date + 60)'));
  insert into _probe_result values ('m9e_disputes_runs', 'ok', pg_temp.try('select public.admin_money_disputes()'));
  insert into _probe_result values ('m9f_money_rows_runs', 'ok', pg_temp.try('select public.money_rows(null)'));
  insert into _probe_result values ('m9g_ledger_view_runs', 'ok', pg_temp.try('select count(*) from public.payments_ledger'));
  select string_agg(id::text || kind || amount_cents || status, ',' order by id) into v
    from public.payments where registration_id is not null;
  insert into _probe_result values ('m9h_clinic_fees_untouched', coalesce(before_clinic_fees, 'none'), coalesce(v, ''));
end $$;

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
