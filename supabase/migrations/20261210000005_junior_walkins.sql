-- 20261210000005_junior_walkins.sql
--
-- Juniors phase 3, part 2: walk-ins. Tara's spec, section 05: "Add Walk-In ->
-- Select existing child OR enter child name, parent name and parent phone ->
-- Record attendance. Include an optional note. A child can be recorded
-- without the parent completing signup courtside. New walk-ins go to Tara's
-- Action Needed list as Payment follow-up needed ... Link captured attendance
-- to the eventual child profile without duplicating the attendance or
-- charge." The money side, question 194 (John, 2026-12-10, "yes"): a child
-- already in the app shows up for Tara as a drop-in at the drop-in price and
-- she charges it like any drop-in; a child not in the app waits on Action
-- Needed until she links it to the child, and then it becomes that drop-in.
--
-- 1. junior_walkins: one row per walk-in, kept forever (removed_at, hard
--    rule 4). player_id is the child once known; dropin_id the drop-in that
--    carries the attendance and the fee. A child signed up for the session
--    needs no drop-in: the session already covers the class.
-- 2. pro_add_walkin(): a pro (or Tara) on today's class. An existing child
--    becomes an approved drop-in at once, priced as a parent's own request
--    is (family_is_member, the session's drop-in prices); a drop-in the
--    parent had already asked for that day is approved rather than doubled.
--    Capacity never blocks staff (decision 4). Pros never set a price: the
--    session's own is used. A pro does not overrule Tara: a child she
--    declined for that date is refused (question 195), and a child outside
--    the program's ages is hers alone to add (decision 0065, the
--    guard_junior_age trigger).
-- 3. pro_walkin_children(): the children a pro may pick from, by name.
-- 4. admin_junior_walkins() / admin_link_walkin() / admin_remove_walkin():
--    Tara's Action Needed card, "Payment follow-up needed".
-- 5. pro_junior_week(): a walk-in not yet linked shows on the class as
--    'walkin' with the name and phone the pro typed. A linked or existing
--    child already shows as the drop-in (or the session) it became.

-- ----------------------------------------------------------------- 1 ----
create table public.junior_walkins (
  id           uuid primary key default gen_random_uuid(),
  session_id   uuid not null references public.junior_sessions(id) on delete restrict,
  class_date   date not null,
  player_id    uuid references public.players(id) on delete restrict,
  dropin_id    uuid references public.junior_dropins(id) on delete restrict,
  child_first_name text not null check (length(child_first_name) between 1 and 60
                                        and child_first_name = btrim(child_first_name)
                                        and child_first_name !~ '[[:cntrl:]]'),
  child_last_name  text not null check (length(child_last_name) between 1 and 60
                                        and child_last_name = btrim(child_last_name)
                                        and child_last_name !~ '[[:cntrl:]]'),
  parent_name  text not null default '' check (length(parent_name) <= 120 and parent_name !~ '[[:cntrl:]]'),
  parent_phone text not null default '' check (length(parent_phone) <= 40 and parent_phone !~ '[[:cntrl:]]'),
  note         text not null default '' check (length(note) <= 280),
  added_by     uuid references public.accounts(id) on delete set null,
  added_at     timestamptz not null default now(),
  linked_by    uuid references public.accounts(id) on delete set null,
  linked_at    timestamptz,
  removed_by   uuid references public.accounts(id) on delete set null,
  removed_at   timestamptz,
  constraint junior_walkin_new_child_has_a_parent
    check (player_id is not null or (parent_name <> '' and parent_phone <> ''))
);
-- A second tap courtside (a lost response, a retry) must not add the same
-- new child twice to one class.
create unique index junior_walkins_one_live_name
  on public.junior_walkins (session_id, class_date, lower(child_first_name), lower(child_last_name))
  where player_id is null and removed_at is null;
-- A known child once per class, by the child, not the name: two children
-- may share one (the sql-auditor, 2026-12-10).
create unique index junior_walkins_one_live_child
  on public.junior_walkins (session_id, class_date, player_id)
  where player_id is not null and removed_at is null;
create index junior_walkins_waiting on public.junior_walkins (added_at) where player_id is null and removed_at is null;
alter table public.junior_walkins enable row level security;
-- No client reads or writes it: the functions below are the only doors
-- (hard rule 11: revoke what the defaults granted).
revoke all on table public.junior_walkins from public, anon, authenticated;
comment on table public.junior_walkins is
  'A child who came to a juniors class without booking, added by a pro or Tara (spec 05, question 194). player_id once known; dropin_id carries the attendance and the fee.';

-- ----------------------------------------------------------------- 2 ----
-- Internal: the drop-in a known child's walk-in rides on. An approved one is
-- reused, a requested one approved, otherwise one is made at the session's
-- drop-in price. Null when the child is signed up for the session (covered).
create function public.junior_walkin_dropin(p_session uuid, p_date date, p_child uuid)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  c public.players;
  j public.junior_sessions;
  m boolean;
  v_id uuid;
begin
  select * into c from public.players where id = p_child and kind = 'junior' and is_active;
  if not found then
    raise exception 'child_not_found' using errcode = 'P0002';
  end if;
  if exists (select 1 from public.junior_session_signups s
              where s.session_id = p_session and s.player_id = p_child and s.status = 'in') then
    return null;
  end if;
  select * into j from public.junior_sessions where id = p_session;
  -- Tara said no to this child on this date: a pro does not overrule her
  -- (the sql-auditor, 2026-12-10; question 195). Tara herself may.
  if not public.is_admin() and exists (
       select 1 from public.junior_dropins x
        where x.session_id = p_session and x.player_id = p_child and x.class_date = p_date
          and x.status = 'declined')
     and not exists (
       select 1 from public.junior_dropins x
        where x.session_id = p_session and x.player_id = p_child and x.class_date = p_date
          and x.status in ('approved', 'requested')) then
    raise exception 'dropin_declined' using errcode = 'P0001';
  end if;
  m := public.family_is_member(c.account_id);
  -- Twice at most: a second pro (or a parent's request) can take the one
  -- live row between the look and the insert; the second pass finds it.
  for i in 1..2 loop
    select x.id into v_id from public.junior_dropins x
     where x.session_id = p_session and x.player_id = p_child and x.class_date = p_date
       and x.status in ('approved', 'requested')
     for update;
    if found then
      update public.junior_dropins x
         set status = 'approved', decided_at = now(), decided_by = auth.uid()
       where x.id = v_id and x.status = 'requested';
      return v_id;
    end if;
    insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member,
                                       price_cents, decided_at, decided_by)
    values (p_session, p_child, c.account_id, p_date, 'approved', m,
            case when m then j.dropin_member_price_cents else j.dropin_nonmember_price_cents end,
            now(), auth.uid())
    on conflict (session_id, player_id, class_date) where status in ('requested', 'approved') do nothing
    returning id into v_id;
    if v_id is not null then
      return v_id;
    end if;
  end loop;
  raise exception 'try_again' using errcode = 'P0001';
end;
$$;

create function public.pro_add_walkin(p_session uuid, p_date date, p_child uuid default null,
                                      p_child_first text default null, p_child_last text default null,
                                      p_parent_name text default null, p_parent_phone text default null,
                                      p_note text default null)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  c public.players;
  v_first  text := btrim(coalesce(p_child_first, ''), E' \t\r\n');
  v_last   text := btrim(coalesce(p_child_last, ''), E' \t\r\n');
  v_parent text := btrim(coalesce(p_parent_name, ''), E' \t\r\n');
  v_phone  text := btrim(coalesce(p_parent_phone, ''), E' \t\r\n');
  v_note   text := btrim(coalesce(p_note, ''), E' \t\r\n');
  v_dropin uuid;
  v_id uuid;
begin
  if not (public.is_pro() or public.is_admin()) then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  -- The session's lock, as a parent's request and Tara's charge take it.
  perform 1 from public.junior_sessions j where j.id = p_session and j.status = 'published' for share;
  if not found then
    raise exception 'not_today' using errcode = 'P0001';
  end if;
  -- Today's class, as every pro mark is (decision 0068).
  if p_date is null or p_date <> public.new_york_date(now())
     or not public.junior_is_class_date(p_session, p_date) then
    raise exception 'not_today' using errcode = 'P0001';
  end if;
  if length(v_note) > 280 then
    raise exception 'note_too_long' using errcode = '22023';
  end if;

  if p_child is not null then
    select * into c from public.players where id = p_child and kind = 'junior' and is_active;
    if not found then
      raise exception 'child_not_found' using errcode = 'P0002';
    end if;
    v_dropin := public.junior_walkin_dropin(p_session, p_date, p_child);
    insert into public.junior_walkins (session_id, class_date, player_id, dropin_id,
                                       child_first_name, child_last_name, note, added_by, linked_by, linked_at)
    values (p_session, p_date, p_child, v_dropin, c.first_name, c.last_name, v_note, auth.uid(), auth.uid(), now())
    on conflict (session_id, class_date, player_id) where player_id is not null and removed_at is null
      do nothing
    returning id into v_id;
    if v_id is null then
      select w.id into v_id from public.junior_walkins w
       where w.session_id = p_session and w.class_date = p_date and w.player_id = p_child and w.removed_at is null;
    end if;
    return v_id;
  end if;

  if v_first = '' or v_last = '' then
    raise exception 'name_required' using errcode = 'P0001';
  end if;
  if length(v_first) > 60 or length(v_last) > 60 then
    raise exception 'name_too_long' using errcode = 'P0001';
  end if;
  if v_parent = '' or v_phone = '' then
    raise exception 'parent_required' using errcode = 'P0001';
  end if;
  if length(v_parent) > 120 or length(v_phone) > 40 then
    raise exception 'name_too_long' using errcode = 'P0001';
  end if;
  insert into public.junior_walkins (session_id, class_date, child_first_name, child_last_name,
                                     parent_name, parent_phone, note, added_by)
  values (p_session, p_date, v_first, v_last, v_parent, v_phone, v_note, auth.uid())
  on conflict (session_id, class_date, lower(child_first_name), lower(child_last_name))
    where player_id is null and removed_at is null
    do nothing
  returning id into v_id;
  if v_id is null then
    raise exception 'walkin_already_added' using errcode = 'P0001';
  end if;
  return v_id;
end;
$$;
comment on function public.pro_add_walkin(uuid, date, uuid, text, text, text, text, text) is
  'A pro or Tara adds a walk-in to today''s juniors class: a known child becomes an approved drop-in at the session''s drop-in price; a new one waits for Tara (spec 05, question 194).';

-- ----------------------------------------------------------------- 3 ----
create function public.pro_walkin_children(p_query text)
returns table (child_id uuid, first_name text, last_name text, age int,
               parent_first_name text, parent_last_name text)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  q text := btrim(coalesce(p_query, ''));
begin
  if not (public.is_pro() or public.is_admin()) then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  if length(q) < 2 then
    return;
  end if;
  return query
    select p.id, p.first_name, p.last_name, public.player_age(p.date_of_birth),
           a.first_name, a.last_name
      from public.players p
      join public.accounts a on a.id = p.account_id and a.deleted_at is null
     where p.kind = 'junior' and p.is_active
       and (p.first_name || ' ' || p.last_name) ilike '%' || replace(replace(replace(q, '\', '\\'), '%', '\%'), '_', '\_') || '%'
     order by p.last_name, p.first_name, p.id
     limit 20;
end;
$$;
comment on function public.pro_walkin_children(text) is
  'The children a pro can pick for a walk-in, by name: name, age and parent only (spec 05).';

-- ----------------------------------------------------------------- 4 ----
create function public.admin_junior_walkins()
returns table (walkin_id uuid, session_id uuid, program_name text, class_date date, starts_at timestamptz,
               child_first_name text, child_last_name text, parent_name text, parent_phone text,
               note text, added_by_name text, added_at timestamptz)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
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
     order by w.class_date, w.added_at, w.id;
end;
$$;

create function public.admin_link_walkin(p_walkin uuid, p_child uuid)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  w public.junior_walkins;
  v_dropin uuid;
begin
  perform public.require_admin();
  select * into w from public.junior_walkins where id = p_walkin for update;
  if not found or w.removed_at is not null then
    raise exception 'walkin_not_found' using errcode = 'P0002';
  end if;
  -- Linked once, never twice (spec 05): someone got there first.
  if w.player_id is not null then
    raise exception 'walkin_already_linked' using errcode = 'P0001';
  end if;
  perform 1 from public.junior_sessions j where j.id = w.session_id for share;
  if exists (select 1 from public.junior_walkins x
              where x.session_id = w.session_id and x.class_date = w.class_date
                and x.player_id = p_child and x.removed_at is null) then
    raise exception 'walkin_already_added' using errcode = 'P0001';
  end if;
  v_dropin := public.junior_walkin_dropin(w.session_id, w.class_date, p_child);
  update public.junior_walkins
     set player_id = p_child, dropin_id = v_dropin, linked_by = auth.uid(), linked_at = now()
   where id = p_walkin and player_id is null and removed_at is null;
  return v_dropin;
end;
$$;

create function public.admin_remove_walkin(p_walkin uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  -- Only one still waiting: a linked one is a drop-in, canceled as any is.
  update public.junior_walkins set removed_at = now(), removed_by = auth.uid()
   where id = p_walkin and player_id is null and removed_at is null;
  if not found then
    raise exception 'walkin_not_found' using errcode = 'P0002';
  end if;
end;
$$;

-- ----------------------------------------------------------------- 5 ----
-- pro_junior_week, 20261210000001's body with one more kind of row.
create or replace function public.pro_junior_week()
returns table (session_id uuid, program_name text, session_title text, class_date date,
               starts_at timestamptz, ends_at timestamptz,
               kind text, row_id uuid, child_id uuid, first_name text, last_name text, age int,
               parent_first_name text, parent_last_name text, parent_phone text,
               absent boolean, no_show boolean)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_today date := public.new_york_date(now());
begin
  perform public.require_pro();
  return query
    with classes as (
      select j.id as sid, g.name as pname, j.title, d::date as cdate,
             public.junior_class_starts_at(j.id, d::date) as s_at,
             public.junior_class_ends_at(j.id, d::date) as e_at
        from public.junior_sessions j
        join public.junior_programs g on g.id = j.program_id
        cross join lateral public.junior_session_dates(j.id) d
       where j.status = 'published'
         and d between v_today and v_today + 6
    ),
    kids as (
      -- 'session': signed up for the session.
      select c.sid, c.cdate, 'session'::text as k, s.id as rid, s.player_id as pid, s.account_id as aid,
             exists (select 1 from public.junior_session_absences x
                      where x.signup_id = s.id and x.class_date = c.cdate) as abs,
             coalesce((select x.no_show from public.junior_session_no_shows x
                        where x.signup_id = s.id and x.class_date = c.cdate), false) as ns
        from classes c
        join public.junior_session_signups s on s.session_id = c.sid and s.status = 'in'
      union all
      -- 'dropin' approved, 'requested' pending. Declined dates are not the
      -- pros' concern.
      select c.sid, c.cdate,
             case x.status when 'approved' then 'dropin' else x.status end,
             x.id, x.player_id, x.account_id, false, x.no_show
        from classes c
        join public.junior_dropins x on x.session_id = c.sid and x.class_date = c.cdate
                                    and x.status in ('approved', 'requested')
      union all
      -- 'canceled': an approved drop-in taken back, unless the child is
      -- on that class again by a sign-up or another drop-in.
      select c.sid, c.cdate, 'canceled', x.id, x.player_id, x.account_id, false, false
        from classes c
        join public.junior_dropins x on x.session_id = c.sid and x.class_date = c.cdate
                                    and x.status = 'canceled' and x.decided_at is not null
       where not exists (select 1 from public.junior_session_signups s
                          where s.session_id = c.sid and s.player_id = x.player_id and s.status = 'in')
         and not exists (select 1 from public.junior_dropins y
                          where y.session_id = c.sid and y.class_date = c.cdate
                            and y.player_id = x.player_id and y.status in ('approved', 'requested'))
    )
    select u.o_sid, u.o_pname, u.o_title, u.o_cdate, u.o_s_at, u.o_e_at, u.o_kind, u.o_rid, u.o_child,
           u.o_first, u.o_last, u.o_age, u.o_pfirst, u.o_plast, u.o_phone, u.o_abs, u.o_ns
      from (
    select c.sid as o_sid, c.pname as o_pname, c.title as o_title, c.cdate as o_cdate, c.s_at as o_s_at,
           c.e_at as o_e_at, k.k as o_kind, k.rid as o_rid, p.id as o_child, p.first_name as o_first,
           p.last_name as o_last, public.player_age(p.date_of_birth) as o_age,
           a.first_name as o_pfirst, a.last_name as o_plast, a.phone as o_phone,
           k.abs as o_abs, k.ns as o_ns
      from classes c
      left join kids k on k.sid = c.sid and k.cdate = c.cdate
      left join public.players p  on p.id = k.pid
      left join public.accounts a on a.id = k.aid
    union all
    -- 'walkin' (20261210000005): a child not yet in the app, as the pro
    -- typed them; the parent's name in parent_first_name.
    select c.sid, c.pname, c.title, c.cdate, c.s_at, c.e_at,
           'walkin', w.id, null::uuid, w.child_first_name, w.child_last_name, null::int,
           w.parent_name, ''::text, w.parent_phone, false, false
      from classes c
      join public.junior_walkins w on w.session_id = c.sid and w.class_date = c.cdate
                                  and w.player_id is null and w.removed_at is null
      ) u
     order by u.o_s_at, u.o_pname, u.o_sid,
              array_position(array['session', 'dropin', 'walkin', 'requested', 'canceled'], u.o_kind),
              u.o_last, u.o_first, u.o_rid;
end;
$$;

-- ------------------------------------------------------------- grants ----
revoke all on function public.junior_walkin_dropin(uuid, date, uuid) from public, anon, authenticated;
revoke all on function public.pro_add_walkin(uuid, date, uuid, text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.pro_walkin_children(text) from public, anon, authenticated;
revoke all on function public.admin_junior_walkins() from public, anon, authenticated;
revoke all on function public.admin_link_walkin(uuid, uuid) from public, anon, authenticated;
revoke all on function public.admin_remove_walkin(uuid) from public, anon, authenticated;
grant execute on function public.pro_add_walkin(uuid, date, uuid, text, text, text, text, text) to authenticated;
grant execute on function public.pro_walkin_children(text) to authenticated;
grant execute on function public.admin_junior_walkins() to authenticated;
grant execute on function public.admin_link_walkin(uuid, uuid) to authenticated;
grant execute on function public.admin_remove_walkin(uuid) to authenticated;
