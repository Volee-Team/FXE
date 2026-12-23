-- The app offered a pro Late cancel on a child on an Elite day, took a note,
-- then said "That just changed." Nothing had. pro_week now says who is a
-- child ('adult' or 'junior', last column) so the app can leave the button
-- out, and the refusal is not_authorized, which the shipped apps already show
-- as "Only Tara can change this."

drop function public.pro_week();
create function public.pro_week()
returns table (clinic_id uuid, clinic_name text, starts_at timestamptz, ends_at timestamptz,
               registration_id uuid, first_name text, last_name text, court_number smallint,
               no_show boolean, late_cancel boolean,
               adult_rating numeric,                                                       -- 0066
               is_member boolean,                                                          -- 2026-12-10
               kind text)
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
           p.is_member,                                                                    -- 2026-12-10
           p.kind::text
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

revoke all on function public.pro_week() from public, anon, authenticated;
grant execute on function public.pro_week() to authenticated;

create or replace function public.pro_mark_late_cancel(p_registration uuid, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_clinic uuid;
begin
  v_clinic := public.require_pro_today(p_registration);
  -- A child's late cancel is Tara's (20261211000001).
  if exists (select 1 from public.registrations r join public.players p on p.id = r.player_id
              where r.id = p_registration and p.kind <> 'adult') then
    raise exception 'not_authorized' using errcode = '42501';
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
