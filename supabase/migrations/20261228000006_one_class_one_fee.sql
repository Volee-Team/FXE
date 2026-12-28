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
-- be charged too. That body is 20261203000002's with one condition added.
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
  -- Session first, sign-up second: the order every other writer takes.
  perform 1 from public.junior_sessions j where j.id = s.session_id for share;
  select * into s from public.junior_session_signups x where x.id = p_signup for update;
  if s.status <> 'in' then
    raise exception 'not_owed' using errcode = 'P0001';
  end if;
  if s.paid_at is not null or public.junior_has_live_fee(p_signup, null)
     -- One class, one fee: this child's drop-in for the only class is paid.
     or ((select count(*) from public.junior_session_dates(s.session_id)) = 1
         and exists (select 1 from public.junior_dropins d
                      where d.session_id = s.session_id and d.player_id = s.player_id
                        and d.status = 'approved'
                        and (d.paid_at is not null or public.junior_has_live_fee(null, d.id)))) then
    raise exception 'already_charged' using errcode = 'P0001';
  end if;
  if s.price_cents <= 0 then
    raise exception 'not_owed' using errcode = 'P0001';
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

revoke all on function public.admin_charge_junior_signup(uuid) from public, anon, authenticated;
grant execute on function public.admin_charge_junior_signup(uuid) to authenticated;
