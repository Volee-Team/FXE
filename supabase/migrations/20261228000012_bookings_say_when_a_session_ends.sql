-- Tara, 2026-12-28: parents who play want their children's clinics on Home.
--
-- my_junior_bookings had no dates for a session, so a finished one stayed in
-- the family's list for good and a one-day camp read "Mondays". first_date and
-- last_date are added at the end; the app and the site already out there read
-- columns by name and do not see them. Nothing else changes: the body is
-- 20261226000002's. Dropped first because the columns of a function's table cannot
-- be changed in place; both happen in this one transaction.

drop function public.my_junior_bookings();
create function public.my_junior_bookings()
returns table (kind text, id uuid, child_id uuid, child_first_name text,
               session_id uuid, program_name text, title text, weekday smallint,
               class_date date, start_time time, end_time time,
               status text, price_cents integer, paid boolean, cant_attend date[],
               first_date date, last_date date)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  return query
    select 'session'::text, s.id, p.id, p.first_name, j.id, g.name, j.title, j.weekday,
           null::date, j.start_time, j.end_time, s.status, s.price_cents, s.paid_at is not null,
           array(select a.class_date from public.junior_session_absences a where a.signup_id = s.id order by 1),
           j.first_date, j.last_date
      from public.junior_session_signups s
      join public.players p on p.id = s.player_id
      join public.junior_sessions j on j.id = s.session_id
      join public.junior_programs g on g.id = j.program_id
     where p.account_id = auth.uid() and p.kind = 'junior' and p.is_active
       and (s.status <> 'requested' or now() < public.junior_class_ends_at(j.id, j.last_date))   -- 0073
    union all
    select 'dropin'::text, d.id, p.id, p.first_name, j.id, g.name, j.title, j.weekday,
           d.class_date, j.start_time, j.end_time, d.status, d.price_cents, d.paid_at is not null,
           null::date[], j.first_date, j.last_date
      from public.junior_dropins d
      join public.players p on p.id = d.player_id
      join public.junior_sessions j on j.id = d.session_id
      join public.junior_programs g on g.id = j.program_id
     where p.account_id = auth.uid() and p.kind = 'junior' and p.is_active
     order by 3, 1, 10, 5;
end;
$$;

revoke all on function public.my_junior_bookings() from public, anon, authenticated;
grant execute on function public.my_junior_bookings() to authenticated;
