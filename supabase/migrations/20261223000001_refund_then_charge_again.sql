-- A fee refunded in full can be charged again once Tara changes its price.
--
-- Changing a charged price answers "refund it first", but the refunded fee
-- stayed `succeeded` and kept the one-live-fee slot, so nothing could be
-- charged after it. Decision 0018 section 1 promises refund, change, charge.
--
-- The slot is freed only by Tara's own price change, to a price other than
-- the refunded one, while no fee is live: replaced_at. A refund alone still
-- owes nothing. Money totals never read replaced_at: every row keeps counting.
--
-- What stops a second charge: *_has_live_fee ignores replaced_at, so if a
-- refund comes undone the first fee is live again and Charge is refused; the
-- unique indexes still allow one fee that has not been replaced.

alter table public.payments add column replaced_at timestamptz;
comment on column public.payments.replaced_at is
  'Set when Tara changes the price after this fee was refunded in full, or when a new fee is canceled because that refund failed: it no longer stands for what is owed. Null on every other row.';

drop index public.payments_one_live_charge;
create unique index payments_one_live_charge
  on public.payments (registration_id, kind)
  where kind <> 'refund' and status in ('pending', 'processing', 'succeeded')
    and livemode is not false and replaced_at is null;
drop index public.payments_one_live_session_fee;
create unique index payments_one_live_session_fee on public.payments (junior_signup_id)
  where kind = 'session_fee' and status in ('pending', 'processing', 'succeeded')
    and livemode is not false and replaced_at is null;
drop index public.payments_one_live_dropin_fee;
create unique index payments_one_live_dropin_fee on public.payments (junior_dropin_id)
  where kind = 'dropin_fee' and status in ('pending', 'processing', 'succeeded')
    and livemode is not false and replaced_at is null;

-- One of the three ids is given; the caller holds that booking's row lock.
create function public.payments_price_changed(p_registration uuid, p_signup uuid, p_dropin uuid, p_price_cents integer)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  if public.registration_has_live_fee(p_registration) or public.junior_has_live_fee(p_signup, p_dropin) then
    return;
  end if;
  -- With no live fee, a succeeded one was refunded in full. Earlier declines
  -- go with it: they are not about the new price.
  update public.payments x
     set replaced_at = now()
   where (x.registration_id = p_registration or x.junior_signup_id = p_signup or x.junior_dropin_id = p_dropin)
     and x.kind <> 'refund' and x.status in ('succeeded', 'failed') and x.replaced_at is null
     and public.payment_is_real(x.livemode)
     and exists (select 1 from public.payments y
                  where (y.registration_id = p_registration or y.junior_signup_id = p_signup or y.junior_dropin_id = p_dropin)
                    and y.kind <> 'refund' and y.status = 'succeeded' and y.replaced_at is null
                    and public.payment_is_real(y.livemode)
                    and y.amount_cents is distinct from p_price_cents);
end;
$$;

-- A refund Stripe reported as done can still fail days later. The member has
-- then paid the first fee, so a new fee not yet sent is canceled. One already
-- tried may have reached Stripe: it is held for Tara, never sent again.
create function public.payments_refund_undone()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  update public.payments x
     set status = 'canceled', failure_reason = 'refund_failed', replaced_at = now()
   where (x.registration_id = new.registration_id or x.junior_signup_id = new.junior_signup_id
          or x.junior_dropin_id = new.junior_dropin_id)
     and x.kind <> 'refund' and x.status = 'pending'
     and x.stripe_payment_intent_id is null and x.first_attempted_at is null
     and public.payment_is_real(new.livemode);
  update public.payments x
     set status = 'processing', failure_reason = 'retry_window_passed'
   where (x.registration_id = new.registration_id or x.junior_signup_id = new.junior_signup_id
          or x.junior_dropin_id = new.junior_dropin_id)
     and x.kind <> 'refund' and x.status = 'pending'
     and public.payment_is_real(new.livemode);
  -- The first fee stands for the booking again, unless another one does.
  update public.payments x
     set replaced_at = null
   where x.id = new.refunds_payment_id and x.replaced_at is not null
     and not exists (select 1 from public.payments y
                      where (y.registration_id = new.registration_id or y.junior_signup_id = new.junior_signup_id
                             or y.junior_dropin_id = new.junior_dropin_id)
                        and y.kind <> 'refund' and y.replaced_at is null
                        and y.status in ('pending', 'processing', 'succeeded'));
  return null;
end;
$$;
create trigger payments_refund_undone
  after update of status on public.payments
  for each row
  when (new.kind = 'refund' and old.status = 'succeeded' and new.status <> 'succeeded')
  execute function public.payments_refund_undone();

-- Another fee of the same kind for the same booking, paid and not refunded in
-- full: the refund of p_payment then leaves the booking paid.
create function public.payments_paid_by_another(p_payment uuid)
returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.payments o
      join public.payments y on y.id <> o.id and y.kind = o.kind
       and (y.registration_id = o.registration_id or y.junior_signup_id = o.junior_signup_id
            or y.junior_dropin_id = o.junior_dropin_id)
     where o.id = p_payment and y.status = 'succeeded' and public.payment_is_real(y.livemode)
       and y.amount_cents > coalesce((
             select sum(f.amount_cents) from public.payments f
              where f.refunds_payment_id = y.id and f.kind = 'refund' and f.status = 'succeeded'
                and public.payment_is_real(f.livemode)), 0));
$$;

-- replaced_at is Tara's price change, not an outcome: updated_at (when a
-- charge failed) does not move for it.
create or replace function public.payments_sync_registration_paid()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare orig public.payments;
begin
  -- Tara's Resolved (20260928700001) is her note on a decline, not a change
  -- to it, and a webhook delivering an outcome already recorded changes
  -- nothing: neither moves updated_at, which is when a charge failed
  -- (money_rows.failed_at, and which failed charge money_rows shows).
  if (to_jsonb(new) - 'resolved_at' - 'resolved_by' - 'replaced_at')
     = (to_jsonb(old) - 'resolved_at' - 'resolved_by' - 'replaced_at') then
    return new;
  end if;
  new.updated_at := now();
  -- Test mode is not money (20260927200001): a sandbox fee succeeding does
  -- not mark anyone paid, and a sandbox refund does not unmark them.
  if new.livemode is false then
    return new;
  end if;
  if new.status = 'succeeded' and (old.status is distinct from 'succeeded') then
    if new.kind = 'clinic_fee' then
      update public.registrations set paid = true where id = new.registration_id;
    elsif new.kind = 'refund' then
      select * into orig from public.payments where id = new.refunds_payment_id;
      -- Not when another clinic fee has paid for it since.
      if orig.kind = 'clinic_fee'
         and not public.payments_paid_by_another(orig.id) then
        update public.registrations set paid = false where id = new.registration_id;
      end if;
    end if;
  end if;
  return new;
end;
$$;

create or replace function public.payments_sync_junior_paid()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_kind public.payment_kind;
begin
  if new.livemode is false then
    return null;
  end if;
  if new.status = 'succeeded' and old.status is distinct from 'succeeded' then
    if new.kind = 'session_fee' then
      update public.junior_session_signups set paid_at = now()
       where id = new.junior_signup_id and paid_at is null;
    elsif new.kind = 'dropin_fee' then
      update public.junior_dropins set paid_at = now()
       where id = new.junior_dropin_id and paid_at is null;
    elsif new.kind = 'refund' and not public.payments_paid_by_another(new.refunds_payment_id) then
      select o.kind into v_kind from public.payments o where o.id = new.refunds_payment_id;
      if v_kind = 'session_fee' then
        update public.junior_session_signups set paid_at = null where id = new.junior_signup_id;
      elsif v_kind = 'dropin_fee' then
        update public.junior_dropins set paid_at = null where id = new.junior_dropin_id;
      end if;
    end if;
  end if;
  return null;
end;
$$;

create or replace function public.money_rows(p_clinic uuid DEFAULT NULL::uuid)
 RETURNS TABLE(registration_id uuid, clinic_id uuid, player_id uuid, account_id uuid, owed_kind payment_kind, amount_cents integer, state text, has_card boolean, attempted_cents integer, failure_code text, failure_reason text, failed_at timestamp with time zone, failed_payment_id uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  with since as (select public.payments_enabled_at() as t),
  owing as (
    select r.id, r.clinic_id, r.player_id, p.account_id, r.price_cents_charged, r.paid,
           case when r.status = 'in' and not r.no_show then 'clinic_fee'::public.payment_kind
                when r.status = 'in' and r.no_show     then 'no_show'::public.payment_kind
                when r.status = 'canceled' and r.late_cancel and not r.courtesy_used
                     -- Waived by Tara (question 106, decision 0040): owes nothing.
                     and r.fee_waived_at is null
                     and not exists (select 1 from public.registrations o
                                      where o.clinic_id = r.clinic_id
                                        and o.player_id = r.player_id
                                        and o.status = 'in')
                     -- One late fee per person per clinic: only the newest
                     -- late cancel owes (cancel, approved back in, cancel
                     -- again left two owing rows, two Charge buttons).
                     and not exists (select 1 from public.registrations l
                                      where l.clinic_id = r.clinic_id
                                        and l.player_id = r.player_id
                                        and l.status = 'canceled' and l.late_cancel and not l.courtesy_used
                                        and (l.canceled_at, l.id) > (r.canceled_at, r.id))
                  then 'late_cancel'::public.payment_kind
           end as owed_kind
      from public.registrations r
      join public.clinics c on c.id = r.clinic_id
      join public.players p on p.id = r.player_id
      cross join since s
     -- Published only: a draft Tara never published was never shown to a
     -- player and owes nothing (sql-auditor, 2026-10-04; a Copy-to-next-week
     -- draft left unpublished was chargeable once its end time passed).
     where c.status = 'published'
       and (p_clinic is null or r.clinic_id = p_clinic)
       and c.ends_at <= now()
       and s.t is not null
       and c.ends_at >= s.t
  ),
  judged as (
    select w.*,
           case
             when w.owed_kind is null then null
             when public.player_has_live_fee(w.player_id, w.clinic_id) then 'charged'
             when w.paid then 'settled'
             when exists (select 1 from public.payments x
                           where x.registration_id = w.id and x.kind = w.owed_kind
                             and x.status = 'succeeded' and x.replaced_at is null
                             and public.payment_is_real(x.livemode)) then 'refunded'
             when exists (select 1 from public.payments x
                           where x.registration_id = w.id and x.kind = w.owed_kind
                             and x.status = 'failed' and x.replaced_at is null
                             and public.payment_is_real(x.livemode)) then 'declined'
             else 'not_charged'
           end as state
      from owing w
  )
  select j.id, j.clinic_id, j.player_id, j.account_id, j.owed_kind, j.price_cents_charged,
         -- Tara's Resolved on the failed charge shown (20260928700001).
         case when j.state = 'declined' and f.resolved_at is not null then 'resolved' else j.state end,
         exists (select 1 from public.accounts a
                  where a.id = j.account_id
                    and a.stripe_customer_id is not null
                    and a.card_last4 is not null),
         f.amount_cents, f.failure_code, f.failure_reason, f.updated_at, f.id
    from judged j
    left join lateral (
      select x.id, x.amount_cents, x.failure_code, x.failure_reason, x.updated_at, x.resolved_at
        from public.payments x
       where j.state = 'declined'
         and x.registration_id = j.id and x.kind = j.owed_kind and x.status = 'failed'
         and x.replaced_at is null
         and public.payment_is_real(x.livemode)
       order by x.updated_at desc, x.created_at desc, x.id desc
       limit 1
    ) f on true;
$function$;

create or replace function public.junior_fee_state(p_signup uuid, p_dropin uuid)
returns text
language sql stable security definer set search_path = public, pg_temp
as $$
  select coalesce((
    select case
             when x.status = 'processing' and x.failure_reason in ('retry_window_passed', 'idempotency_error') then 'held'
             when x.status in ('pending', 'processing') then 'processing'
             when x.status = 'succeeded' then
               case when exists (select 1 from public.payments f
                                  where f.refunds_payment_id = x.id and f.kind = 'refund'
                                    and f.status in ('pending', 'processing')) then 'refund_pending'
                    when coalesce((select sum(f.amount_cents) from public.payments f
                                    where f.refunds_payment_id = x.id and f.kind = 'refund'
                                      and f.status = 'succeeded' and public.payment_is_real(f.livemode)), 0)
                         >= x.amount_cents then 'refunded'
                    else 'paid' end
             when x.status = 'failed' and x.resolved_at is not null then 'resolved'
             when x.status = 'failed' then 'failed'
             else 'not_charged' end
      from public.payments x
     where ((p_signup is not null and x.junior_signup_id = p_signup)
         or (p_dropin is not null and x.junior_dropin_id = p_dropin))
       and x.kind <> 'refund' and public.payment_is_real(x.livemode) and x.replaced_at is null
     order by x.created_at desc, x.id desc limit 1),
    case when coalesce((select s.paid_at from public.junior_session_signups s where s.id = p_signup),
                       (select d.paid_at from public.junior_dropins d where d.id = p_dropin)) is not null
         then 'paid' else 'not_charged' end);
$$;

create or replace function public.admin_set_registration_price(p_registration uuid, p_cents integer)
returns public.registrations
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_clinic uuid;
  c public.clinics;
  v public.registrations;
begin
  perform public.require_admin();
  -- $0.01 to $1,000, as a clinic's own price (admin_set_clinic_prices).
  if p_cents is not null and p_cents not between 1 and 100000 then
    raise exception 'invalid_price' using errcode = 'P0001';
  end if;
  select clinic_id into v_clinic from public.registrations where id = p_registration;
  if not found then
    raise exception 'registration_not_found' using errcode = 'P0002';
  end if;
  -- Clinic, then the row: the order reprice_clinic and the charges take.
  select * into c from public.clinics where id = v_clinic for update;
  select * into v from public.registrations where id = p_registration for update;
  if v.status = 'canceled' and not v.late_cancel then
    raise exception 'nothing_owed' using errcode = 'P0001';
  end if;
  if v.paid then
    raise exception 'already_paid' using errcode = 'P0001';
  end if;
  if public.registration_has_live_fee(v.id) then
    raise exception 'charged_refund_first' using errcode = 'P0001';
  end if;
  update public.registrations
     set price_cents_charged = coalesce(p_cents, public.clinic_price_for(c, v.was_member, v.status, v.no_show)),
         price_set_by_admin  = p_cents is not null
   where id = v.id
  returning * into v;
  perform public.payments_price_changed(v.id, null, null, v.price_cents_charged);
  return v;
end;
$$;

create or replace function public.admin_set_signup_price(p_signup uuid, p_price_cents integer)
returns table (signup_id uuid, price_cents integer)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  s public.junior_session_signups;
begin
  perform public.require_admin();
  if p_price_cents is null or p_price_cents < 0 then
    raise exception 'invalid_price' using errcode = '22023';
  end if;
  select * into s from public.junior_session_signups x where x.id = p_signup for update;
  if not found then
    raise exception 'signup_not_found' using errcode = 'P0002';
  end if;
  if s.paid_at is not null or public.junior_has_live_fee(p_signup, null) then
    raise exception 'already_charged' using errcode = 'P0001';
  end if;
  update public.junior_session_signups x
     set price_cents = p_price_cents, price_set_by_admin = true
   where x.id = p_signup;
  perform public.payments_price_changed(null, p_signup, null, p_price_cents);
  return query select p_signup, p_price_cents;
end;
$$;

create or replace function public.admin_set_dropin_price(p_dropin uuid, p_price_cents integer)
returns table (dropin_id uuid, price_cents integer)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  d public.junior_dropins;
begin
  perform public.require_admin();
  if p_price_cents is null or p_price_cents < 0 then
    raise exception 'invalid_price' using errcode = '22023';
  end if;
  select * into d from public.junior_dropins x where x.id = p_dropin for update;
  if not found then
    raise exception 'dropin_not_found' using errcode = 'P0002';
  end if;
  if d.paid_at is not null or public.junior_has_live_fee(null, p_dropin) then
    raise exception 'already_charged' using errcode = 'P0001';
  end if;
  update public.junior_dropins x
     set price_cents = p_price_cents, price_set_by_admin = true
   where x.id = p_dropin;
  perform public.payments_price_changed(null, null, p_dropin, p_price_cents);
  return query select p_dropin, p_price_cents;
end;
$$;

revoke all on function public.payments_price_changed(uuid, uuid, uuid, integer) from public, anon, authenticated;
revoke all on function public.payments_refund_undone() from public, anon, authenticated;
revoke all on function public.payments_paid_by_another(uuid) from public, anon, authenticated;
