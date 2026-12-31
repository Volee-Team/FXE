-- Tara, 2026-12-28: "Yellow Tuesday and Thursday - have the filter be age 8
-- (even tho it says age 10+)".
--
-- A program had one piece of text for two jobs: who fits (junior_age_range
-- reads it) and what a parent sees. Now age_guidance stays the rule and
-- shown_ages, when she fills it, is what a parent sees. Empty means the same
-- words as before, so no program changes until she writes one.
--
-- list_junior_programs and junior_programs_for_child, the two reads that show
-- a program's ages to a parent, answer in the same column (age_guidance), so
-- every app version already on a phone gets it. Their bodies are the ones on
-- main with only the lines marked 1228 changed. The versions carried over:
-- 20261207000002 (list_junior_programs) and 20261226000002 (the other).
--
-- A second function rather than a parameter on admin_save_junior_program: a
-- page opened before this sends the old call, and it must not wipe the words.

alter table public.junior_programs add column if not exists shown_ages text not null default '';
comment on column public.junior_programs.shown_ages is
  'What a parent reads as the program''s ages; empty shows age_guidance. Who fits is always age_guidance.';

create or replace function public.admin_set_program_shown_ages(p_id uuid, p_shown_ages text)
returns public.junior_programs
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v public.junior_programs;
begin
  perform public.require_admin();
  update public.junior_programs
     set shown_ages = left(btrim(coalesce(p_shown_ages, '')), 120), updated_at = now()
   where id = p_id
  returning * into v;
  if not found then
    raise exception 'program_not_found' using errcode = 'P0002';
  end if;
  return v;
end;
$$;
revoke all on function public.admin_set_program_shown_ages(uuid, text) from public, anon, authenticated;
grant execute on function public.admin_set_program_shown_ages(uuid, text) to authenticated;

CREATE OR REPLACE FUNCTION public.list_junior_programs()
 RETURNS TABLE(id uuid, name text, description text, age_guidance text, needs_approval boolean, sort_order integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  return query
    select g.id, g.name, g.description, coalesce(nullif(g.shown_ages, ''), g.age_guidance), g.needs_approval, g.sort_order   -- 1228
      from public.junior_programs g
     where g.active
     order by public.junior_program_rank(g.name), public.junior_program_day(g.name),   -- 0066
              g.sort_order, g.name;
end;
$function$;

CREATE OR REPLACE FUNCTION public.junior_programs_for_child(p_child uuid)
 RETURNS TABLE(id uuid, name text, description text, age_guidance text, needs_approval boolean, sort_order integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c public.players;
  ny date := (now() at time zone 'America/New_York')::date;
begin
  c := public.junior_own_child(p_child);
  return query
    select g.id, g.name, g.description, coalesce(nullif(g.shown_ages, ''), g.age_guidance),   -- 1228
           g.needs_approval and exists (select 1 from public.program_approvals a              -- 0073
                                         where a.player_id = c.id and a.program_id = g.id),   -- 0073
           g.sort_order
      from public.junior_programs g
     where g.active
       and (public.junior_age_fits(g.age_guidance, c.date_of_birth)
            or exists (select 1 from public.program_approvals a
                        where a.player_id = c.id and a.program_id = g.id
                          and a.status in ('requested', 'approved'))
            or exists (select 1 from public.junior_session_signups s
                         join public.junior_sessions j on j.id = s.session_id
                        where s.player_id = c.id and s.status in ('requested', 'in') and j.program_id = g.id   -- 0073
                          and now() < public.junior_class_ends_at(j.id, j.last_date))
            or exists (select 1 from public.junior_dropins d
                         join public.junior_sessions j on j.id = d.session_id
                        where d.player_id = c.id and d.status in ('requested', 'approved')
                          and j.program_id = g.id and d.class_date >= ny)
            or exists (select 1 from public.registrations r
                         join public.clinics k on k.id = r.clinic_id
                        where r.player_id = c.id and k.junior_program_id = g.id
                          and r.status in ('in', 'pool', 'response_needed') and k.ends_at > now()))
     order by public.junior_program_rank(g.name), public.junior_program_day(g.name),   -- 0066
              g.sort_order, g.name;
end;
$function$;

