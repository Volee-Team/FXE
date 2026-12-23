-- "Maria Alvarez" found nobody: the search looked at the first name alone and
-- the last name alone. It now looks at the two together, spaces tidied (a
-- phone keyboard adds one after a completed word).

create or replace function public.search_players(p_query text, p_include_inactive boolean default false)
returns table (
  id uuid, first_name text, last_name text, kind public.player_kind,
  age integer, adult_rating numeric, is_member boolean, is_active boolean,
  has_notes boolean, level_note text, waiver_accepted boolean,
  gender public.player_gender
)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select p.id, p.first_name, p.last_name, p.kind,
           public.player_age(p.date_of_birth), p.adult_rating,
           p.is_member, p.is_active,
           exists (select 1 from public.player_notes n
                    where n.player_id = p.id and n.body <> ''),
           p.level_note,
           public.waiver_accepted(p.account_id),
           p.gender
      from public.players p
     where (p_include_inactive or p.is_active)
       and (
         p_query is null or p_query = ''
         or p.first_name ilike '%' || p_query || '%'
         or p.last_name  ilike '%' || p_query || '%'
         or p.first_name || ' ' || p.last_name
              ilike '%' || regexp_replace(btrim(p_query), '\s+', ' ', 'g') || '%'
       )
     order by p.last_name, p.first_name;
end;
$$;
