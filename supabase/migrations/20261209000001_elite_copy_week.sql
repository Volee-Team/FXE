-- Elite days survive Copy to next week (launch checklist J8, decision 0063 §5).
--
-- Tara, 2026-12-09: "Can't see elite on there...? where do I post it?" Elite
-- days get their screens in this release, and Tara sets up a week by copying
-- the last one (decision 0027 §2). admin_copy_week did not carry
-- clinics.junior_program_id, so a copied Elite day became a juniors clinic tied
-- to no program, which junior_clinics_for_child never lists: no parent could
-- see or book it. The price trigger also refilled the copy from the adult table
-- by length, while a juniors clinic's price is the one Tara typed.
--
-- Now the copy carries the program and, for a clinic tied to a program, its two
-- prices. An adult clinic is copied exactly as before (prices from the table).
-- The body is 20261130000003's with only the lines marked J8 added.

create or replace function public.admin_copy_week(p_week_start date)
returns table (created integer, skipped integer)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_created integer;
  v_sources integer;
begin
  perform public.require_admin();

  if p_week_start is null or extract(dow from p_week_start) <> 0 then
    raise exception 'not_a_sunday' using errcode = '22023';
  end if;

  -- One copy into a given week at a time. Taken before any read, so a second
  -- call waits here and then reads what the first committed.
  perform pg_advisory_xact_lock(hashtextextended('copy_week:' || (p_week_start + 7)::text, 0));

  with src as (
    select c.template_id, c.name, c.audience, c.category, c.description,
           c.duration_minutes, c.internal_capacity, c.is_private,
           c.junior_program_id,                                                               -- J8
           case when c.junior_program_id is not null then c.member_price_cents end as m_price,    -- J8
           case when c.junior_program_id is not null then c.nonmember_price_cents end as n_price, -- J8
           ((c.starts_at at time zone 'America/New_York') + interval '7 days')
             at time zone 'America/New_York' as new_starts,
           ((c.ends_at at time zone 'America/New_York') + interval '7 days')
             at time zone 'America/New_York' as new_ends,
           row_number() over (partition by c.name, c.starts_at order by c.created_at, c.id) as nth
      from public.clinics c
     where public.service_week_start(c.starts_at) = p_week_start
       and c.status <> 'canceled'
  ),
  todo as (
    select s.*
      from src s
     where s.nth > (select count(*) from public.clinics x
                     where x.name = s.name
                       and x.starts_at = s.new_starts
                       and x.status <> 'canceled')
  ),
  ins as (
    insert into public.clinics (
      template_id, name, audience, category, description,
      starts_at, ends_at, duration_minutes, internal_capacity,
      member_opens_at, public_opens_at, status, is_private,
      junior_program_id, member_price_cents, nonmember_price_cents)                     -- J8
    select t.template_id, t.name, t.audience, t.category, t.description,
           t.new_starts, t.new_ends, t.duration_minutes, t.internal_capacity,
           public.member_opens_at(t.new_starts), public.public_opens_at(t.new_starts),
           'draft', t.is_private,
           t.junior_program_id, t.m_price, t.n_price                                    -- J8
      from todo t
    returning 1
  )
  select (select count(*) from ins), (select count(*) from src)
    into v_created, v_sources;

  return query select v_created, v_sources - v_created;
end;
$$;

revoke all on function public.admin_copy_week(date) from public, anon, authenticated;
grant execute on function public.admin_copy_week(date) to authenticated;
