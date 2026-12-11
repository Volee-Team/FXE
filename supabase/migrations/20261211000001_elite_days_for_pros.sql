-- 20261211000001_elite_days_for_pros.sql
--
-- Launch checklist J10: pros see the children on an Elite day (a juniors
-- clinic), with the court, the 105 rounds and Came / No-show they already
-- have for adults. Decision 0061 kept children off a pro's screens until
-- phase 3; decision 0068 showed the session classes and left the clinics
-- hidden behind five guards that move together. This moves all of them at
-- once, so a pro never sees a child they cannot seat or mark:
--
--   pro_week, pro_today    the child's row in the clinic (was: the clinic only)
--   clinic_round_people    the child in the people a pro can seat
--   clinic_rounds          the seated child's name
--   admin_set_round_court  a pro may seat the child
--   pro_assign_court       a pro may set the child's court
--   require_pro_today      Came / No-show (pro_set_no_show) reaches the child
--
-- A late cancel does not: pro_mark_late_cancel keeps the child out with the
-- same one word, not_today. J10 names Came / No-show, as decision 0068 gave
-- pros on a session child; a late cancel takes the child off the roster and
-- bills the family the full fee, and that is Tara's (the sql-auditor,
-- 2026-12-11).
--
-- What a pro sees of a child is what they see of an adult: name, court,
-- Came / No-show, rating (none for a child) and member status (a child's is
-- the family's, kept by trigger since 20261203000002). No age, no phone:
-- the session rows carry those (pro_junior_week); an Elite day is Tara's
-- invitation-only clinic, and she has both on her roster.
--
-- Each body is its latest definition (pro_week and pro_today from
-- 20261210000004, the rest from 20261118000002) with only the child guard
-- removed. Same signatures, so CREATE OR REPLACE keeps every grant as it was
-- (pinned by grants_are_explicit and pro_role r4). The other per-kind
-- guards stay: set_my_gender, request_level_approval and the waivers are
-- the adult's.

create or replace function public.pro_week()
returns table (clinic_id uuid, clinic_name text, starts_at timestamptz, ends_at timestamptz,
               registration_id uuid, first_name text, last_name text, court_number smallint,
               no_show boolean, late_cancel boolean,
               adult_rating numeric,                                                       -- 0066
               is_member boolean)                                                          -- 2026-12-10
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_pro();
  -- pro_today's columns exactly (decision 0025: the column list is the
  -- contract), for today and the six New York days after it.
  return query
    select c.id, c.name, c.starts_at, c.ends_at,
           r.id, p.first_name, p.last_name, r.court_number, r.no_show, r.late_cancel,
           p.adult_rating,                                                                 -- 0066
           p.is_member                                                                     -- 2026-12-10
      from public.clinics c
      left join (public.registrations r
                 join public.players p on p.id = r.player_id)
             on r.clinic_id = c.id and r.status = 'in'
     where c.status = 'published'
       and public.new_york_date(c.starts_at) between public.new_york_date(now())
                                                 and public.new_york_date(now()) + 6
     order by c.starts_at, c.id, r.court_number nulls last, p.last_name, p.first_name, r.id;
end;
$$;

create or replace function public.pro_today()
returns table (clinic_id uuid, clinic_name text, starts_at timestamptz, ends_at timestamptz,
               registration_id uuid, first_name text, last_name text, court_number smallint,
               no_show boolean, late_cancel boolean,
               adult_rating numeric,                                                       -- 0066
               is_member boolean)                                                          -- 2026-12-10
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_pro();
  return query
    select c.id, c.name, c.starts_at, c.ends_at,
           r.id, p.first_name, p.last_name, r.court_number, r.no_show, r.late_cancel,
           p.adult_rating,                                                                 -- 0066
           p.is_member                                                                     -- 2026-12-10
      from public.clinics c
      left join (public.registrations r
                 join public.players p on p.id = r.player_id)
             on r.clinic_id = c.id and r.status = 'in'
     where c.status = 'published'
       and public.new_york_date(c.starts_at) = public.new_york_date(now())
     order by c.starts_at, c.id, r.court_number nulls last, p.last_name, p.first_name, r.id;
end;
$$;

CREATE OR REPLACE FUNCTION public.clinic_round_people(p_clinic uuid)
 RETURNS TABLE(person_id uuid, first_name text, last_name text, is_guest boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c public.clinics;
begin
  if not public.is_admin() then
    perform public.require_pro();
    select * into c from public.clinics where id = p_clinic;
    -- One answer for anything outside the week, as clinic_rounds.
    if not found or c.status <> 'published'
       or public.new_york_date(c.starts_at) not between public.new_york_date(now())
                                                    and public.new_york_date(now()) + 6 then
      raise exception 'not_this_week' using errcode = 'P0001';
    end if;
    -- Rounds are a 105 thing: a pro's other clinics already show their
    -- players (pro_week), never their guests, so this is no wider than that.
    if not public.is_105(c.name, c.category) then
      raise exception 'not_105' using errcode = 'P0001';
    end if;
  end if;
  return query
    select r.id, p.first_name, p.last_name, false
      from public.registrations r
      join public.players p on p.id = r.player_id
     where r.clinic_id = p_clinic and r.status = 'in'
    union all
    select g.id, g.first_name, g.last_name, true
      from public.clinic_guests g
     where g.clinic_id = p_clinic and g.removed_at is null
    order by 3, 2, 1;
end;
$function$;

CREATE OR REPLACE FUNCTION public.clinic_rounds(p_clinic uuid)
 RETURNS TABLE(round_number smallint, court_number smallint, side smallint, slot smallint, person_id uuid, first_name text, last_name text, is_guest boolean, gone boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c public.clinics;
begin
  if not public.is_admin() then
    perform public.require_pro();
    select * into c from public.clinics where id = p_clinic;
    -- One answer for anything outside the week, as pro_assign_court.
    if not found or c.status <> 'published'
       or public.new_york_date(c.starts_at) not between public.new_york_date(now())
                                                    and public.new_york_date(now()) + 6 then
      raise exception 'not_this_week' using errcode = 'P0001';
    end if;
  end if;
  return query
    select s.round_number, s.court_number, s.side, s.slot,
           coalesce(s.registration_id, s.guest_id),
           coalesce(p.first_name, g.first_name), coalesce(p.last_name, g.last_name),
           s.guest_id is not null,
           case when s.registration_id is not null then r.status <> 'in'
                else g.removed_at is not null end
      from public.clinic_round_spots s
      left join public.registrations r on r.id = s.registration_id
      left join public.players p on p.id = r.player_id
      left join public.clinic_guests g on g.id = s.guest_id
     where s.clinic_id = p_clinic
     order by s.round_number, s.court_number, s.side, s.slot;
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_set_round_court(p_clinic uuid, p_round integer, p_court integer, p_people uuid[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c public.clinics;
  i integer;
  v_id uuid;
  v_reg uuid;
  v_guest uuid;
  v_admin boolean := public.is_admin();
begin
  -- Tara, or a pro (decision 0056); a pro's clinic is checked below.
  if not v_admin then
    perform public.require_pro();
  end if;
  if p_round is null or p_round not between 1 and 3 then
    raise exception 'invalid_round' using errcode = 'P0001';
  end if;
  if p_court is null or p_court not between 1 and 5 then
    raise exception 'invalid_court' using errcode = 'P0001';
  end if;
  if p_people is null or cardinality(p_people) <> 6 or array_ndims(p_people) <> 1 then
    raise exception 'invalid_people' using errcode = 'P0001';
  end if;
  if (select count(*) from unnest(p_people) x where x is not null)
     <> (select count(distinct x) from unnest(p_people) x where x is not null) then
    raise exception 'already_in_round' using errcode = 'P0001';
  end if;
  -- The clinic's lock: two devices saving the same court (hers, or hers and
  -- a pro's) are one after the other, and nobody leaves the clinic halfway
  -- through.
  select * into c from public.clinics where id = p_clinic for update;
  if not found then
    if v_admin then
      raise exception 'clinic_not_found' using errcode = 'P0002';
    end if;
    raise exception 'not_this_week' using errcode = 'P0001';
  end if;
  -- A pro: one answer for anything outside the week, as clinic_rounds and
  -- pro_assign_court.
  if not v_admin
     and (c.status <> 'published'
          or public.new_york_date(c.starts_at) not between public.new_york_date(now())
                                                       and public.new_york_date(now()) + 6) then
    raise exception 'not_this_week' using errcode = 'P0001';
  end if;
  if not public.is_105(c.name, c.category) then
    raise exception 'not_105' using errcode = 'P0001';
  end if;
  if c.status = 'canceled' then
    raise exception 'clinic_canceled' using errcode = 'P0001';
  end if;

  delete from public.clinic_round_spots
   where clinic_id = p_clinic and round_number = p_round and court_number = p_court;

  for i in 1..6 loop
    v_id := p_people[i];
    continue when v_id is null;
    v_reg := null; v_guest := null;
    select r.id into v_reg from public.registrations r
     where r.id = v_id and r.clinic_id = p_clinic and r.status = 'in';
    if v_reg is null then
      select id into v_guest from public.clinic_guests
       where id = v_id and clinic_id = p_clinic and removed_at is null;
    end if;
    if v_reg is null and v_guest is null then
      raise exception 'not_in_clinic' using errcode = 'P0001';
    end if;
    -- On another court of this round: moved here.
    delete from public.clinic_round_spots
     where clinic_id = p_clinic and round_number = p_round
       and (registration_id = v_reg or guest_id = v_guest);
    insert into public.clinic_round_spots
      (clinic_id, round_number, court_number, side, slot, registration_id, guest_id)
    values (p_clinic, p_round, p_court, ((i - 1) / 3) + 1, ((i - 1) % 3) + 1, v_reg, v_guest);
  end loop;
end;
$function$;

CREATE OR REPLACE FUNCTION public.pro_assign_court(p_registration uuid, p_court smallint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_clinic uuid;
  c        public.clinics;
begin
  perform public.require_pro();
  if p_court is not null and p_court not between 1 and 5 then
    raise exception 'invalid_court' using errcode = 'P0001';
  end if;
  -- Every refusal reads the same, so a pro learns nothing about a row outside
  -- the week's You're In! lists (not even that it exists).
  select r.clinic_id into v_clinic from public.registrations r
   where r.id = p_registration and r.status = 'in';
  if not found then
    raise exception 'not_this_week' using errcode = 'P0001';
  end if;
  select * into c from public.clinics where id = v_clinic for share;
  if c.status <> 'published'
     or public.new_york_date(c.starts_at) not between public.new_york_date(now())
                                                  and public.new_york_date(now()) + 6 then
    raise exception 'not_this_week' using errcode = 'P0001';
  end if;
  update public.registrations set court_number = p_court
   where id = p_registration and status = 'in';
  if not found then
    raise exception 'not_this_week' using errcode = 'P0001';
  end if;
end;
$function$;

CREATE OR REPLACE FUNCTION public.require_pro_today(p_registration uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_clinic uuid;
  c        public.clinics;
begin
  perform public.require_pro();
  select r.clinic_id into v_clinic from public.registrations r
   where r.id = p_registration;
  if not found then
    raise exception 'not_today' using errcode = 'P0001';
  end if;
  select * into c from public.clinics where id = v_clinic for share;
  if public.new_york_date(c.starts_at) <> public.new_york_date(now()) then
    raise exception 'not_today' using errcode = 'P0001';
  end if;
  if c.status = 'canceled' then
    raise exception 'clinic_canceled' using errcode = 'P0001';
  end if;
  if c.status <> 'published' then
    raise exception 'not_today' using errcode = 'P0001';
  end if;
  if public.pro_clinic_locked(v_clinic) then
    raise exception 'clinic_locked' using errcode = 'P0001';
  end if;
  return v_clinic;
end;
$function$;

create or replace function public.pro_mark_late_cancel(p_registration uuid, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_clinic uuid;
begin
  v_clinic := public.require_pro_today(p_registration);
  -- A child's late cancel is Tara's (20261211000001): the same answer.
  if exists (select 1 from public.registrations r join public.players p on p.id = r.player_id
              where r.id = p_registration and p.kind <> 'adult') then
    raise exception 'not_today' using errcode = 'P0001';
  end if;
  begin
    perform public.registration_mark_late_cancel(p_registration, p_note);
  exception when others then
    if sqlerrm = 'charged_refund_first' then
      raise exception 'clinic_locked' using errcode = 'P0001';
    end if;
    raise;
  end;
  if public.pro_clinic_locked(v_clinic) then
    raise exception 'clinic_locked' using errcode = 'P0001';
  end if;
end;
$$;
