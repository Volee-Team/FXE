-- 20261228000006_one_class_one_fee.sql
--
-- A child in a one-class session (a mini camp) could owe twice for the same
-- two hours (the pre-mortem of 2026-12-27). The parent signs up and waits for
-- Tara; at the gate a pro adds the child as a walk-in, which is an approved
-- drop-in; Tara says yes to the sign-up while the class is on. A sign-up
-- covers only the drop-ins still to come (question 178's default), so the
-- drop-in stayed, and her page offered Charge on both.
--
-- In a session with one class the sign-up and the drop-in are the same class,
-- so the sign-up now covers it after the start too. The rest is the body of
-- 20261203000003, unchanged. In a longer session
-- nothing changes: a drop-in already played is still owed on its own.
-- A drop-in she has charged or marked paid is left alone: canceling it would
-- hide money that was taken. The charge refuses instead (the sql-auditor,
-- 2026-12-27): with the drop-in paid, the sign-up for that one class cannot
-- be charged too. Those bodies are 20261203000002's with that added.
-- Both junior charges also ask for a saved card first, as the adult one does
-- (admin_charge_player): without it Tara read "card was declined" for a family
-- that never saved one (payment review, 2026-12-27).
-- The same rule holds the other way round (independent review, 2026-12-28): a
-- drop-in whose card is declined after her yes is unpaid again, and both rows
-- offered Charge. junior_one_class_fee_taken answers for both charges, and
-- both lock the session, so two open tabs cannot each take one.
-- A pro's walk-in lets go of the canceled drop-in, as it does for any child
-- signed up for the session: the sign-up carries the class.
create or replace function public.junior_signup_covers_dropins(p_session uuid, p_child uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  update public.junior_dropins d
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where d.session_id = p_session and d.player_id = p_child
     and d.status in ('requested', 'approved')
     and (now() < public.junior_class_starts_at(p_session, d.class_date)
          or ((select count(*) from public.junior_session_dates(p_session)) = 1
              and d.paid_at is null
              and not public.junior_has_live_fee(null, d.id)));
  update public.junior_walkins w
     set dropin_id = null
   where w.session_id = p_session and w.player_id = p_child and w.removed_at is null
     and w.dropin_id in (select d.id from public.junior_dropins d where d.status = 'canceled');
  update public.payments p
     set status = 'canceled', failure_reason = 'dropin_canceled'
   where p.status = 'pending' and p.kind <> 'refund' and p.stripe_payment_intent_id is null
     and p.junior_dropin_id in (select d.id from public.junior_dropins d
                                 where d.session_id = p_session and d.player_id = p_child and d.status = 'canceled');
end;
$$;
revoke all on function public.junior_signup_covers_dropins(uuid, uuid) from public, anon, authenticated;

-- In a session with one class: has this child's fee for it been taken, by the
-- sign-up or by a drop-in? Money taken counts whatever the row says now; Paid
-- set by hand counts while the row stands.
create or replace function public.junior_one_class_fee_taken(p_session uuid, p_child uuid)
returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$
  select (select count(*) from public.junior_session_dates(p_session)) = 1
     and (exists (select 1 from public.junior_session_signups s
                   where s.session_id = p_session and s.player_id = p_child
                     and ((s.status = 'in' and s.paid_at is not null) or public.junior_has_live_fee(s.id, null)))
          or exists (select 1 from public.junior_dropins d
                      where d.session_id = p_session and d.player_id = p_child
                        and ((d.status = 'approved' and d.paid_at is not null) or public.junior_has_live_fee(null, d.id))));
$$;
revoke all on function public.junior_one_class_fee_taken(uuid, uuid) from public, anon, authenticated;

create or replace function public.admin_charge_junior_signup(p_signup uuid)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  s public.junior_session_signups;
  v public.payments;
begin
  perform public.require_admin();
  if not public.payments_enabled() then
    raise exception 'payments_disabled' using errcode = 'P0001';
  end if;
  select * into s from public.junior_session_signups x where x.id = p_signup;
  if not found then
    raise exception 'signup_not_found' using errcode = 'P0002';
  end if;
  -- Session first, sign-up second: the order every other writer takes. For
  -- update: this child's drop-in charge has to wait for this one.
  perform 1 from public.junior_sessions j where j.id = s.session_id for update;
  select * into s from public.junior_session_signups x where x.id = p_signup for update;
  if s.status <> 'in' then
    raise exception 'not_owed' using errcode = 'P0001';
  end if;
  if s.paid_at is not null or public.junior_has_live_fee(p_signup, null)
     or public.junior_one_class_fee_taken(s.session_id, s.player_id) then
    raise exception 'already_charged' using errcode = 'P0001';
  end if;
  if s.price_cents <= 0 then
    raise exception 'not_owed' using errcode = 'P0001';
  end if;
  -- A saved card, as for an adult clinic fee (admin_charge_player).
  if not exists (select 1 from public.accounts a where a.id = s.account_id
                    and a.stripe_customer_id is not null and a.card_last4 is not null) then
    raise exception 'no_card_on_file' using errcode = 'P0001';
  end if;
  begin
    insert into public.payments (junior_signup_id, account_id, kind, amount_cents, requested_by)
    values (p_signup, s.account_id, 'session_fee', s.price_cents, auth.uid())
    returning * into v;
  exception when unique_violation then
    raise exception 'already_charged' using errcode = 'P0001';
  end;
  return jsonb_build_object('payment_id', v.id, 'kind', v.kind, 'amount_cents', v.amount_cents);
end;
$$;

create or replace function public.admin_charge_junior_dropin(p_dropin uuid)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  d public.junior_dropins;
  v public.payments;
begin
  perform public.require_admin();
  if not public.payments_enabled() then
    raise exception 'payments_disabled' using errcode = 'P0001';
  end if;
  select * into d from public.junior_dropins x where x.id = p_dropin;
  if not found then
    raise exception 'dropin_not_found' using errcode = 'P0002';
  end if;
  perform 1 from public.junior_sessions j where j.id = d.session_id for update;
  select * into d from public.junior_dropins x where x.id = p_dropin for update;
  if d.status <> 'approved' then
    raise exception 'not_owed' using errcode = 'P0001';
  end if;
  if now() < public.junior_class_ends_at(d.session_id, d.class_date) then
    raise exception 'class_not_over' using errcode = 'P0001';
  end if;
  if d.paid_at is not null or public.junior_has_live_fee(null, p_dropin)
     or public.junior_one_class_fee_taken(d.session_id, d.player_id) then
    raise exception 'already_charged' using errcode = 'P0001';
  end if;
  if d.price_cents <= 0 then
    raise exception 'not_owed' using errcode = 'P0001';
  end if;
  -- A saved card, as for an adult clinic fee (admin_charge_player).
  if not exists (select 1 from public.accounts a where a.id = d.account_id
                    and a.stripe_customer_id is not null and a.card_last4 is not null) then
    raise exception 'no_card_on_file' using errcode = 'P0001';
  end if;
  begin
    insert into public.payments (junior_dropin_id, account_id, kind, amount_cents, requested_by)
    values (p_dropin, d.account_id, 'dropin_fee', d.price_cents, auth.uid())
    returning * into v;
  exception when unique_violation then
    raise exception 'already_charged' using errcode = 'P0001';
  end;
  return jsonb_build_object('payment_id', v.id, 'kind', v.kind, 'amount_cents', v.amount_cents);
end;
$$;

revoke all on function public.admin_charge_junior_signup(uuid) from public, anon, authenticated;
grant execute on function public.admin_charge_junior_signup(uuid) to authenticated;
revoke all on function public.admin_charge_junior_dropin(uuid) from public, anon, authenticated;
grant execute on function public.admin_charge_junior_dropin(uuid) to authenticated;
