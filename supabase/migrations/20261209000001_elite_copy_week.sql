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
--
-- Review of this change (sql-auditor, 2026-12-09): junior_clinics_for_child
-- never asked is_private, so a private Elite day (decision 0062) was listed to
-- every parent whose child fits its ages, and Copy now repeats it weekly. It
-- gains clinics_public's rule; its body is 20261207000001's plus that line.
--
-- Second review: the new form lets Tara change an Elite day's length, and
-- admin_upsert_clinic then reset both prices from the adult table by length.
-- A clinic tied to a program now keeps the prices Tara typed; its body is
-- 20261013000001's with only the two lines marked J8 added. Whether that is
-- her rule is asked (questions-for-tara); keeping her own price is the safe
-- default while she answers.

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

comment on function public.admin_copy_week(date) is
  'Decision 0027 §2: copies one service week to the next as drafts, same New York wall clock, '
  'windows recomputed for the new date. Adult clinics take prices from the length; a clinic tied '
  'to a juniors program keeps its program and both prices (launch checklist J8, 20261209000001).';

create or replace function public.junior_clinics_for_child(p_child uuid)
returns table (clinic_id uuid, name text, program_id uuid, program_name text, description text,
               starts_at timestamptz, ends_at timestamptz, duration_minutes integer, clinic_status text,
               price_cents integer, opens_at timestamptz, closes_at timestamptz,
               needs_approval boolean, approval_status text,
               registration_id uuid, registration_status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  c public.players;
  m boolean;
begin
  c := public.junior_own_child(p_child);
  m := c.is_member;
  return query
    select k.id, k.name, g.id, g.name, k.description, k.starts_at, k.ends_at, k.duration_minutes,
           k.status::text,
           case when m then k.member_price_cents else k.nonmember_price_cents end,
           case when m then k.member_opens_at else k.public_opens_at end,
           k.closes_at, g.needs_approval,
           (select a.status from public.program_approvals a where a.player_id = p_child and a.program_id = g.id),
           r.id, r.status::text
      from public.clinics k
      join public.junior_programs g on g.id = k.junior_program_id
      left join lateral (select r2.id, r2.status from public.registrations r2
                          where r2.clinic_id = k.id and r2.player_id = p_child
                          order by r2.registered_at desc, r2.id limit 1) r on true
     where k.audience = 'juniors' and k.ends_at > now() and g.active
       and (k.status = 'published' or (k.status = 'canceled' and r.id is not null))
       and (public.junior_age_fits(g.age_guidance, c.date_of_birth)                       -- 0065
            or public.junior_program_approved(p_child, g.id)                               -- 0065
            or (r.id is not null and r.status <> 'canceled'))                              -- 0065
       -- J8 review: a private clinic (decision 0062) is listed only to a child
       -- Tara put on it, exactly as clinics_public lists one to an adult.
       and (not k.is_private or (r.id is not null and r.status in ('in', 'pool', 'response_needed')))
     order by k.starts_at, k.id;
end;
$$;

revoke all on function public.junior_clinics_for_child(uuid) from public, anon, authenticated;
grant execute on function public.junior_clinics_for_child(uuid) to authenticated;


create or replace function public.admin_upsert_clinic(p_id uuid DEFAULT NULL::uuid, p_name text DEFAULT NULL::text, p_audience text DEFAULT NULL::text, p_starts_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_duration_minutes integer DEFAULT NULL::integer, p_internal_capacity integer DEFAULT NULL::integer, p_category text DEFAULT NULL::text, p_description text DEFAULT NULL::text, p_member_opens_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_public_opens_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_closes_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS clinics
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v public.clinics;
  v_ends timestamptz;
begin
  perform public.require_admin();

  if p_id is null then
    if p_name is null or btrim(p_name) = '' then
      raise exception 'name_required' using errcode = '22023';
    end if;
    if p_audience is null or p_starts_at is null
       or p_duration_minutes is null or p_internal_capacity is null then
      raise exception 'missing_required_field' using errcode = '22023';
    end if;
    if p_duration_minutes <= 0 then
      raise exception 'duration_must_be_positive' using errcode = '22023';
    end if;
    if p_internal_capacity <= 0 then
      raise exception 'capacity_must_be_positive' using errcode = '22023';
    end if;

    v_ends := p_starts_at + make_interval(mins => p_duration_minutes);

    insert into public.clinics (
      name, audience, category, description,
      starts_at, ends_at, duration_minutes,
      member_opens_at, public_opens_at, closes_at,
      internal_capacity, status)
    values (
      btrim(p_name), p_audience::public.clinic_audience,
      nullif(btrim(coalesce(p_category, '')), ''),
      nullif(btrim(coalesce(p_description, '')), ''),
      p_starts_at, v_ends, p_duration_minutes,
      coalesce(p_member_opens_at, public.member_opens_at(p_starts_at)),
      coalesce(p_public_opens_at, public.public_opens_at(p_starts_at)),
      coalesce(p_closes_at, public.default_closes_at(p_starts_at)),
      p_internal_capacity, 'draft')
    returning * into v;

    return v;
  end if;

  select * into v from public.clinics where id = p_id;
  if not found then
    raise exception 'clinic_not_found' using errcode = 'P0002';
  end if;

  if p_duration_minutes is not null and p_duration_minutes <= 0 then
    raise exception 'duration_must_be_positive' using errcode = '22023';
  end if;
  if p_internal_capacity is not null and p_internal_capacity <= 0 then
    raise exception 'capacity_must_be_positive' using errcode = '22023';
  end if;

  update public.clinics set
    name              = coalesce(nullif(btrim(coalesce(p_name, '')), ''), name),
    audience          = coalesce(p_audience::public.clinic_audience, audience),
    category          = case when p_category is null then category
                             else nullif(btrim(p_category), '') end,
    description       = case when p_description is null then description
                             else nullif(btrim(p_description), '') end,
    starts_at         = coalesce(p_starts_at, starts_at),
    duration_minutes  = coalesce(p_duration_minutes, duration_minutes),
    -- A new length takes the price for that length from her table, as the
    -- template editor already does (audit 2026-10-12: a 60 edited to 90 kept
    -- $18 and Charge took $18). People already in keep the price they signed
    -- up at (registrations snapshot it) until Tara answers question 113.
    -- J8: a clinic tied to a juniors program keeps the price Tara typed; the
    -- table by length is the adults' (decision 0002), and an Elite day has none.
    member_price_cents    = case when p_duration_minutes is not null and p_duration_minutes <> duration_minutes
                                      and junior_program_id is null                                          -- J8
                                 then public.default_price_cents(p_duration_minutes, true) else member_price_cents end,
    nonmember_price_cents = case when p_duration_minutes is not null and p_duration_minutes <> duration_minutes
                                      and junior_program_id is null                                          -- J8
                                 then public.default_price_cents(p_duration_minutes, false) else nonmember_price_cents end,
    ends_at           = coalesce(p_starts_at, starts_at)
                        + make_interval(mins => coalesce(p_duration_minutes, duration_minutes)),
    member_opens_at   = coalesce(p_member_opens_at,
                                 case when p_starts_at is null then member_opens_at
                                      else public.member_opens_at(p_starts_at) end),
    public_opens_at   = coalesce(p_public_opens_at,
                                 case when p_starts_at is null then public_opens_at
                                      else public.public_opens_at(p_starts_at) end),
    -- Rescheduling moves the close with the clinic, same as the open windows.
    closes_at         = coalesce(p_closes_at,
                                 case when p_starts_at is null then closes_at
                                      else public.default_closes_at(p_starts_at) end),
    internal_capacity = coalesce(p_internal_capacity, internal_capacity)
  where id = p_id
  returning * into v;

  return v;
end;
$function$;

revoke all on function public.admin_upsert_clinic(uuid, text, text, timestamptz, integer, integer, text, text, timestamptz, timestamptz, timestamptz) from public, anon;
grant execute on function public.admin_upsert_clinic(uuid, text, text, timestamptz, integer, integer, text, text, timestamptz, timestamptz, timestamptz) to authenticated;
