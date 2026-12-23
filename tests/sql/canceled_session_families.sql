-- canceled_session_families.sql
--
-- Canceling a juniors session, and taking a child off one (20261223000002 and
-- 20261223000007). Written from the audit's B1, B7 and A2 and from what
-- cancel_clinic does: "<name> has been canceled.", once per account, to
-- everyone on it and to every pro, nobody for a draft.
--
--   n  who is told: a signed-up family (once for two children), a family
--      with a drop-in still to come, asked or approved, and the pro. Not a
--      family whose drop-in is over, not one taken off, not a deleted
--      account, not Tara.
--   f  a paid fee of a canceled session waits on Tara's list as
--      paid_canceled until a refund is made; an unpaid or refunded one never.
--      A fee queued and never sent is canceled; one that may have reached
--      Stripe is held for her to look up, never sent again.
--   c  a paid child is not removed (charged_refund_first); an unpaid one is.
--      A queued fee never sent goes with the child; one that may have
--      reached Stripe counts as live.
--   d  admin_cancel_dropin: an uncharged drop-in goes, before or after the
--      class, with its walk-in; a charged one is refused; twice is refused.
--   x  who may: only Tara; a refusal writes nothing.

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
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  PRIYA constant uuid := '55555555-5555-5555-5555-555555555555';
  DANA  constant uuid := '66666666-6666-6666-6666-666666666666';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  LENA  constant uuid := '88888888-8888-8888-8888-888888888888';
  orange uuid; today date;
  s uuid; s_draft uuid; s2 uuid;
  k_m1 uuid; k_m2 uuid; k_k uuid; k_r uuid; k_p uuid; k_d uuid; k_l uuid;
  g_m1 uuid; g_m2 uuid; g_d uuid; g_k uuid; dn uuid; dn2 uuid; dn3 uuid; w uuid; pay uuid; t0 timestamptz; v text;
begin
  today := (now() at time zone 'America/New_York')::date;
  select id into orange from public.junior_programs where name = 'Orange Dot';
  update public.app_settings set value = 'true' where key = 'payments_enabled';
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (MARIA, 'junior', 'Ann', 'Fam', current_date - interval '9 years') returning id into k_m1;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (MARIA, 'junior', 'Bea', 'Fam', current_date - interval '9 years') returning id into k_m2;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (KEN,   'junior', 'Cam', 'Fam', current_date - interval '9 years') returning id into k_k;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (ROB,   'junior', 'Dov', 'Fam', current_date - interval '9 years') returning id into k_r;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (PRIYA, 'junior', 'Eve', 'Fam', current_date - interval '9 years') returning id into k_p;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (DANA,  'junior', 'Fay', 'Fam', current_date - interval '9 years') returning id into k_d;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (LENA,  'junior', 'Gus', 'Fam', current_date - interval '9 years') returning id into k_l;

  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (orange, 'Winter Orange', today - 7, today + 14, '16:00', '17:00', 8, 14500, 18000, 2000, 2500,
          now() - interval '20 days', now() - interval '19 days', 'published', now() - interval '20 days') returning id into s;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s, k_m1, MARIA, 'in', 'parent', true, 14500) returning id into g_m1;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s, k_m2, MARIA, 'in', 'parent', true, 14500) returning id into g_m2;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s, k_d, DANA, 'in', 'parent', true, 14500) returning id into g_d;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s, k_l, LENA, 'in', 'parent', true, 14500) returning id into g_k;
  -- Ken: asked for next week. Rob: approved for next week. Priya: last week's, played.
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s, k_k, KEN, today + 7, 'requested', true, 2000);
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at)
  values (s, k_r, ROB, today + 7, 'approved', false, 2500, now());
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at)
  values (s, k_p, PRIYA, today - 7, 'approved', false, 2500, now()) returning id into dn;

  -- ------------------------------------------------------------ c a child taken off
  insert into public.payments (junior_signup_id, account_id, kind, amount_cents, status, livemode, stripe_payment_intent_id)
  values (g_m1, MARIA, 'session_fee', 14500, 'succeeded', true, 'pi_fam_1') returning id into pay;
  insert into _probe_result values ('c1_paid_child_refund_first', 'err:charged_refund_first',
    pg_temp.as_user(TARA, format('select status from public.admin_cancel_signup(%L)', g_m1)));
  insert into _probe_result values ('c2_and_still_in', 'in', pg_temp.q(format('select status from public.junior_session_signups where id = %L', g_m1)));
  -- Dana: her fee was sent once and the line dropped: it may have gone through.
  insert into public.payments (junior_signup_id, account_id, kind, amount_cents, status, first_attempted_at)
  values (g_d, DANA, 'session_fee', 14500, 'pending', now());
  insert into _probe_result values ('c3_a_fee_that_may_have_gone_through', 'err:charged_refund_first',
    pg_temp.as_user(TARA, format('select status from public.admin_cancel_signup(%L)', g_d)));
  insert into _probe_result values ('c4_and_the_fee_still_waits', 'pending',
    pg_temp.q(format('select status::text from public.payments where junior_signup_id = %L', g_d)));
  -- Lena: queued, never sent.
  insert into public.payments (junior_signup_id, account_id, kind, amount_cents, status)
  values (g_k, LENA, 'session_fee', 14500, 'pending');
  insert into _probe_result values ('c5_unsent_fee_goes_with_the_child', 'ok:canceled',
    pg_temp.as_user(TARA, format('select status from public.admin_cancel_signup(%L)', g_k)));
  insert into _probe_result values ('c6_fee_canceled', 'canceled/signup_canceled',
    pg_temp.q(format('select status || ''/'' || failure_reason from public.payments where junior_signup_id = %L', g_k)));

  -- ------------------------------------------------------------ x
  insert into _probe_result values ('x1_parent_cannot_cancel_a_dropin', 'err:not_authorized',
    pg_temp.as_user(PRIYA, format('select status from public.admin_cancel_dropin(%L)', dn)));
  insert into _probe_result values ('x2_pro_cannot_cancel_a_dropin', 'err:not_authorized',
    pg_temp.as_user(CASEY, format('select status from public.admin_cancel_dropin(%L)', dn)));
  insert into _probe_result values ('x3_and_nothing_moved', 'approved', pg_temp.q(format('select status from public.junior_dropins where id = %L', dn)));
  insert into _probe_result values ('x4_signed_out_cannot_call_it', 'false',
    has_function_privilege('anon', 'public.admin_cancel_dropin(uuid)', 'EXECUTE')::text);
  insert into _probe_result values ('x5_pro_cannot_cancel_a_session', 'err:not_authorized',
    pg_temp.as_user(CASEY, format('select id from public.admin_cancel_junior_session(%L)', s)));

  -- ------------------------------------------------------------ d a walk-in on the wrong child
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at)
  values (s, k_l, LENA, today, 'approved', true, 2000, now()) returning id into dn2;
  insert into public.junior_walkins (session_id, class_date, player_id, dropin_id, child_first_name, child_last_name)
  values (s, today, k_l, dn2, 'Gus', 'Fam') returning id into w;
  insert into _probe_result values ('d1_uncharged_dropin_taken_back', 'ok:canceled',
    pg_temp.as_user(TARA, format('select status from public.admin_cancel_dropin(%L)', dn2)));
  insert into _probe_result values ('d2_her_cancel_and_the_walkin_gone', 'canceled/true/true',
    pg_temp.q(format('select d.status || ''/'' || (d.canceled_by = %L) || ''/'' || (w.removed_at is not null)
                        from public.junior_dropins d join public.junior_walkins w on w.dropin_id = d.id where d.id = %L', TARA, dn2)));
  insert into _probe_result values ('d3_twice', 'err:dropin_not_open',
    pg_temp.as_user(TARA, format('select status from public.admin_cancel_dropin(%L)', dn2)));
  insert into _probe_result values ('d4_no_such_dropin', 'err:dropin_not_found',
    pg_temp.as_user(TARA, format('select status from public.admin_cancel_dropin(%L)', gen_random_uuid())));
  insert into public.payments (junior_dropin_id, account_id, kind, amount_cents, status, livemode, stripe_payment_intent_id)
  values (dn, PRIYA, 'dropin_fee', 2500, 'succeeded', true, 'pi_fam_2');
  insert into _probe_result values ('d5_charged_refund_first', 'err:charged_refund_first',
    pg_temp.as_user(TARA, format('select status from public.admin_cancel_dropin(%L)', dn)));
  insert into _probe_result values ('d6_and_still_approved', 'approved', pg_temp.q(format('select status from public.junior_dropins where id = %L', dn)));

  -- ------------------------------------------------------------ n
  -- Dana's account is gone, with her child's place left behind.
  alter table public.accounts disable trigger user;
  update public.accounts set deleted_at = now() where id = DANA;
  alter table public.accounts enable trigger user;
  -- Bea's fee: queued, never sent.
  insert into public.payments (junior_signup_id, account_id, kind, amount_cents, status) values (g_m2, MARIA, 'session_fee', 14500, 'pending');
  delete from public.notifications;
  insert into _probe_result values ('f0_nothing_to_refund_while_it_runs', 'ok:0',
    pg_temp.as_user(TARA, 'select count(*) from public.admin_junior_fees_to_follow_up() where state = ''paid_canceled'''));
  insert into _probe_result values ('n1_canceled', 'ok:canceled',
    pg_temp.as_user(TARA, format('select status from public.admin_cancel_junior_session(%L)', s)));
  insert into _probe_result values ('n2_each_family_and_the_pro_once', 'Casey, Ken, Maria, Rob',
    pg_temp.q('select string_agg(a.first_name, '', '' order by a.first_name) from public.notifications n join public.accounts a on a.id = n.account_id'));
  insert into _probe_result values ('n3_the_words', 'clinic_canceled|player|Winter Orange has been canceled.',
    pg_temp.q('select string_agg(distinct type || ''|'' || entity_type || ''|'' || body, '' ; '') from public.notifications'));
  insert into _probe_result values ('n4_opens_their_own_child', 'true',
    pg_temp.q('select bool_and(p.account_id = n.account_id)::text from public.notifications n join public.players p on p.id = n.entity_id'));
  insert into _probe_result values ('n5_again_is_refused_and_silent', 'err:session_canceled|4',
    pg_temp.as_user(TARA, format('select id from public.admin_cancel_junior_session(%L)', s)) || '|' || pg_temp.q('select count(*) from public.notifications'));
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status)
  values (orange, 'Draft', today + 7, today + 14, '18:00', '19:00', 8, 14500, 18000, 2000, 2500, now(), now(), 'draft') returning id into s_draft;
  perform pg_temp.as_user(TARA, format('select id from public.admin_cancel_junior_session(%L)', s_draft));
  insert into _probe_result values ('n6_a_draft_tells_nobody', '4', pg_temp.q('select count(*) from public.notifications'));

  -- ------------------------------------------------------------ f
  -- Maria paid for Ann; Bea's fee never left; Priya's class was played, so hers stands.
  insert into _probe_result values ('f1_paid_and_canceled_waits_on_her_list', 'ok:Ann/14500',
    pg_temp.as_user(TARA, 'select string_agg(child_first_name || ''/'' || amount_cents, '','') from public.admin_junior_fees_to_follow_up() where state = ''paid_canceled'''));
  perform pg_temp.as_user(TARA, format('select id from public.admin_refund_payment(%L)', pay));
  insert into _probe_result values ('f2_gone_once_the_refund_is_made', 'ok:0',
    pg_temp.as_user(TARA, 'select count(*) from public.admin_junior_fees_to_follow_up() where state = ''paid_canceled'''));
  update public.payments set status = 'processing', livemode = true where refunds_payment_id = pay;
  update public.payments set status = 'failed' where refunds_payment_id = pay;
  insert into _probe_result values ('f3_a_failed_refund_is_back_as_such', 'ok:paid_canceled, refund_failed',
    pg_temp.as_user(TARA, 'select string_agg(state, '', '' order by state) from public.admin_junior_fees_to_follow_up() where child_first_name = ''Ann'''));
  insert into _probe_result values ('f4_an_unsent_fee_is_canceled', 'canceled/session_canceled',
    pg_temp.q(format('select status || ''/'' || failure_reason from public.payments where junior_signup_id = %L', g_m2)));
  insert into _probe_result values ('f5_one_that_may_have_gone_is_held', 'ok:Fay/held',
    pg_temp.as_user(TARA, 'select string_agg(child_first_name || ''/'' || state, '','') from public.admin_junior_fees_to_follow_up() where state = ''held'''));
  insert into _probe_result values ('f6_and_nothing_is_left_to_send', '0',
    pg_temp.q(format('select count(*) from public.payments x join public.junior_session_signups g on g.id = x.junior_signup_id where g.session_id = %L and x.kind <> ''refund'' and x.status = ''pending''', s)));
  perform pg_temp.as_user(TARA, format('select id from public.admin_resolve_held_payment((select payment_id from public.admin_junior_fees_to_follow_up() where state = ''held''), ''succeeded'')'));
  insert into _probe_result values ('f7_went_through_is_then_hers_to_refund', 'ok:paid_canceled',
    pg_temp.as_user(TARA, 'select state from public.admin_junior_fees_to_follow_up() where child_first_name = ''Fay'''));
end $$;

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
