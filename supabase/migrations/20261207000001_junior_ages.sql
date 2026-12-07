-- A program's ages decide who sees it (decision 0065).
--
-- Tara, 2026-12-06, testing as a parent: "Shae is 10 and can see the red dot
-- as an option ... So basically she shouldn't see red bc of her age",
-- "Basically anyone 7+ shouldn't see red dot." John, the same night: hide a
-- program from a child outside its ages in both directions (a 6-year-old
-- does not see "Ages 10+"), and only Tara puts a child in one, with a
-- confirmation that the child is outside the ages.
--
-- The ages are read from the text Tara already types on each program
-- ("Ages 3-6", "Ages 10+"). Text that is not a range ("Level Based",
-- "Junior Elite/Elite", empty) hides nothing: it fails open, never closed.
--
-- Tara's choices override the ages, because they are hers (John: "only make
-- it so she specially adds them"): a child she put in a session or clinic,
-- and a child she approved for a program (decision 0065, review finding 2;
-- John, 2026-12-07: "keep override"), see it and can book it.
--
-- The age is the child's age on today's New York date, as everything else
-- in the club is New York (decision 0001; question 190 asks Tara whether it
-- should be the session's first class instead).
--
-- What changes:
--   1. junior_age_range(text), junior_age_fits(text, date, date), and
--      junior_program_approved(uuid, uuid): internal.
--   2. junior_programs_for_child(p_child): the programs list for one child.
--      The 1.1.0 app and the site keep list_junior_programs (unchanged).
--   3. junior_sessions_for_child and junior_clinics_for_child leave out a
--      program the child is outside of, unless the child holds something
--      live in it or Tara approved them. Same return types, so the 1.1.0 app
--      gets this the moment it is pushed.
--   4. guard_junior_age: a parent cannot put a child outside a program's
--      ages into a session, a drop-in, a juniors clinic or its late request
--      (age_out_of_range). Tara is exempt, as in guard_player_kind.
--   5. admin_junior_age_check(p_session, p_child): what her Add asks first.
--
-- The bodies in 3 are 20261203000002's, with only the lines marked 0065 added.

-- 1. ----------------------------------------------------------------------
create or replace function public.junior_age_range(p_guidance text)
returns table (min_age int, max_age int)
language plpgsql immutable set search_path = public, pg_temp
as $$
declare
  m text[];
begin
  -- Always exactly one row: junior_age_fits reads it, and no row would read
  -- as "outside" (null), hiding the program from everyone.
  m := regexp_match(coalesce(p_guidance, ''), '^\s*ages?\s*(\d{1,2})\s*(?:-|–|—|to)\s*(\d{1,2})\s*$', 'i');
  if m is not null and m[1]::int <= m[2]::int then
    return query select m[1]::int, m[2]::int;
    return;
  end if;
  m := regexp_match(coalesce(p_guidance, ''), '^\s*ages?\s*(\d{1,2})\s*(?:\+|and up|and over)\s*$', 'i');
  if m is not null then
    return query select m[1]::int, null::int;
    return;
  end if;
  return query select null::int, null::int;
end;
$$;
comment on function public.junior_age_range(text) is
  'The ages in a program''s age_guidance: "Ages 3-6" is 3 and 6, "Ages 10+" is 10 '
  'and null. Anything else is null and null, which hides nothing (decision 0065).';

-- The age on p_today, New York's date by default. player_age reads
-- current_date, the session's (UTC) date, which turns over at 7 PM in New
-- York: a child would age out the evening before the birthday.
create or replace function public.junior_age_fits(p_guidance text, p_dob date,
    p_today date default ((now() at time zone 'America/New_York')::date))
returns boolean
language sql stable set search_path = public, pg_temp
as $$
  select p_dob is null
      or ((r.min_age is null or extract(year from age(p_today, p_dob))::int >= r.min_age)
      and (r.max_age is null or extract(year from age(p_today, p_dob))::int <= r.max_age))
    from public.junior_age_range(p_guidance) r;
$$;
comment on function public.junior_age_fits(text, date, date) is
  'Whether a child born on p_dob is inside a program''s ages on p_today (New York '
  'by default), decision 0065.';

-- Tara approved this child for this program: her choice stands over the ages.
create or replace function public.junior_program_approved(p_child uuid, p_program uuid)
returns boolean
language sql stable set search_path = public, pg_temp
as $$
  select exists (select 1 from public.program_approvals a
                  where a.player_id = p_child and a.program_id = p_program and a.status = 'approved');
$$;

revoke all on function public.junior_age_range(text) from public, anon, authenticated;
revoke all on function public.junior_age_fits(text, date, date) from public, anon, authenticated;
revoke all on function public.junior_program_approved(uuid, uuid) from public, anon, authenticated;

-- 2. ----------------------------------------------------------------------
-- The child's page: Tara's programs that fit this child, plus any the child
-- holds something live in (a session not over, a drop-in to come, a clinic
-- not over that is not canceled) or has an open or approved answer on. An
-- ended session or a declined request does not keep a program listed: a
-- 6-year-old who did spring Red Dot and turned 7 stops seeing it.
create or replace function public.junior_programs_for_child(p_child uuid)
returns table (id uuid, name text, description text, age_guidance text,
               needs_approval boolean, sort_order int)
-- Not stable: junior_own_child locks the child row (FOR KEY SHARE), which a
-- read-only transaction refuses, and PostgREST runs a stable function in one.
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  c public.players;
  ny date := (now() at time zone 'America/New_York')::date;
begin
  c := public.junior_own_child(p_child);
  return query
    select g.id, g.name, g.description, g.age_guidance, g.needs_approval, g.sort_order
      from public.junior_programs g
     where g.active
       and (public.junior_age_fits(g.age_guidance, c.date_of_birth)
            or exists (select 1 from public.program_approvals a
                        where a.player_id = c.id and a.program_id = g.id
                          and a.status in ('requested', 'approved'))
            or exists (select 1 from public.junior_session_signups s
                         join public.junior_sessions j on j.id = s.session_id
                        where s.player_id = c.id and s.status = 'in' and j.program_id = g.id
                          and now() < public.junior_class_ends_at(j.id, j.last_date))
            or exists (select 1 from public.junior_dropins d
                         join public.junior_sessions j on j.id = d.session_id
                        where d.player_id = c.id and d.status in ('requested', 'approved')
                          and j.program_id = g.id and d.class_date >= ny)
            or exists (select 1 from public.registrations r
                         join public.clinics k on k.id = r.clinic_id
                        where r.player_id = c.id and k.junior_program_id = g.id
                          and r.status in ('in', 'pool', 'response_needed') and k.ends_at > now()))
     order by g.sort_order, g.name;
end;
$$;
revoke all on function public.junior_programs_for_child(uuid) from public, anon, authenticated;
grant execute on function public.junior_programs_for_child(uuid) to authenticated;

-- 3. ----------------------------------------------------------------------
create or replace function public.junior_sessions_for_child(p_child uuid)
returns table (session_id uuid, program_id uuid, program_name text, title text, weekday smallint,
               first_date date, last_date date, start_time time, end_time time,
               class_dates date[], days_off date[],
               price_cents integer, dropin_price_cents integer, signup_open boolean,
               signup_opens_at timestamptz, dropins_open_at timestamptz,
               needs_approval boolean, approval_status text,
               my_signup_id uuid, my_signup_status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  c public.players;
  m boolean;
begin
  c := public.junior_own_child(p_child);
  m := public.family_is_member(c.account_id);
  return query
    select j.id, g.id, g.name, j.title, j.weekday, j.first_date, j.last_date, j.start_time, j.end_time,
           array(select public.junior_session_dates(j.id)),
           array(select k.skip_date from public.junior_session_skips k
                  where k.session_id = j.id and k.removed_at is null order by k.skip_date),
           case when m then j.member_price_cents else j.nonmember_price_cents end,
           case when m then j.dropin_member_price_cents else j.dropin_nonmember_price_cents end,
           j.signup_open,
           case when m then j.member_opens_at else j.public_opens_at end,
           j.public_opens_at,
           g.needs_approval,
           (select a.status from public.program_approvals a where a.player_id = p_child and a.program_id = g.id),
           s.id, s.status
      from public.junior_sessions j
      join public.junior_programs g on g.id = j.program_id
      left join public.junior_session_signups s on s.session_id = j.id and s.player_id = p_child and s.status = 'in'
     where j.status = 'published' and g.active
       and now() < public.junior_class_ends_at(j.id, j.last_date)
       and (public.junior_age_fits(g.age_guidance, c.date_of_birth)                       -- 0065
            or public.junior_program_approved(p_child, g.id)                               -- 0065
            or s.id is not null                                                            -- 0065
            or exists (select 1 from public.junior_dropins d                               -- 0065
                        where d.session_id = j.id and d.player_id = p_child                -- 0065
                          and d.status in ('requested', 'approved')))                      -- 0065
     order by g.sort_order, j.weekday, j.first_date, j.id;
end;
$$;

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
     order by k.starts_at, k.id;
end;
$$;

-- 4. ----------------------------------------------------------------------
create or replace function public.guard_junior_age()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_guidance text;
  v_program  uuid;
  v_dob      date;
  v_kind     public.player_kind;
begin
  -- Tara puts any child anywhere (her Add confirms it first); migrations,
  -- seeds and server jobs have no signed-in user. As guard_player_kind.
  if auth.uid() is null or public.is_admin() then
    return new;
  end if;
  select kind, date_of_birth into v_kind, v_dob from public.players where id = new.player_id;
  if v_kind is distinct from 'junior' then
    return new;
  end if;
  if tg_table_name in ('junior_session_signups', 'junior_dropins') then
    select g.id, g.age_guidance into v_program, v_guidance
      from public.junior_sessions j join public.junior_programs g on g.id = j.program_id
     where j.id = new.session_id;
  else
    select g.id, g.age_guidance into v_program, v_guidance
      from public.clinics k join public.junior_programs g on g.id = k.junior_program_id
     where k.id = new.clinic_id;
  end if;
  if v_guidance is null or public.junior_age_fits(v_guidance, v_dob)
     or public.junior_program_approved(new.player_id, v_program) then
    return new;
  end if;
  -- A second tap on a drop-in already asked for: the insert's own
  -- "on conflict do nothing" answers it, as before this guard.
  -- Nested: plpgsql plans the inner query against NEW, and only this table
  -- has class_date.
  if tg_table_name = 'junior_dropins' and tg_op = 'INSERT' then
    if exists (select 1 from public.junior_dropins d
                where d.session_id = new.session_id and d.player_id = new.player_id
                  and d.class_date = new.class_date and d.status in ('requested', 'approved')) then
      return new;
    end if;
  end if;
  raise exception 'age_out_of_range' using errcode = 'P0001';
end;
$$;
revoke all on function public.guard_junior_age() from public, anon, authenticated;

-- Insert, and a move of the row to another child or another clinic or
-- session (no path does that today; the next one is covered).
drop trigger if exists guard_junior_age on public.junior_session_signups;
create trigger guard_junior_age before insert or update of session_id, player_id on public.junior_session_signups
  for each row execute function public.guard_junior_age();
drop trigger if exists guard_junior_age on public.junior_dropins;
create trigger guard_junior_age before insert or update of session_id, player_id on public.junior_dropins
  for each row execute function public.guard_junior_age();
drop trigger if exists guard_junior_age on public.registrations;
create trigger guard_junior_age before insert or update of clinic_id, player_id on public.registrations
  for each row execute function public.guard_junior_age();
drop trigger if exists guard_junior_age on public.late_requests;
create trigger guard_junior_age before insert or update of clinic_id, player_id on public.late_requests
  for each row execute function public.guard_junior_age();

-- 5. ----------------------------------------------------------------------
-- Her Add asks this first; outside the ages, the laptop asks her to confirm.
-- The age is New York's, as the check.
create or replace function public.admin_junior_age_check(p_session uuid, p_child uuid)
returns table (fits boolean, age int, age_guidance text, program_name text)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select public.junior_age_fits(g.age_guidance, p.date_of_birth),
           extract(year from age((now() at time zone 'America/New_York')::date, p.date_of_birth))::int,
           g.age_guidance, g.name
      from public.junior_sessions j
      join public.junior_programs g on g.id = j.program_id
      join public.players p on p.id = p_child and p.kind = 'junior'
     where j.id = p_session;
end;
$$;
revoke all on function public.admin_junior_age_check(uuid, uuid) from public, anon, authenticated;
grant execute on function public.admin_junior_age_check(uuid, uuid) to authenticated;
