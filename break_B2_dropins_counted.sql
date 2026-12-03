begin;
create or replace function public.admin_board_report(p_from date, p_to date)
 RETURNS TABLE(period_from date, period_to date, member_attendances integer, nonmember_attendances integer, member_players integer, nonmember_players integer, clinics integer, fees_due_cents bigint, collected_cents bigint, board_share_cents bigint, board_share_of_due_cents bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
-- Every column reference below is qualified: in plpgsql the RETURNS TABLE
-- names (clinics, collected_cents, ...) are variables, and an unqualified
-- column of the same name would be ambiguous.
declare
  v_pct numeric := public.board_share_percent();
begin
  perform public.require_admin();
  if p_from is null or p_to is null or p_from > p_to then
    raise exception 'invalid_period' using errcode = '22023';
  end if;

  return query
  with attended as (
    select r.player_id,
           r.clinic_id,
           (r.was_member is true)  as member,
           r.price_cents_charged   as cents
      from public.registrations r
      join public.clinics c on c.id = r.clinic_id
     where r.status = 'in'
       and not r.no_show
       and c.status <> 'canceled'
       and c.ends_at <= now()
       and (c.starts_at at time zone 'America/New_York')::date between p_from and p_to
  ),
  fees as (
    select p.id, p.amount_cents,
           -- A lost dispute: what Stripe withdrew for it left (20260928200001).
           case when p.dispute_status = 'lost' then p.dispute_withdrawn_cents else 0 end as lost_cents
      from public.payments p
      join public.registrations r on r.id = p.registration_id
      join public.clinics c       on c.id = r.clinic_id
     where p.status = 'succeeded'
       and p.kind in ('clinic_fee', 'late_cancel', 'no_show')
       and p.livemode is not false          -- test mode is not income (20260927200001)
       and (c.starts_at at time zone 'America/New_York')::date between p_from and p_to
    union all
    -- Junior session fees (Tara, 2026-12-01, question 185: "Junior shows"),
    -- dated by the session's first class. Drop-in fees stay off ("Is it
    -- easy to NOT show drop ins tho on the report?").
    select p.id, p.amount_cents,
           case when p.dispute_status = 'lost' then p.dispute_withdrawn_cents else 0 end as lost_cents
      from public.payments p
      join public.junior_session_signups s on s.id = p.junior_signup_id
      join public.junior_sessions j        on j.id = s.session_id
     where p.status = 'succeeded'
       and p.kind = 'session_fee'
       and p.livemode is not false
       and j.first_date between p_from and p_to
    union all
    select p.id, p.amount_cents, 0
      from public.payments p
      join public.junior_dropins d on d.id = p.junior_dropin_id
     where p.status = 'succeeded' and p.kind = 'dropin_fee' and p.livemode is not false
       and d.class_date between p_from and p_to
  ),
  session_due as (
    -- What session sign-ups owe once the session has begun, as `attended`
    -- counts a clinic once it has ended. Not in the attendance counts.
    select coalesce(sum(s.price_cents), 0)::bigint as cents
      from public.junior_session_signups s
      join public.junior_sessions j on j.id = s.session_id
     where s.status = 'in'
       and j.status <> 'canceled'
       and j.first_date between p_from and p_to
       and public.junior_class_starts_at(j.id, j.first_date) <= now()
  ),
  refunded as (
    select x.amount_cents
      from public.payments x
      join fees f on f.id = x.refunds_payment_id
     where x.kind = 'refund'
       and x.status = 'succeeded'
       and x.livemode is not false
  ),
  att as (
    select count(*) filter (where a.member)                        as m_att,
           count(*) filter (where not a.member)                    as n_att,
           count(distinct a.player_id) filter (where a.member)     as m_ppl,
           count(distinct a.player_id) filter (where not a.member) as n_ppl,
           count(distinct a.clinic_id)                             as n_clinics,
           (coalesce(sum(a.cents), 0) + (select sd.cents from session_due sd))::bigint as due
      from attended a
  ),
  income as (
    select (coalesce((select sum(f.amount_cents) from fees f), 0)
          - coalesce((select sum(x.amount_cents) from refunded x), 0)
          - coalesce((select sum(f.lost_cents) from fees f), 0))::bigint as got
  )
  select p_from,
         p_to,
         t.m_att::int,
         t.n_att::int,
         t.m_ppl::int,
         t.n_ppl::int,
         t.n_clinics::int,
         t.due,
         i.got,
         -- Half up in both signs: floor(x + 0.5). Postgres round() on numeric
         -- goes half AWAY from zero, which is half down below zero; collected
         -- is only negative on bad data, but the rule is the rule.
         floor(i.got * v_pct / 100.0 + 0.5)::bigint,
         floor(t.due * v_pct / 100.0 + 0.5)::bigint
    from att t
   cross join income i;
end;
$function$;

