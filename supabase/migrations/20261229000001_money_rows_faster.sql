-- money_rows answers the same rows, faster.
--
-- The Money tab, Action Needed and Charge all read it. It asked
-- player_has_live_fee once per row, and asked again each time a row's state was
-- used. It now finds every live fee once. Same columns, same rows, same rule:
-- nothing about who owes what changes. perf/baseline.md has the numbers.
--
-- Undo: a new migration with the body from 20261223000001. Nothing is stored.
-- Grants: create or replace keeps them (internal, no client role).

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
  -- Who holds a live fee, found once for the whole list instead of once per
  -- row. The rule is registration_has_live_fee's, word for word; the probe
  -- money_rows_same_rule fails if the two ever part.
  live as materialized (
    select distinct r.player_id, r.clinic_id
      from public.payments x
      join public.registrations r on r.id = x.registration_id
     where (p_clinic is null or r.clinic_id = p_clinic)
       and x.kind <> 'refund'
       and x.status in ('pending', 'processing', 'succeeded')
       and public.payment_is_real(x.livemode)
       and x.amount_cents > coalesce((
             select sum(f.amount_cents) from public.payments f
              where f.refunds_payment_id = x.id
                and f.kind = 'refund'
                and f.status = 'succeeded'
                and public.payment_is_real(f.livemode)), 0)
  ),
  -- Materialized: state is read many times below, and worked out once here.
  judged as materialized (
    select w.*,
           case
             when w.owed_kind is null then null
             when exists (select 1 from live v
                            where v.player_id = w.player_id
                              and v.clinic_id = w.clinic_id) then 'charged'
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
