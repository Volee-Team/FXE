-- refund_then_charge_again.sql
--
-- A fee refunded in full, then a new price, can be charged once more
-- (20261223000001). Written from decision 0018 section 1 ("refund, then
-- change it, then charge") and the audit's B4: Tara charges a child $145,
-- meant $245, refunds, sets $245, and must be able to collect $245.
--
--   a  adult: charged $22, refunded, price set to $28, charged $28 once.
--   b  a refund alone still owes nothing (the 2026-10-04 rule); so does
--      setting the price that was refunded.
--   c  no new price and no charge while the refund is only on its way, or
--      only part of the money went back.
--   d  never twice: a second tap, a second live row written directly, a late
--      repeat of the first fee's or the refund's event, a lost dispute.
--   e  the refund fails after Stripe had said it was done: the first fee is
--      paid again and stands for the booking, a new fee not yet sent is
--      canceled, one that may have been sent is held, Charge is refused.
--   p  refunding the first fee again leaves Paid on when the second is paid.
--   j  the same for a juniors sign-up and a drop-in.
--   m  every row still counts in the money: 2200 - 2200 + 2800.
--   x  who may: the helpers have no caller; a player cannot set a price.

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
  MARIA_P constant uuid := 'a0000000-0000-0000-0000-000000000001';
  ROB_P   constant uuid := 'a0000000-0000-0000-0000-000000000003';
  KEN_P   constant uuid := 'a0000000-0000-0000-0000-000000000002';
  LENA_P  constant uuid := 'a0000000-0000-0000-0000-000000000007';
  DANA_P  constant uuid := 'a0000000-0000-0000-0000-000000000004';
  PRIYA_P constant uuid := 'a0000000-0000-0000-0000-000000000005';
  c uuid; r uuid; r2 uuid; r3 uuid; r4 uuid; r5 uuid; r6 uuid; f1 uuid; f2 uuid; rf uuid; f3 uuid; f4 uuid; rf4 uuid;
  orange uuid; s uuid; kid uuid; kid2 uuid; sg uuid; sg2 uuid; dn uuid; jf uuid; jr uuid; past date;
  before bigint;
begin
  update public.app_settings set value = 'true' where key = 'payments_enabled';
  insert into public.app_settings (key, value) values ('payments_enabled_at', (now() - interval '30 days')::text)
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242';

  insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at,
                              internal_capacity, status)
  values ('Probe refund', 'coed', now() - interval '26 hours', now() - interval '25 hours', 60,
          now() - interval '9 days', now() - interval '8 days', 8, 'published') returning id into c;
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
  values (c, MARIA_P, 'in', 'admin', 2200, true, 60) returning id into r;
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
  values (c, ROB_P, 'in', 'admin', 2200, false, 60) returning id into r2;
  -- No-shows: their fee never sets Paid, so only the live-fee rule guards them.
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes, no_show)
  values (c, DANA_P, 'in', 'admin', 2200, true, 60, true) returning id into r5;
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
  values (c, PRIYA_P, 'in', 'admin', 2200, false, 60) returning id into r6;
  update public.registrations set no_show = true where id = r2;
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
  values (c, KEN_P, 'in', 'admin', 2200, true, 60) returning id into r3;
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
  values (c, LENA_P, 'in', 'admin', 2200, true, 60) returning id into r4;
  before := pg_temp.q('select coalesce(sum(case when kind = ''refund'' then -amount_cents else amount_cents end), 0) from public.payments where status = ''succeeded''')::bigint;

  -- ---------------------------------------------------------------- a, c, d
  perform pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r));
  select id into f1 from public.payments where registration_id = r;
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_rca_1', livemode = true where id = f1;
  update public.payments set status = 'succeeded' where id = f1;
  insert into _probe_result values ('a1_paid_price_is_fixed', 'err:already_paid',
    pg_temp.as_user(TARA, format('select id from public.admin_set_registration_price(%L, 2800)', r)));
  perform pg_temp.as_user(TARA, format('select id from public.admin_refund_payment(%L)', f1));
  select id into rf from public.payments where refunds_payment_id = f1;
  update public.payments set status = 'processing', stripe_refund_id = 're_rca_1', livemode = true where id = rf;
  insert into _probe_result values ('c1_refund_on_its_way_no_charge', 'err:already_charged',
    pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r)));
  update public.payments set status = 'succeeded' where id = rf;
  insert into _probe_result values ('b1_refund_alone_owes_nothing', 'err:not_owed',
    pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r)));
  perform pg_temp.as_user(TARA, format('select id from public.admin_set_registration_price(%L, 2200)', r));
  insert into _probe_result values ('b2_same_price_owes_nothing', 'err:not_owed',
    pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r)));
  perform pg_temp.as_user(TARA, format('select id from public.admin_set_registration_price(%L, 2800)', r));
  insert into _probe_result values ('a2_new_price_is_owed', 'ok:not_charged/2800',
    pg_temp.as_user(TARA, format('select state || ''/'' || amount_cents from public.admin_fees_due(%L) where registration_id = %L', c, r)));
  insert into _probe_result values ('a3_new_price_is_charged', 'ok:2800',
    pg_temp.as_user(TARA, format('select public.admin_charge_player(%L) ->> ''amount_cents''', r)));
  insert into _probe_result values ('d1_second_tap', 'err:already_charged',
    pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r)));
  insert into _probe_result values ('d2_second_live_row_refused_by_the_database', 'err:duplicate key value violates unique constraint "payments_one_live_charge"',
    pg_temp.q(format('insert into public.payments (registration_id, account_id, kind, amount_cents) values (%L, %L, ''clinic_fee'', 2800) returning ''written''', r, MARIA)));
  select id into f2 from public.payments where registration_id = r and kind <> 'refund' and id <> f1;
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_rca_2', livemode = true, first_attempted_at = now() where id = f2;
  -- The first fee's and the refund's events delivered again, late.
  update public.payments set status = 'succeeded', stripe_payment_intent_id = 'pi_rca_1', failure_code = null, failure_reason = null where id = f1;
  update public.payments set status = 'succeeded', stripe_refund_id = 're_rca_1' where id = rf;
  insert into _probe_result values ('d3_late_repeat_changes_nothing', 'processing|2',
    pg_temp.q(format('select (select status::text from public.payments where id = %L) || ''|'' || count(*) from public.payments where registration_id = %L and kind <> ''refund''', f2, r)));
  update public.payments set status = 'succeeded' where id = f2;
  insert into _probe_result values ('a4_paid_again', 'true', pg_temp.q(format('select paid::text from public.registrations where id = %L', r)));
  insert into _probe_result values ('d4_paid_is_not_charged_a_third_time', 'err:already_charged',
    pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r)));
  insert into _probe_result values ('m1_every_row_counts', '2800',
    (pg_temp.q('select coalesce(sum(case when kind = ''refund'' then -amount_cents else amount_cents end), 0) from public.payments where status = ''succeeded''')::bigint - before)::text);

  -- ---------------------------------------------------------------- p
  -- The refund of the first fee fails, she refunds it again and it clears:
  -- the second fee still pays for the clinic.
  update public.payments set status = 'failed' where id = rf;
  perform pg_temp.as_user(TARA, format('select id from public.admin_refund_payment(%L)', f1));
  update public.payments set status = 'processing', stripe_refund_id = 're_rca_1b', livemode = true where refunds_payment_id = f1 and status = 'pending';
  update public.payments set status = 'succeeded' where stripe_refund_id = 're_rca_1b';
  insert into _probe_result values ('p1_still_paid_by_the_second_fee', 'true', pg_temp.q(format('select paid::text from public.registrations where id = %L', r)));
  perform pg_temp.as_user(TARA, format('select id from public.admin_refund_payment(%L)', f2));
  update public.payments set status = 'processing', stripe_refund_id = 're_rca_2', livemode = true where refunds_payment_id = f2;
  update public.payments set status = 'succeeded' where stripe_refund_id = 're_rca_2';
  insert into _probe_result values ('p2_not_once_both_are_refunded', 'false', pg_temp.q(format('select paid::text from public.registrations where id = %L', r)));

  -- ---------------------------------------------------------------- d5, d6 a dispute, no refund
  perform pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r5));
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_rca_6', livemode = true where registration_id = r5;
  update public.payments set status = 'succeeded' where registration_id = r5;
  insert into _probe_result values ('a1b_a_charged_no_show_price_is_fixed', 'err:charged_refund_first',
    pg_temp.as_user(TARA, format('select id from public.admin_set_registration_price(%L, 3000)', r5)));
  update public.payments set stripe_dispute_id = 'dp_rca', dispute_status = 'lost', dispute_amount_cents = 2200,
         dispute_withdrawn_cents = 2200, disputed_at = now(), dispute_event_at = now() where registration_id = r5;
  insert into _probe_result values ('d5_a_dispute_does_not_free_the_price', 'err:charged_refund_first',
    pg_temp.as_user(TARA, format('select id from public.admin_set_registration_price(%L, 3000)', r5)));
  insert into _probe_result values ('d6_nor_allow_a_charge', 'err:already_charged',
    pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r5)));

  -- ---------------------------------------------------------------- c2 part refund
  perform pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r2));
  select id into f3 from public.payments where registration_id = r2;
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_rca_3', livemode = true where id = f3;
  update public.payments set status = 'succeeded' where id = f3;
  insert into public.payments (registration_id, account_id, kind, amount_cents, refunds_payment_id, stripe_refund_id, status, livemode)
  values (r2, ROB, 'refund', 1000, f3, 're_rca_part', 'succeeded', true);
  insert into _probe_result values ('c2_part_refund_price_fixed', 'err:charged_refund_first',
    pg_temp.as_user(TARA, format('select id from public.admin_set_registration_price(%L, 2800)', r2)));
  insert into _probe_result values ('c3_part_refund_no_second_charge', 'err:already_charged',
    pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r2)));

  -- ---------------------------------------------------------------- e the refund comes undone
  perform pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r3));
  select id into f4 from public.payments where registration_id = r3;
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_rca_4', livemode = true where id = f4;
  update public.payments set status = 'succeeded' where id = f4;
  perform pg_temp.as_user(TARA, format('select id from public.admin_refund_payment(%L)', f4));
  select id into rf4 from public.payments where refunds_payment_id = f4;
  update public.payments set status = 'processing', stripe_refund_id = 're_rca_4', livemode = true where id = rf4;
  update public.payments set status = 'succeeded' where id = rf4;
  perform pg_temp.as_user(TARA, format('select id from public.admin_set_registration_price(%L, 2800)', r3));
  perform pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r3));
  update public.payments set status = 'failed', failure_reason = 'expired_or_canceled_card' where id = rf4;
  insert into _probe_result values ('e1_unsent_new_fee_is_canceled', 'canceled/refund_failed',
    pg_temp.q(format('select status || ''/'' || failure_reason from public.payments where registration_id = %L and kind <> ''refund'' and id <> %L', r3, f4)));
  insert into _probe_result values ('e2_first_fee_stands_again', 'err:already_charged',
    pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r3)));
  insert into _probe_result values ('e2b_and_is_no_longer_replaced', 'true',
    pg_temp.q(format('select (replaced_at is null)::text from public.payments where id = %L', f4)));
  insert into _probe_result values ('e3_she_can_refund_it_again', 'ok:2200',
    pg_temp.as_user(TARA, format('select amount_cents from public.admin_refund_payment(%L)', f4)));

  -- The new fee was tried and the line dropped: it may have been taken.
  perform pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r6));
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_rca_7', livemode = true where registration_id = r6;
  update public.payments set status = 'succeeded' where registration_id = r6;
  perform pg_temp.as_user(TARA, format('select id from public.admin_refund_payment((select id from public.payments where registration_id = %L))', r6));
  update public.payments set status = 'processing', stripe_refund_id = 're_rca_7', livemode = true where registration_id = r6 and kind = 'refund';
  update public.payments set status = 'succeeded' where stripe_refund_id = 're_rca_7';
  perform pg_temp.as_user(TARA, format('select id from public.admin_set_registration_price(%L, 2800)', r6));
  perform pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r6));
  update public.payments set first_attempted_at = now() where registration_id = r6 and status = 'pending';
  update public.payments set status = 'failed' where stripe_refund_id = 're_rca_7';
  insert into _probe_result values ('e4_one_that_may_have_been_sent_is_held', 'processing/retry_window_passed',
    pg_temp.q(format('select status || ''/'' || failure_reason from public.payments where registration_id = %L and amount_cents = 2800', r6)));

  -- Declined, then charged, refunded and repriced: the old decline is not
  -- shown against the new price.
  perform pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r4));
  update public.payments set status = 'processing', livemode = true where registration_id = r4;
  update public.payments set status = 'failed', failure_code = 'card_declined' where registration_id = r4;
  perform pg_temp.as_user(TARA, format('select public.admin_charge_player(%L)', r4));
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_rca_5', livemode = true where registration_id = r4 and status = 'pending';
  update public.payments set status = 'succeeded' where registration_id = r4 and status = 'processing';
  insert into public.payments (registration_id, account_id, kind, amount_cents, refunds_payment_id, stripe_refund_id, status, livemode)
  select r4, account_id, 'refund', 2200, id, 're_rca_5', 'processing', true from public.payments where registration_id = r4 and status = 'succeeded';
  update public.payments set status = 'succeeded' where stripe_refund_id = 're_rca_5';
  perform pg_temp.as_user(TARA, format('select id from public.admin_set_registration_price(%L, 1500)', r4));
  insert into _probe_result values ('a5_old_decline_is_not_the_new_price', 'ok:not_charged/1500',
    pg_temp.as_user(TARA, format('select state || ''/'' || amount_cents from public.admin_fees_due(%L) where registration_id = %L', c, r4)));

  -- ---------------------------------------------------------------- j juniors
  past := (now() at time zone 'America/New_York')::date - 7;
  select id into orange from public.junior_programs where name = 'Orange Dot';
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (orange, 'Refund', past, past + 21, '16:00', '17:00', 8, 14500, 18000, 2000, 2500,
          now() - interval '20 days', now() - interval '19 days', 'published', now() - interval '20 days') returning id into s;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth)
  values (ROB, 'junior', 'Cal', 'Refund', current_date - interval '9 years') returning id into kid;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s, kid, ROB, 'in', 'parent', false, 14500) returning id into sg;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at)
  values (s, kid, ROB, past, 'approved', false, 2000, now()) returning id into dn;

  perform pg_temp.as_user(TARA, format('select public.admin_charge_junior_signup(%L)', sg));
  select id into jf from public.payments where junior_signup_id = sg;
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_rca_j1', livemode = true where id = jf;
  update public.payments set status = 'succeeded' where id = jf;
  insert into _probe_result values ('j1_charged_price_is_fixed', 'err:already_charged',
    pg_temp.as_user(TARA, format('select price_cents from public.admin_set_signup_price(%L, 24500)', sg)));
  perform pg_temp.as_user(TARA, format('select id from public.admin_refund_payment(%L)', jf));
  select id into jr from public.payments where refunds_payment_id = jf;
  update public.payments set status = 'processing', stripe_refund_id = 're_rca_j1', livemode = true where id = jr;
  insert into _probe_result values ('j2_refund_on_its_way_price_fixed', 'err:already_charged',
    pg_temp.as_user(TARA, format('select price_cents from public.admin_set_signup_price(%L, 24500)', sg)));
  update public.payments set status = 'succeeded' where id = jr;
  insert into _probe_result values ('j3_refunded', 'ok:refunded',
    pg_temp.as_user(TARA, format('select fee_state from public.admin_junior_session_roster(%L)', s)));
  insert into _probe_result values ('j4_same_price_not_charged_again', 'err:already_charged',
    pg_temp.as_user(TARA, format('select public.admin_charge_junior_signup(%L)', sg)));
  perform pg_temp.as_user(TARA, format('select price_cents from public.admin_set_signup_price(%L, 24500)', sg));
  insert into _probe_result values ('j5_new_price_can_be_charged', 'ok:not_charged',
    pg_temp.as_user(TARA, format('select fee_state from public.admin_junior_session_roster(%L)', s)));
  insert into _probe_result values ('j6_charged_245', 'ok:24500',
    pg_temp.as_user(TARA, format('select public.admin_charge_junior_signup(%L) ->> ''amount_cents''', sg)));
  insert into _probe_result values ('j7_second_tap', 'err:already_charged',
    pg_temp.as_user(TARA, format('select public.admin_charge_junior_signup(%L)', sg)));
  insert into _probe_result values ('j8_second_live_row_refused_by_the_database', 'err:duplicate key value violates unique constraint "payments_one_live_session_fee"',
    pg_temp.q(format('insert into public.payments (junior_signup_id, account_id, kind, amount_cents) values (%L, %L, ''session_fee'', 100) returning ''written''', sg, ROB)));

  perform pg_temp.as_user(TARA, format('select public.admin_charge_junior_dropin(%L)', dn));
  select id into jf from public.payments where junior_dropin_id = dn;
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_rca_j2', livemode = true where id = jf;
  update public.payments set status = 'succeeded' where id = jf;
  perform pg_temp.as_user(TARA, format('select id from public.admin_refund_payment(%L)', jf));
  update public.payments set status = 'processing', stripe_refund_id = 're_rca_j2', livemode = true where refunds_payment_id = jf;
  update public.payments set status = 'succeeded' where refunds_payment_id = jf;
  perform pg_temp.as_user(TARA, format('select price_cents from public.admin_set_dropin_price(%L, 2500)', dn));
  insert into _probe_result values ('j9_dropin_charged_again_at_25', 'ok:2500',
    pg_temp.as_user(TARA, format('select public.admin_charge_junior_dropin(%L) ->> ''amount_cents''', dn)));
  insert into _probe_result values ('j9b_dropin_second_live_row_refused', 'err:duplicate key value violates unique constraint "payments_one_live_dropin_fee"',
    pg_temp.q(format('insert into public.payments (junior_dropin_id, account_id, kind, amount_cents) values (%L, %L, ''dropin_fee'', 100) returning ''written''', dn, ROB)));

  -- The drop-in's refund comes undone: the row Tara sees points at the fee
  -- that stands, not at the newer one just canceled.
  update public.payments set created_at = now() + interval '1 minute' where junior_dropin_id = dn and amount_cents = 2500;
  update public.payments set status = 'failed' where refunds_payment_id = jf;
  insert into _probe_result values ('j9c_undone_dropin_row_is_the_standing_fee', 'ok:paid/' || jf,
    pg_temp.as_user(TARA, format('select fee_state || ''/'' || payment_id from public.admin_junior_dropins(%L) where dropin_id = %L', s, dn)));

  -- The refund of a session fee comes undone, as in e.
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth)
  values (ROB, 'junior', 'Deb', 'Refund', current_date - interval '9 years') returning id into kid2;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s, kid2, ROB, 'in', 'parent', false, 14500) returning id into sg2;
  perform pg_temp.as_user(TARA, format('select public.admin_charge_junior_signup(%L)', sg2));
  select id into jf from public.payments where junior_signup_id = sg2;
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_rca_j3', livemode = true where id = jf;
  update public.payments set status = 'succeeded' where id = jf;
  perform pg_temp.as_user(TARA, format('select id from public.admin_refund_payment(%L)', jf));
  update public.payments set status = 'processing', stripe_refund_id = 're_rca_j3', livemode = true where refunds_payment_id = jf;
  update public.payments set status = 'succeeded' where refunds_payment_id = jf;
  perform pg_temp.as_user(TARA, format('select price_cents from public.admin_set_signup_price(%L, 24500)', sg2));
  perform pg_temp.as_user(TARA, format('select public.admin_charge_junior_signup(%L)', sg2));
  update public.payments set created_at = now() + interval '1 minute' where junior_signup_id = sg2 and amount_cents = 24500;
  update public.payments set status = 'failed' where refunds_payment_id = jf;
  insert into _probe_result values ('j10_undone_cancels_the_unsent_new_fee', 'canceled/refund_failed',
    pg_temp.q(format('select status || ''/'' || failure_reason from public.payments where junior_signup_id = %L and amount_cents = 24500', sg2)));
  insert into _probe_result values ('j11_and_the_first_fee_shows_paid', 'ok:paid',
    pg_temp.as_user(TARA, format('select fee_state from public.admin_junior_session_roster(%L) where child_first_name = ''Deb''', s)));
  insert into _probe_result values ('j11b_and_the_row_is_that_fee', 'ok:' || jf,
    pg_temp.as_user(TARA, format('select payment_id from public.admin_junior_session_roster(%L) where child_first_name = ''Deb''', s)));
  insert into _probe_result values ('j12_and_charge_is_refused', 'err:already_charged',
    pg_temp.as_user(TARA, format('select public.admin_charge_junior_signup(%L)', sg2)));

  -- As p, for a session: Cal's second fee is paid, the first refunded again.
  select id into jf from public.payments where junior_signup_id = sg and kind = 'session_fee' and amount_cents = 14500;
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_rca_j4', livemode = true, first_attempted_at = now()
   where junior_signup_id = sg and kind = 'session_fee' and amount_cents = 24500;
  update public.payments set status = 'succeeded' where stripe_payment_intent_id = 'pi_rca_j4';
  update public.payments set status = 'failed' where id = jr;
  perform pg_temp.as_user(TARA, format('select id from public.admin_refund_payment(%L)', jf));
  update public.payments set status = 'processing', stripe_refund_id = 're_rca_j4', livemode = true where refunds_payment_id = jf and status = 'pending';
  update public.payments set status = 'succeeded' where stripe_refund_id = 're_rca_j4';
  insert into _probe_result values ('p3_session_still_paid_by_the_second_fee', 'true',
    pg_temp.q(format('select (paid_at is not null)::text from public.junior_session_signups where id = %L', sg)));

  -- ---------------------------------------------------------------- x
  insert into _probe_result values ('x1_player_cannot_set_a_price', 'err:not_authorized',
    pg_temp.as_user(MARIA, format('select id from public.admin_set_registration_price(%L, 1)', r)));
  insert into _probe_result values ('x2_helpers_have_no_caller', 'false',
    (select bool_or(has_function_privilege(a, p.oid, 'EXECUTE'))::text from pg_proc p, unnest(array['anon', 'authenticated']) a
      where p.pronamespace = 'public'::regnamespace and p.proname in ('payments_price_changed', 'payments_refund_undone', 'payments_paid_by_another')));
  insert into _probe_result values ('x3_replaced_at_is_not_readable', 'false',
    has_column_privilege('authenticated', 'public.payments', 'replaced_at', 'SELECT')::text);
end $$;

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
