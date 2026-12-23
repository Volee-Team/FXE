-- The board report's rows add up to its totals again. admin_board_report has
-- counted juniors session fees since 20261203000004; the rows did not, so the
-- Total would have been larger than its lines. One row per session, same
-- columns, by the same definitions: due once its first class has started,
-- collected dated by that first class, no attendance (Tara, question 185).

create or replace function public.admin_board_report_clinics(p_from date, p_to date)
returns table (
  clinic_id              uuid,
  clinic_name            text,
  starts_at              timestamptz,
  member_attendances     int,
  nonmember_attendances  int,
  fees_due_cents         bigint,
  collected_cents        bigint
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
-- Same definitions as admin_board_report, per clinic. The probe asserts that
-- these rows add up to that function's totals, so the two copies cannot drift
-- apart without going red.
begin
  perform public.require_admin();
  if p_from is null or p_to is null or p_from > p_to then
    raise exception 'invalid_period' using errcode = '22023';
  end if;

  return query
  with attended as (
    select r.clinic_id             as cid,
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
    select p.id, r.clinic_id as cid, p.amount_cents as cents,
           case when p.dispute_status = 'lost' then p.dispute_withdrawn_cents else 0 end as lost_cents
      from public.payments p
      join public.registrations r on r.id = p.registration_id
      join public.clinics c       on c.id = r.clinic_id
     where p.status = 'succeeded'
       and p.kind in ('clinic_fee', 'late_cancel', 'no_show')
       and p.livemode is not false          -- test mode is not income (20260927200001)
       and (c.starts_at at time zone 'America/New_York')::date between p_from and p_to
  ),
  movements as (
    select f.cid, f.cents::bigint as cents from fees f
    union all
    select f.cid, -x.amount_cents::bigint
      from public.payments x
      join fees f on f.id = x.refunds_payment_id
     where x.kind = 'refund'
       and x.status = 'succeeded'
       and x.livemode is not false
    union all
    -- A lost dispute is money that left (20260928200001).
    select f.cid, -f.lost_cents::bigint from fees f where f.lost_cents <> 0
  ),
  att as (
    select a.cid,
           count(*) filter (where a.member)     as m_att,
           count(*) filter (where not a.member) as n_att,
           coalesce(sum(a.cents), 0)::bigint    as due
      from attended a
     group by a.cid
  ),
  got as (
    select m.cid, sum(m.cents)::bigint as cents
      from movements m
     group by m.cid
  ),
  session_fees as (
    select p.id, s.session_id as sid, p.amount_cents as cents,
           case when p.dispute_status = 'lost' then p.dispute_withdrawn_cents else 0 end as lost_cents
      from public.payments p
      join public.junior_session_signups s on s.id = p.junior_signup_id
      join public.junior_sessions j        on j.id = s.session_id
     where p.status = 'succeeded'
       and p.kind = 'session_fee'
       and p.livemode is not false
       and j.first_date between p_from and p_to
  ),
  session_got as (
    select f.sid,
           (sum(f.cents) - sum(f.lost_cents)
            - coalesce(sum((select sum(x.amount_cents) from public.payments x
                             where x.refunds_payment_id = f.id and x.kind = 'refund'
                               and x.status = 'succeeded' and x.livemode is not false)), 0))::bigint as cents
      from session_fees f
     group by f.sid
  ),
  session_due as (
    select s.session_id as sid, sum(s.price_cents)::bigint as cents
      from public.junior_session_signups s
      join public.junior_sessions j on j.id = s.session_id
     where s.status = 'in'
       and j.status <> 'canceled'
       and j.first_date between p_from and p_to
       and public.junior_class_starts_at(j.id, j.first_date) <= now()
     group by s.session_id
  )
  select * from (
  select c.id,
         c.name as n,
         c.starts_at as s,
         coalesce(t.m_att, 0)::int,
         coalesce(t.n_att, 0)::int,
         coalesce(t.due, 0)::bigint,
         coalesce(g.cents, 0)::bigint
    from public.clinics c
    left join att t on t.cid = c.id
    left join got g on g.cid = c.id
   where t.cid is not null
      or coalesce(g.cents, 0) <> 0
  union all
  select j.id,
         coalesce(nullif(btrim(j.title), ''), pg.name),
         public.junior_class_starts_at(j.id, j.first_date),
         0,
         0,
         coalesce(sd.cents, 0)::bigint,
         coalesce(sg.cents, 0)::bigint
    from public.junior_sessions j
    join public.junior_programs pg on pg.id = j.program_id
    left join session_due sd on sd.sid = j.id
    left join session_got sg on sg.sid = j.id
   where sd.sid is not null
      or coalesce(sg.cents, 0) <> 0
  ) rows_
   order by rows_.s, rows_.n;
end;
$$;
