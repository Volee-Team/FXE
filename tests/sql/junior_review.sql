-- junior_review.sql
--
-- 20261203000003 (decision 0063, "Review"): what the sql-auditor found in
-- 20261203000002, each row written from the finding and checked by the state
-- it leaves. Red on 20261203000002 alone, green after.
--
--   h1  Every held, declined or disputed junior fee reaches Tara with its
--       payment id, so she can resolve it; her rosters carry the id too.
--   m1  A membership change never reprices a session that has ended or a
--       drop-in already played (decision 0055); a running one still moves.
--   m2  Signing up for the whole session (parent or Tara) cancels the
--       child's drop-ins on it still to come; a played one still owes.
--   l2  Canceling a session closes every open request, past ones too; an
--       approved drop-in already played keeps owing.
--   l3  A child moved to another account takes that family's membership,
--       and the unpaid booking follows.
--   l5  An archived program's session is not bookable by id.
--
-- Second pass (the sql-auditor on 20261203000003):
--   h1i A refund Stripe holds is on her follow-up list with the refund's id;
--   h1j a fee refunded in full reads refunded, not paid;
--   h1k one row per booking: only its newest decline, and none once the
--       booking no longer owes;
--   l3b a child moved to another family is billed to that family.
--
-- l1 (a deadlock) is junior_delete_race.sh.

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
  ROB_P constant uuid := 'a0000000-0000-0000-0000-000000000003';
  orange uuid; red uuid;
  ava uuid; eli uuid; cal uuid; gus uuid;
  mon date; past date;
  s1 uuid; s_past uuid; s_hidden uuid;
  sg uuid; sg_past uuid; sg_gus uuid; d_future uuid; d_played uuid; d_old uuid; d_fail uuid; d_disp uuid;
  pay uuid; n int; v text; n_txt text;
begin
  mon := current_date + ((8 - extract(isodow from current_date)::int) % 7) + 7;
  past := mon - 14;   -- a Monday one to seven days ago
  select id into orange from public.junior_programs where name = 'Orange Dot';
  select id into red    from public.junior_programs where name = 'Red Dot';

  insert into public.waivers (version, kind, title, organizer, body)
  values ('p2-review', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p2-review')
  on conflict (key) do update set value = excluded.value;
  update public.app_settings set value = 'true' where key = 'payments_enabled';
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242'
   where id in (MARIA, ROB);

  perform pg_temp.as_user(MARIA);
  select id into ava from public.add_my_child('Ava', 'Review', date '2016-01-01');
  select id into eli from public.add_my_child('Eli', 'Review', date '2015-01-01');
  perform public.accept_child_waiver(x, 'p2-review', 'Maria Probe') from unnest(array[ava, eli]) x;
  perform pg_temp.as_user(ROB);
  select id into cal from public.add_my_child('Cal', 'Review', date '2016-02-02');
  select id into gus from public.add_my_child('Gus', 'Review', date '2017-02-02');
  perform public.accept_child_waiver(x, 'p2-review', 'Rob Probe') from unnest(array[cal, gus]) x;

  perform pg_temp.as_user(TARA);
  -- Mondays from last week on: one class played, four to come.
  select id into s1 from public.admin_save_junior_session(null, orange, 'Running', past, mon + 21, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '20 days', now() - interval '19 days', true);
  -- One class, last week: the session has ended.
  select id into s_past from public.admin_save_junior_session(null, orange, 'Ended', past, past, '18:00', '19:00',
      8, 16000, 18000, 2000, 2500, now() - interval '20 days', now() - interval '19 days', true);
  select id into s_hidden from public.admin_save_junior_session(null, red, 'Hidden', mon, mon + 21, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  perform public.admin_publish_junior_session(x) from unnest(array[s1, s_past, s_hidden]) x;

  -- Fixtures as they stood (requests are refused after class; junior_dropins.sql pins that).
  perform pg_temp.as_user(null);
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s_past, cal, ROB, 'in', 'parent', false, 18000) returning id into sg_past;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s1, cal, ROB, past, 'approved', false, 2500) returning id into d_played;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s_past, gus, ROB, past, 'requested', false, 2500) returning id into d_old;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s_past, gus, ROB, past - 7, 'approved', false, 2500) returning id into d_disp;

  -- ------------------------------------------------------------ m1
  perform pg_temp.as_user(TARA);
  perform public.admin_set_membership(ROB_P, true);
  select price_cents || '/' || was_member into v from public.junior_session_signups where id = sg_past;
  insert into _probe_result values ('m1a_ended_session_keeps_its_price', '18000/false', v);
  select price_cents || '/' || was_member into v from public.junior_dropins where id = d_played;
  insert into _probe_result values ('m1b_played_drop_in_keeps_its_price', '2500/false', v);
  perform pg_temp.as_user(ROB);
  select x.signup_id into sg_gus from public.junior_sign_up(s1, gus) x;
  perform pg_temp.as_user(TARA);
  perform public.admin_set_membership(ROB_P, false);
  select price_cents || '/' || was_member into v from public.junior_session_signups where id = sg_gus;
  insert into _probe_result values ('m1c_running_session_still_follows', '18000/false', v);

  -- ------------------------------------------------------------ m2
  perform pg_temp.as_user(ROB);
  select x.dropin_id into d_future from public.junior_request_dropins(s1, cal, array[mon + 7]) x;
  -- Approved when asked: Orange Dot needs no approval and the date has
  -- space (decision 0070).
  perform pg_temp.try(format('select public.junior_sign_up(%L, %L)', s1, cal));
  select string_agg(status, ',' order by class_date) into v from public.junior_dropins where id in (d_played, d_future);
  insert into _probe_result values ('m2a_sign_up_covers_drop_ins_to_come', 'approved,canceled', v);
  perform pg_temp.as_user(MARIA);
  perform public.junior_request_dropins(s1, eli, array[mon + 14]);
  -- That one is approved when asked (decision 0070); a date still waiting
  -- for Tara is covered too, so one is added as data (a full day's request).
  perform pg_temp.as_user(null);
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s1, eli, MARIA, mon + 21, 'requested', true, 2000);
  perform pg_temp.as_user(TARA);
  perform pg_temp.try(format('select public.admin_add_to_session(%L, %L)', s1, eli));
  select count(*) filter (where status <> 'canceled') || '/' || count(*) into v from public.junior_dropins where player_id = eli;
  insert into _probe_result values ('m2b_taras_add_covers_them_too', '0/2', v);

  -- ------------------------------------------------------------ l2
  perform public.admin_cancel_junior_session(s_past);
  select status into v from public.junior_dropins where id = d_old;
  insert into _probe_result values ('l2a_past_request_closed_with_session', 'canceled', v);
  select status into v from public.junior_dropins where id = d_disp;
  insert into _probe_result values ('l2b_played_approved_still_owes', 'approved', v);

  -- ------------------------------------------------------------ l3
  perform public.admin_set_membership(ROB_P, false);
  perform pg_temp.as_user(MARIA);
  select x.signup_id into sg from public.junior_sign_up(s1, ava) x;
  perform pg_temp.as_user(TARA);
  update public.players set account_id = ROB where id = ava;   -- Tara moves the child to Rob's family
  select p.is_member || '/' || s.was_member || '/' || s.price_cents into v
    from public.players p, public.junior_session_signups s where p.id = ava and s.id = sg;
  insert into _probe_result values ('l3a_moved_child_takes_new_family_and_booking_follows', 'false/false/18000', v);
  perform pg_temp.try(format('select public.admin_charge_junior_signup(%L)', sg));
  select (p.account_id = ROB)::text || '/' || (s.account_id = ROB)::text into v
    from public.payments p, public.junior_session_signups s where p.junior_signup_id = sg and s.id = sg;
  insert into _probe_result values ('l3b_moved_child_billed_to_new_family', 'true/true', v);
  -- A move between two non-member families changes no membership, and still moves the payer.
  perform pg_temp.as_user(MARIA);
  perform pg_temp.try(format('select public.junior_sign_up(%L, %L)', s1, eli));
  perform pg_temp.as_user(TARA);
  update public.players set is_active = false where account_id = MARIA and kind = 'adult';   -- Maria's family no longer a member
  update public.players set account_id = ROB where id = eli;
  select (s.account_id = ROB)::text into v from public.junior_session_signups s where s.player_id = eli and s.status = 'in';
  insert into _probe_result values ('l3c_move_without_membership_change_moves_payer', 'true', v);
  update public.players set is_active = true where account_id = MARIA and kind = 'adult';

  -- ------------------------------------------------------------ l5
  update public.junior_programs set active = false where id = red;
  perform pg_temp.as_user(ROB);
  insert into _probe_result values ('l5a_archived_program_no_sign_up', 'session_not_found',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_hidden, cal)));
  insert into _probe_result values ('l5b_archived_program_no_drop_in', 'session_not_found',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, %L::date[])', s_hidden, cal, array[mon])));
  select count(*) into n from public.junior_session_signups where session_id = s_hidden;
  insert into _probe_result values ('l5c_and_nothing_written', '0', n::text);

  -- ------------------------------------------------------------ h1
  perform pg_temp.as_user(TARA);
  perform public.admin_charge_junior_signup(sg_gus);
  select id into pay from public.payments where junior_signup_id = sg_gus;
  perform pg_temp.as_user(null);
  -- What stripe-charge's sweep writes for a call that died past the window.
  update public.payments set status = 'processing', failure_reason = 'retry_window_passed' where id = pay;
  perform pg_temp.as_user(TARA);
  v := pg_temp.val('select string_agg(x.state || '':'' || x.payment_id, '','') from public.admin_junior_fees_to_follow_up() x where x.signup_id is not null');
  insert into _probe_result values ('h1a_held_fee_listed_with_its_id', 'held:' || pay, v);
  v := pg_temp.val('select count(*)::text from public.admin_junior_fees_to_follow_up() x where x.signup_id is not null');
  insert into _probe_result values ('h1a2_and_only_it', '1', v);
  v := pg_temp.val(format('select x.payment_id::text from public.admin_junior_session_roster(%L) x where x.signup_id = %L', s1, sg_gus));
  insert into _probe_result values ('h1b_roster_carries_the_id', pay::text, v);
  perform pg_temp.try(format('select public.admin_resolve_held_payment(%L, ''succeeded'')', pay));
  select (paid_at is not null)::text into v from public.junior_session_signups where id = sg_gus;
  insert into _probe_result values ('h1c_resolved_held_marks_paid', 'true', v);

  -- A declined drop-in fee, then a disputed one.
  perform public.admin_charge_junior_dropin(d_played);
  select id into d_fail from public.payments where junior_dropin_id = d_played;
  perform public.admin_charge_junior_dropin(d_disp);
  perform pg_temp.as_user(null);
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_probe_rv1', livemode = true where id = d_fail;
  update public.payments set status = 'failed', failure_code = 'expired_card', failure_reason = 'expired' where id = d_fail;
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_probe_rv2', livemode = true
   where junior_dropin_id = d_disp;
  update public.payments set status = 'succeeded' where junior_dropin_id = d_disp;
  update public.payments set stripe_dispute_id = 'dp_probe', dispute_status = 'needs_response', dispute_amount_cents = 2500,
         dispute_withdrawn_cents = 2500, dispute_event_at = now(), disputed_at = now(), dispute_due_by = now() + interval '7 days'
   where junior_dropin_id = d_disp;
  perform pg_temp.as_user(TARA);
  v := pg_temp.val(format('select x.state || '':'' || x.failure_code from public.admin_junior_fees_to_follow_up() x where x.payment_id = %L', d_fail));
  insert into _probe_result values ('h1d_declined_fee_listed', 'failed:expired_card', v);
  v := pg_temp.val(format('select x.payment_id::text || '':'' || x.failure_code from public.admin_junior_dropins(%L) x where x.dropin_id = %L', s1, d_played));
  insert into _probe_result values ('h1e_drop_in_list_carries_the_id', d_fail::text || ':expired_card', v);
  v := pg_temp.val(format('select x.state from public.admin_junior_fees_to_follow_up() x where x.dropin_id = %L', d_disp));
  insert into _probe_result values ('h1f_disputed_fee_listed', 'disputed', v);
  perform pg_temp.try(format('select public.admin_resolve_decline(%L)', d_fail));
  v := pg_temp.val(format('select count(*)::text from public.admin_junior_fees_to_follow_up() x where x.payment_id = %L', d_fail));
  insert into _probe_result values ('h1g_resolved_decline_leaves_the_list', '0', v);
  -- h1k: a second decline on the same drop-in shows once; a canceled sign-up's decline not at all.
  perform pg_temp.try(format('select public.admin_charge_junior_dropin(%L)', d_played));
  perform pg_temp.as_user(null);
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_probe_rv3', livemode = true
   where junior_dropin_id = d_played and status = 'pending';
  update public.payments set status = 'failed', failure_code = 'card_declined', failure_reason = 'declined'
   where junior_dropin_id = d_played and stripe_payment_intent_id = 'pi_probe_rv3';
  update public.payments set resolved_at = null where id = d_fail;   -- the first decline unresolved again
  perform pg_temp.as_user(TARA);
  v := pg_temp.val(format('select count(*)::text from public.admin_junior_fees_to_follow_up() x where x.dropin_id = %L', d_played));
  insert into _probe_result values ('h1k_one_row_per_booking', '1', v);
  -- h1i, h1j: Gus's paid fee refunded in full (done); a second family's refund held.
  perform pg_temp.try(format('select public.admin_refund_payment(%L)', pay));
  perform pg_temp.as_user(null);
  update public.payments set status = 'processing', failure_reason = 'retry_window_passed'
   where refunds_payment_id = pay and kind = 'refund';
  perform pg_temp.as_user(TARA);
  v := pg_temp.val(format('select x.state || '':'' || x.payment_id from public.admin_junior_fees_to_follow_up() x where x.signup_id = %L', sg_gus));
  select 'refund_held:' || id into n_txt from public.payments where refunds_payment_id = pay and kind = 'refund';
  insert into _probe_result values ('h1i_held_refund_listed_with_its_id', coalesce(n_txt, 'no refund row'), v);
  perform pg_temp.as_user(null);
  update public.payments set status = 'succeeded', failure_reason = null where refunds_payment_id = pay and kind = 'refund';
  perform pg_temp.as_user(TARA);
  v := pg_temp.val(format('select x.fee_state from public.admin_junior_session_roster(%L) x where x.signup_id = %L', s1, sg_gus));
  insert into _probe_result values ('h1j_refunded_fee_reads_refunded', 'refunded', v);
  -- a declined sign-up Tara then takes out no longer owes: off the list.
  select s.id into sg from public.junior_session_signups s where s.session_id = s1 and s.player_id = cal and s.status = 'in';
  perform pg_temp.try(format('select public.admin_charge_junior_signup(%L)', sg));
  perform pg_temp.as_user(null);
  update public.payments set status = 'processing', stripe_payment_intent_id = 'pi_probe_rv4', livemode = true
   where junior_signup_id = sg and status = 'pending';
  update public.payments set status = 'failed', failure_code = 'card_declined', failure_reason = 'declined'
   where junior_signup_id = sg and stripe_payment_intent_id = 'pi_probe_rv4';
  perform pg_temp.as_user(TARA);
  v := pg_temp.val(format('select count(*)::text from public.admin_junior_fees_to_follow_up() x where x.signup_id = %L', sg));
  insert into _probe_result values ('h1k2_declined_signup_listed', '1', v);
  perform pg_temp.try(format('select public.admin_cancel_signup(%L)', sg));
  v := pg_temp.val(format('select count(*)::text from public.admin_junior_fees_to_follow_up() x where x.signup_id = %L', sg));
  insert into _probe_result values ('h1k3_gone_once_it_no_longer_owes', '0', v);
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('h1h_parent_cannot_read_it', 'not_authorized',
    pg_temp.try('select public.admin_junior_fees_to_follow_up()'));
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
