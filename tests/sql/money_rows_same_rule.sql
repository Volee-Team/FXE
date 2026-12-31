-- money_rows_same_rule.sql
--
-- money_rows finds every live fee in one pass (20261229000001) where it used to
-- ask player_has_live_fee once per row. Charging still asks the function, so the
-- two must never part: a row drawn as owing that the charge then refuses, or a
-- charged one drawn as owing.
--
-- THE RULE (20260927100001, 20260927300001): a fee is live while it is pending,
-- processing or succeeded, is real money (once live payments are on, not a
-- test-mode row), and its succeeded, real refunds come to less than the fee. A
-- live fee counts for the player on that clinic, whichever of their sign-ups
-- holds it.
--
-- FIXTURE. Maria, one ended clinic per case, one $18 fee each: 5 statuses x 3
-- modes (live, test, unknown) x 7 refunds (none, $5, $18, $18 that failed, $18
-- still pending, $18 in test mode, $9 twice) = 105.
--
-- EXPECTED, by hand.
--   Live payments on: status is one of 3, mode is live or unknown, and the
--     refund is one of 5 (all but $18 and $9 twice): 3 x 2 x 5 = 30 charged.
--   Live payments never on: every mode is real and a test-mode refund counts:
--     3 x 3 x 4 = 36 charged.
--
-- Expected: every row reads PASS.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create temporary table _case (clinic uuid, reg uuid, st text, live boolean, refund text) on commit drop;

do $$
declare
  MARIA   constant uuid := '22222222-2222-2222-2222-222222222222';
  MARIA_P constant uuid := 'a0000000-0000-0000-0000-000000000001';
  KEN     constant uuid := '33333333-3333-3333-3333-333333333333';
  KEN_P   constant uuid := 'a0000000-0000-0000-0000-000000000002';
  ROB_P   constant uuid := 'a0000000-0000-0000-0000-000000000003';
  PRIYA_P constant uuid := 'a0000000-0000-0000-0000-000000000005';
  c uuid; r uuid; f uuid; r_in uuid; r_rob uuid; r_priya uuid; c_two uuid;
  s text; m int; rf text; lm boolean; n int; v text; t int := 0;
begin
  update public.app_settings set value = 'true' where key = 'payments_enabled';
  insert into public.app_settings (key, value) values ('payments_enabled_at', (now() - interval '400 days')::text)
  on conflict (key) do update set value = excluded.value;

  foreach s in array array['pending', 'processing', 'succeeded', 'failed', 'canceled'] loop
    for m in 1..3 loop
      lm := case m when 1 then true when 2 then false end;
      foreach rf in array array['none', 'part', 'full', 'failed', 'waiting', 'test', 'halves'] loop
        t := t + 1;
        insert into public.clinics (name, audience, category, description, starts_at, ends_at,
            member_opens_at, public_opens_at, internal_capacity, status, duration_minutes)
        values ('Probe fee ' || t, 'coed', 'Clinic', 'probe', now() - interval '2 days' - t * interval '2 hours',
            now() - interval '2 days' - t * interval '2 hours' + interval '1 hour',
            now() - interval '30 days', now() - interval '29 days', 8, 'published', 60) returning id into c;
        insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
        values (c, MARIA_P, 'in', 'self', 1800, true, 60) returning id into r;
        insert into public.payments (registration_id, account_id, kind, amount_cents, status, livemode)
        values (r, MARIA, 'clinic_fee', 1800, s::public.payment_status, lm) returning id into f;
        if rf = 'halves' then
          insert into public.payments (account_id, kind, amount_cents, status, livemode, refunds_payment_id, stripe_refund_id)
          values (MARIA, 'refund', 900, 'succeeded', true, f, 're_a' || t), (MARIA, 'refund', 900, 'succeeded', true, f, 're_b' || t);
        elsif rf <> 'none' then
          insert into public.payments (account_id, kind, amount_cents, status, livemode, refunds_payment_id, stripe_refund_id)
          values (MARIA, 'refund', case rf when 'part' then 500 else 1800 end,
                  (case rf when 'failed' then 'failed' when 'waiting' then 'pending' else 'succeeded' end)::public.payment_status,
                  rf <> 'test', f, 're_' || t);
        end if;
        insert into _case values (c, r, s, lm, rf);
      end loop;
    end loop;
  end loop;

  -- Ken canceled late, was charged for it, and was put back in: one fee, his.
  insert into public.clinics (name, audience, category, description, starts_at, ends_at,
      member_opens_at, public_opens_at, internal_capacity, status, duration_minutes)
  values ('Probe two sign-ups', 'coed', 'Clinic', 'probe', now() - interval '1 day', now() - interval '23 hours',
      now() - interval '30 days', now() - interval '29 days', 8, 'published', 60) returning id into c_two;
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes, late_cancel, canceled_at)
  values (c_two, KEN_P, 'canceled', 'self', 1800, true, 60, true, now() - interval '2 days') returning id into r;
  insert into public.payments (registration_id, account_id, kind, amount_cents, status, livemode)
  values (r, KEN, 'late_cancel', 1800, 'succeeded', true);
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
  values (c_two, KEN_P, 'in', 'self', 1800, true, 60) returning id into r_in;
  -- Rob was in the same clinic and was never charged: Ken's fee is not his.
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
  values (c_two, ROB_P, 'in', 'self', 1800, true, 60) returning id into r_rob;
  -- Priya's fee was replaced after a refund that then failed (20261223000001):
  -- the club still holds the money, so it still counts.
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
  values (c_two, PRIYA_P, 'in', 'self', 1500, true, 60) returning id into r_priya;
  insert into public.payments (registration_id, account_id, kind, amount_cents, status, livemode, replaced_at)
  select r_priya, p.account_id, 'clinic_fee', 1800, 'succeeded', true, now() from public.players p where p.id = PRIYA_P;

  insert into _probe_result select 'cases', '105', count(*)::text from _case;

  -- ------------------------------------------------ live payments are on
  insert into public.app_settings (key, value) values ('stripe_live_since', (now() - interval '300 days')::text)
  on conflict (key) do update set value = excluded.value;
  select count(*) into n from public.money_rows() x join _case k on k.reg = x.registration_id where x.state = 'charged';
  insert into _probe_result values ('live_on_charged', '30', n::text);
  select count(*) into n from public.money_rows() x join _case k on k.reg = x.registration_id
   where (x.state = 'charged') is distinct from
         (k.st in ('pending', 'processing', 'succeeded') and k.live is not false and k.refund not in ('full', 'halves'));
  insert into _probe_result values ('live_on_each_case', '0', n::text);
  select count(*) into n from public.money_rows() x
   where x.owed_kind is not null
     and (x.state = 'charged') is distinct from public.player_has_live_fee(x.player_id, x.clinic_id);
  insert into _probe_result values ('live_on_agrees_with_the_charge_check', '0', n::text);
  select coalesce(max(x.state), 'NO ROW') into v from public.money_rows() x where x.registration_id = r_in;
  insert into _probe_result values ('fee_on_the_other_sign_up_counts', 'charged', v);
  select coalesce(max(x.state), 'NO ROW') into v from public.money_rows(c_two) x where x.registration_id = r_in;
  insert into _probe_result values ('fee_on_the_other_sign_up_counts_one_clinic', 'charged', v);
  select coalesce(max(x.state), 'NO ROW') into v from public.money_rows() x where x.registration_id = r_rob;
  insert into _probe_result values ('another_players_fee_does_not_count', 'not_charged', v);
  select coalesce(max(x.state), 'NO ROW') into v from public.money_rows() x where x.registration_id = r_priya;
  insert into _probe_result values ('a_replaced_fee_still_held_counts', 'charged', v);
  -- One clinic at a time gives what the whole list gives.
  select count(*) into n from (
    (select x.* from public.money_rows() x join _case k on k.clinic = x.clinic_id
      except all select x.* from _case k cross join lateral public.money_rows(k.clinic) x)
    union all
    (select x.* from _case k cross join lateral public.money_rows(k.clinic) x
      except all select x.* from public.money_rows() x join _case k on k.clinic = x.clinic_id)) d;
  insert into _probe_result values ('one_clinic_reads_as_the_whole_list', '0', n::text);

  -- -------------------------------------------- live payments never on
  delete from public.app_settings where key = 'stripe_live_since';
  select count(*) into n from public.money_rows() x join _case k on k.reg = x.registration_id where x.state = 'charged';
  insert into _probe_result values ('live_off_charged', '36', n::text);
  select count(*) into n from public.money_rows() x
   where x.owed_kind is not null
     and (x.state = 'charged') is distinct from public.player_has_live_fee(x.player_id, x.clinic_id);
  insert into _probe_result values ('live_off_agrees_with_the_charge_check', '0', n::text);
end $$;

select check_name, expected, actual, case when actual = expected then 'PASS' else 'FAIL' end as result
  from _probe_result order by check_name;
rollback;
