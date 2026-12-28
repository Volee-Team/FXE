-- While a week-by-week session has no drop-in date open yet, a parent reads
-- "Drop-ins open Thursday at 8 AM for members and Friday at noon for everyone
-- else." (decision 0072 point 11, question 221; the gap decision 0071 left).
--
-- The apps are sent only the open dates, so they cannot tell "none open yet"
-- from "none left". One more column at the end says so; the words are in the
-- app and the members' site. App 1.1.2 does not read it.
--
-- The body is 20261226000002's (decision 0073: a sign-up can wait). Dropped first: a new column changes the return
-- type.

drop function public.junior_sessions_for_child(uuid);
create function public.junior_sessions_for_child(p_child uuid)
 RETURNS TABLE(session_id uuid, program_id uuid, program_name text, title text, weekday smallint, first_date date, last_date date, start_time time without time zone, end_time time without time zone, class_dates date[], days_off date[], price_cents integer, dropin_price_cents integer, signup_open boolean, signup_opens_at timestamp with time zone, dropins_open_at timestamp with time zone, needs_approval boolean, approval_status text, my_signup_id uuid, my_signup_status text, dropins_open_later boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c public.players;
  m boolean;
begin
  c := public.junior_own_child(p_child);
  m := public.family_is_member(c.account_id);
  return query
    select j.id, g.id, g.name, j.title, j.weekday, j.first_date, j.last_date, j.start_time, j.end_time,
           array(select x.d from public.junior_session_dates(j.id) x(d)                       -- 0071
                  where s.status = 'in'                                                       -- 0071, 0073
                     or coalesce(now() >= public.junior_dropin_opens_at(j.id, x.d, m), true)  -- 0071
                  order by x.d),                                                              -- 0071
           array(select k.skip_date from public.junior_session_skips k
                  where k.session_id = j.id and k.removed_at is null order by k.skip_date),
           case when m then j.member_price_cents else j.nonmember_price_cents end,
           case when m then j.dropin_member_price_cents else j.dropin_nonmember_price_cents end,
           j.signup_open,
           case when m then j.member_opens_at else j.public_opens_at end,
           j.public_opens_at,
           g.needs_approval,
           case when not g.needs_approval then                                                -- 0073
                  (select a.status from public.program_approvals a where a.player_id = p_child and a.program_id = g.id)
                when s.status = 'declined' then 'declined' else 'approved' end,               -- 0073
           s.id, s.status,
           -- 0072: classes to come, and none of them open to this family yet.
           j.dropins_by_week and s.status is distinct from 'in'
             and exists (select 1 from public.junior_session_dates(j.id) x(d)
                          where now() < public.junior_class_starts_at(j.id, x.d))
             and not exists (select 1 from public.junior_session_dates(j.id) x(d)
                              where now() < public.junior_class_starts_at(j.id, x.d)
                                and now() >= public.junior_dropin_opens_at(j.id, x.d, m))
      from public.junior_sessions j
      join public.junior_programs g on g.id = j.program_id
      -- 0073: waiting, in, or a no that still stands: at most one row.
      left join public.junior_session_signups s
             on s.session_id = j.id and s.player_id = p_child
            and (s.status in ('requested', 'in') or public.junior_no_stands(s.id))
     where j.status = 'published' and g.active
       and now() < public.junior_class_ends_at(j.id, j.last_date)
       and (public.junior_age_fits(g.age_guidance, c.date_of_birth)
            or public.junior_program_approved(p_child, g.id)
            or s.id is not null
            or exists (select 1 from public.junior_dropins d
                        where d.session_id = j.id and d.player_id = p_child
                          and d.status in ('requested', 'approved')))
     order by public.junior_program_rank(g.name), g.sort_order, j.weekday, j.first_date, j.id;
end;
$function$
;
revoke all on function public.junior_sessions_for_child(uuid) from public, anon, authenticated;
grant execute on function public.junior_sessions_for_child(uuid) to authenticated;
