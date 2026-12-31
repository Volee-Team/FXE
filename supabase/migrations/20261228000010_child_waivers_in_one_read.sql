-- 20261228000010_child_waivers_in_one_read.sql
--
-- Every child's waiver answer in one read, for Tara's Players list. The page
-- asked child_waiver_status once per child: 128 requests on 2026-12-28, each
-- time the list was drawn and again on every search, one more with each child
-- (found by scripts/size-check.sh). The answers are child_waiver_status's own;
-- that function stays, since the app and pages already open call it.

create or replace function public.admin_child_waivers()
returns table (player_id uuid, status text)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_version text;
begin
  perform public.require_admin();
  v_version := public.junior_waiver_version();
  return query
    select p.id,
           case when v_version is null then 'not_available'
                when exists (select 1 from public.junior_waiver_acceptances a
                              where a.player_id = p.id and a.version = v_version) then 'signed'
                else 'needed' end
      from public.players p
     where p.kind = 'junior'
     order by p.id;
end;
$$;
revoke all on function public.admin_child_waivers() from public, anon;
grant execute on function public.admin_child_waivers() to authenticated;
