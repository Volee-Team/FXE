-- admin_cancel_signup refuses a child whose fee is live, as canceling an
-- adult's charged spot does (charged_refund_first). A fee queued and never
-- sent is still canceled with the sign-up.
--
-- admin_cancel_dropin is new. A walk-in put on the wrong child became an
-- approved drop-in nobody could take back: the parent's cancel refuses a
-- class that has started, and Tara had none. She may cancel one at any time
-- while it is not charged; its walk-in is removed with it.

create or replace function public.admin_cancel_signup(p_signup uuid)
returns table (signup_id uuid, status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  -- The lock Charge takes, so a charge and this cannot interleave.
  perform 1 from public.junior_session_signups s where s.id = p_signup for update;
  update public.junior_session_signups
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where id = p_signup and junior_session_signups.status = 'in';
  if not found then
    if exists (select 1 from public.junior_session_signups where id = p_signup) then
      raise exception 'not_signed_up' using errcode = 'P0001';
    end if;
    raise exception 'signup_not_found' using errcode = 'P0002';
  end if;
  update public.payments
     set status = 'canceled', failure_reason = 'signup_canceled'
   where junior_signup_id = p_signup and payments.status = 'pending'
     and kind <> 'refund' and stripe_payment_intent_id is null and first_attempted_at is null;
  if public.junior_has_live_fee(p_signup, null) then
    raise exception 'charged_refund_first' using errcode = 'P0001';
  end if;
  return query select p_signup, 'canceled'::text;
end;
$$;

create function public.admin_cancel_dropin(p_dropin uuid)
returns table (dropin_id uuid, status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  -- Session first, drop-in second: the order every other writer takes.
  perform 1 from public.junior_sessions j
   where j.id = (select d.session_id from public.junior_dropins d where d.id = p_dropin)
     for share;
  perform 1 from public.junior_dropins d where d.id = p_dropin for update;
  if not found then
    raise exception 'dropin_not_found' using errcode = 'P0002';
  end if;
  update public.junior_dropins d
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where d.id = p_dropin and d.status in ('requested', 'approved');
  if not found then
    raise exception 'dropin_not_open' using errcode = 'P0001';
  end if;
  update public.payments x
     set status = 'canceled', failure_reason = 'dropin_canceled'
   where x.junior_dropin_id = p_dropin and x.status = 'pending' and x.kind <> 'refund'
     and x.stripe_payment_intent_id is null and x.first_attempted_at is null;
  if public.junior_has_live_fee(null, p_dropin) then
    raise exception 'charged_refund_first' using errcode = 'P0001';
  end if;
  update public.junior_walkins w
     set removed_at = now(), removed_by = auth.uid()
   where w.dropin_id = p_dropin and w.removed_at is null;
  return query select p_dropin, 'canceled'::text;
end;
$$;
comment on function public.admin_cancel_dropin(uuid) is
  'Tara takes back a drop-in or walk-in that is not charged, before or after the class. Refuses charged_refund_first.';
revoke all on function public.admin_cancel_dropin(uuid) from public, anon, authenticated;
grant execute on function public.admin_cancel_dropin(uuid) to authenticated;
