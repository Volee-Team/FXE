-- A walk-in child who never signed up: the names, the parent's phone and the
-- note go once the season is over; the row, and so the class count, stays
-- (decision 0072 point 9, question 217).
--
-- When a season ends. No table says "season": Tara makes one session per
-- weekday, and one season's end days apart (the winter ones end February 22 to
-- 27, 2027). So it is the later reading: the last class of the walk-in's own
-- session and of every published session running at the same time, and then
-- the end of that day in New York.
--
-- What it never touches: a walk-in linked to a player, one with a drop-in (the
-- only thing a walk-in's charge can hang on), and any season still running. A
-- walk-in Tara removed is cleared too: that child never signed up either.
--
-- purge_walkin_details() runs in the nightly retention job (backup.yml), like
-- the other purges. It erases for good. A cleared walk-in leaves Action Needed,
-- where a row with no name could not be followed up.

-- Null, not 'Deleted Player': one class may have two, and
-- junior_walkins_one_live_name allows a name once.
alter table public.junior_walkins alter column child_first_name drop not null;
alter table public.junior_walkins alter column child_last_name drop not null;
alter table public.junior_walkins
  drop constraint junior_walkin_new_child_has_a_parent,
  add constraint junior_walkin_new_child_has_a_parent
    check (player_id is not null or child_first_name is null or (parent_name <> '' and parent_phone <> '')),
  add constraint junior_walkin_cleared_whole
    check ((child_first_name is null) = (child_last_name is null)
           and (child_first_name is not null or (parent_name = '' and parent_phone = '' and note = '')));

create function public.purge_walkin_details()
returns integer
language plpgsql volatile security definer set search_path = public, pg_temp
as $$
declare
  n integer;
begin
  update public.junior_walkins w
     set child_first_name = null, child_last_name = null, parent_name = '', parent_phone = '', note = ''
   where w.player_id is null and w.dropin_id is null and w.child_first_name is not null
     and public.new_york_date(now()) > greatest(w.class_date, (
           select max(o.last_date)
             from public.junior_sessions j
             join public.junior_sessions o
               on o.id = j.id
               or (o.status = 'published' and o.first_date <= j.last_date and o.last_date >= j.first_date)
            where j.id = w.session_id));
  get diagnostics n = row_count;
  return n;
end;
$$;
comment on function public.purge_walkin_details() is
  'Nightly: clears the names, phone and note of walk-ins never linked to a player, once their season is over (decision 0072). The row stays.';
-- The retention job connects as postgres; no client calls this.
revoke all on function public.purge_walkin_details() from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_junior_walkins()
 RETURNS TABLE(walkin_id uuid, session_id uuid, program_name text, class_date date, starts_at timestamp with time zone, child_first_name text, child_last_name text, parent_name text, parent_phone text, note text, added_by_name text, added_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  perform public.require_admin();
  return query
    select w.id, w.session_id, g.name, w.class_date, public.junior_class_starts_at(w.session_id, w.class_date),
           w.child_first_name, w.child_last_name, w.parent_name, w.parent_phone, w.note,
           btrim(coalesce(a.first_name, '') || ' ' || coalesce(a.last_name, '')), w.added_at
      from public.junior_walkins w
      join public.junior_sessions j on j.id = w.session_id
      join public.junior_programs g on g.id = j.program_id
      left join public.accounts a on a.id = w.added_by
     where w.player_id is null and w.removed_at is null
       and w.child_first_name is not null                              -- 0072: not one already cleared
     order by w.class_date, w.added_at, w.id;
end;
$function$
;
revoke all on function public.admin_junior_walkins() from public, anon, authenticated;
grant execute on function public.admin_junior_walkins() to authenticated;
