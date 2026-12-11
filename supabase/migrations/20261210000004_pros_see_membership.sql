-- 20261210000004_pros_see_membership.sql
--
-- Tara, 2026-12-10 (her "New update for app" text, item 1): "Pros should see
-- if players are members or nonmembers (along with rating)." pro_week and
-- pro_today gain is_member, the player's member status now
-- (players.is_member, hers to set: decision 5, 20260921000001), after
-- adult_rating, the same way 20261207000002 added the rating (decision
-- 0066). Not registrations.was_member: that is the price snapshot at sign-up,
-- and a pro asks who is a member, not what they were charged as.
--
-- A RETURNS TABLE function cannot change its columns in place, so each is
-- dropped and created again, then revoked from public and anon and granted
-- to authenticated (hard rule 11), exactly as before. The bodies are
-- 20261207000002's with the one column added. Apps before this decode the
-- rows by name and ignore the new column.

drop function public.pro_week();
create function public.pro_week()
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
      -- No child for a pro until phase 3 (decision 0061, 20261118000002):
      -- a juniors clinic shows, its children do not.
      left join (public.registrations r
                 join public.players p on p.id = r.player_id and p.kind = 'adult')
             on r.clinic_id = c.id and r.status = 'in'
     where c.status = 'published'
       and public.new_york_date(c.starts_at) between public.new_york_date(now())
                                                 and public.new_york_date(now()) + 6
     order by c.starts_at, c.id, r.court_number nulls last, p.last_name, p.first_name, r.id;
end;
$$;

drop function public.pro_today();
create function public.pro_today()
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
      -- No child for a pro until phase 3 (decision 0061, 20261118000002):
      -- a juniors clinic shows, its children do not.
      left join (public.registrations r
                 join public.players p on p.id = r.player_id and p.kind = 'adult')
             on r.clinic_id = c.id and r.status = 'in'
     where c.status = 'published'
       and public.new_york_date(c.starts_at) = public.new_york_date(now())
     order by c.starts_at, c.id, r.court_number nulls last, p.last_name, p.first_name, r.id;
end;
$$;

revoke all on function public.pro_week() from public, anon, authenticated;
revoke all on function public.pro_today() from public, anon, authenticated;
grant execute on function public.pro_week() to authenticated;
grant execute on function public.pro_today() to authenticated;
