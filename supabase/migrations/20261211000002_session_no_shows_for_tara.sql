-- 20261211000002_session_no_shows_for_tara.sql
--
-- Launch checklist J11 (decision 0068 §5): Tara's session roster lists
-- Can't Attend but not a pro's Came / No-show on a session child, kept in
-- junior_session_no_shows since 20261210000001. admin_junior_session_roster
-- gains no_shows, the class dates a pro marked the child No-show (a date set
-- back to Came is not listed; the row is kept, hard rule 4). No money moves:
-- a session is paid up front.
--
-- A RETURNS TABLE function cannot change its columns in place, so it is
-- dropped and created again with the new column last, then revoked from
-- public and anon and granted to authenticated (hard rule 11), as
-- 20261203000003 left it. The body is 20261203000003's with the one column
-- added. The web admin reads the rows by name.

drop function public.admin_junior_session_roster(uuid);
create function public.admin_junior_session_roster(p_session uuid)
returns table (signup_id uuid, child_id uuid, child_first_name text, child_last_name text, age int,
               parent_account_id uuid, parent_first_name text, parent_last_name text, parent_phone text,
               status text, source text, was_member boolean, price_cents integer, price_set_by_admin boolean,
               fee_state text, payment_id uuid, failure_code text, signed_up_at timestamptz, canceled_at timestamptz, cant_attend date[],
               no_shows date[])                                                             -- J11
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select s.id, p.id, p.first_name, p.last_name, public.player_age(p.date_of_birth),
           a.id, a.first_name, a.last_name, a.phone,
           s.status, s.source, s.was_member, s.price_cents, s.price_set_by_admin,
           public.junior_fee_state(s.id, null), f.id, f.failure_code, s.signed_up_at, s.canceled_at,
           array(select x.class_date from public.junior_session_absences x where x.signup_id = s.id order by 1),
           array(select n.class_date from public.junior_session_no_shows n                  -- J11
                  where n.signup_id = s.id and n.no_show order by 1)
      from public.junior_session_signups s
      join public.players p  on p.id = s.player_id
      join public.accounts a on a.id = s.account_id
      left join lateral (select x.id, x.failure_code from public.payments x
                          where x.junior_signup_id = s.id and x.kind <> 'refund'
                          order by x.created_at desc, x.id desc limit 1) f on true
     where s.session_id = p_session
     order by (s.status = 'canceled'), p.last_name, p.first_name, s.signed_up_at;
end;
$$;

revoke all on function public.admin_junior_session_roster(uuid) from public, anon, authenticated;
grant execute on function public.admin_junior_session_roster(uuid) to authenticated;
