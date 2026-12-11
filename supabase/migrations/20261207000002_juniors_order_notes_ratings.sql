-- Tara's juniors asks of 2026-12-06/07, after testing as a parent (decision 0066).
--
--   1. Programs in her order. Tara: "Should go Red, Orange, Rec, Junior elite,
--      Elite. In that order". Her programs are one per weekday and their own
--      order numbers had drifted (Red Dot 15, Orange Dot 30, Elite 15), so the
--      order is read from the ball in the name, then the weekday in the name,
--      then her order number, then the name. The 1.1.0 app and the site get it
--      the moment this is pushed: list_junior_programs keeps its columns.
--   2. A note with a request for approval. Tara: "have a box for parent to
--      write message - about the child's background - if they can be in
--      junior elite based on this feedback they write in box".
--      program_approvals.request_note; request_program_approval takes it as an
--      optional third argument (the 1.1.0 app's two-argument call still
--      works); admin_program_approvals returns it. Deleting the account clears
--      it, as delete_my_account clears a player's own notes.
--   3. Pros see ratings. Tara: "Can you also allow pros to see usta ratings on
--      everyone". pro_today and pro_week gain adult_rating (an adult's NTRP
--      rating; a child's is null). Decision 0025's column list widens by this
--      one column, still nothing financial.
--
-- Bodies are their latest versions (20261207000001, 20261118000001,
-- 20261118000002) with only the lines marked 0066 changed.

-- 1. ----------------------------------------------------------------------
-- The ball in the name: Red 1, Orange 2, Yellow or Recreational 3, Junior
-- Elite 4, Elite 5, anything else (camps) 6.
create or replace function public.junior_program_rank(p_name text)
returns int
language sql immutable set search_path = public, pg_temp
as $$
  select case
    when lower(p_name) ~ '\mred\M' then 1
    when lower(p_name) ~ '\morange\M' then 2
    when lower(p_name) ~ '\m(yellow|recreational|rec)\M' then 3
    when lower(p_name) ~ '\mjunior elite\M' then 4
    when lower(p_name) ~ '\melite\M' then 5
    else 6
  end;
$$;

-- The weekday in the name, Sunday first as the service week (decision 0001);
-- none is 8.
create or replace function public.junior_program_day(p_name text)
returns int
language sql immutable set search_path = public, pg_temp
as $$
  select coalesce((select d.n from (values ('sunday', 1), ('monday', 2), ('tuesday', 3), ('wednesday', 4),
                                          ('thursday', 5), ('friday', 6), ('saturday', 7)) d(day, n)
                    where lower(p_name) ~ ('\m' || d.day) order by d.n limit 1), 8);
$$;

revoke all on function public.junior_program_rank(text) from public, anon, authenticated;
revoke all on function public.junior_program_day(text) from public, anon, authenticated;

create or replace function public.list_junior_programs()
returns table (id uuid, name text, description text, age_guidance text,
               needs_approval boolean, sort_order int)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  return query
    select g.id, g.name, g.description, g.age_guidance, g.needs_approval, g.sort_order
      from public.junior_programs g
     where g.active
     order by public.junior_program_rank(g.name), public.junior_program_day(g.name),   -- 0066
              g.sort_order, g.name;
end;
$$;

create or replace function public.junior_programs_for_child(p_child uuid)
returns table (id uuid, name text, description text, age_guidance text,
               needs_approval boolean, sort_order int)
-- Not stable: junior_own_child locks the child row (FOR KEY SHARE), which a
-- read-only transaction refuses, and PostgREST runs a stable function in one.
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  c public.players;
  ny date := (now() at time zone 'America/New_York')::date;
begin
  c := public.junior_own_child(p_child);
  return query
    select g.id, g.name, g.description, g.age_guidance, g.needs_approval, g.sort_order
      from public.junior_programs g
     where g.active
       and (public.junior_age_fits(g.age_guidance, c.date_of_birth)
            or exists (select 1 from public.program_approvals a
                        where a.player_id = c.id and a.program_id = g.id
                          and a.status in ('requested', 'approved'))
            or exists (select 1 from public.junior_session_signups s
                         join public.junior_sessions j on j.id = s.session_id
                        where s.player_id = c.id and s.status = 'in' and j.program_id = g.id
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
$$;

create or replace function public.junior_sessions_for_child(p_child uuid)
returns table (session_id uuid, program_id uuid, program_name text, title text, weekday smallint,
               first_date date, last_date date, start_time time, end_time time,
               class_dates date[], days_off date[],
               price_cents integer, dropin_price_cents integer, signup_open boolean,
               signup_opens_at timestamptz, dropins_open_at timestamptz,
               needs_approval boolean, approval_status text,
               my_signup_id uuid, my_signup_status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  c public.players;
  m boolean;
begin
  c := public.junior_own_child(p_child);
  m := public.family_is_member(c.account_id);
  return query
    select j.id, g.id, g.name, j.title, j.weekday, j.first_date, j.last_date, j.start_time, j.end_time,
           array(select public.junior_session_dates(j.id)),
           array(select k.skip_date from public.junior_session_skips k
                  where k.session_id = j.id and k.removed_at is null order by k.skip_date),
           case when m then j.member_price_cents else j.nonmember_price_cents end,
           case when m then j.dropin_member_price_cents else j.dropin_nonmember_price_cents end,
           j.signup_open,
           case when m then j.member_opens_at else j.public_opens_at end,
           j.public_opens_at,
           g.needs_approval,
           (select a.status from public.program_approvals a where a.player_id = p_child and a.program_id = g.id),
           s.id, s.status
      from public.junior_sessions j
      join public.junior_programs g on g.id = j.program_id
      left join public.junior_session_signups s on s.session_id = j.id and s.player_id = p_child and s.status = 'in'
     where j.status = 'published' and g.active
       and now() < public.junior_class_ends_at(j.id, j.last_date)
       and (public.junior_age_fits(g.age_guidance, c.date_of_birth)
            or public.junior_program_approved(p_child, g.id)
            or s.id is not null
            or exists (select 1 from public.junior_dropins d
                        where d.session_id = j.id and d.player_id = p_child
                          and d.status in ('requested', 'approved')))
     order by public.junior_program_rank(g.name), g.sort_order, j.weekday, j.first_date, j.id;   -- 0066
end;
$$;

-- 2. ----------------------------------------------------------------------
alter table public.program_approvals
  add column request_note text check (request_note is null or char_length(request_note) <= 1000);
comment on column public.program_approvals.request_note is
  'The parent''s note with a request (decision 0066): the child''s background, '
  'for Tara to decide on. Only Tara reads it.';

drop function public.request_program_approval(uuid, uuid);
create function public.request_program_approval(p_child uuid, p_program uuid, p_note text default null)
returns table (player_id uuid, program_id uuid, status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_needs boolean;
  v_status text;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');                                 -- 0066
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  perform 1 from public.players p
   where p.id = p_child and p.account_id = auth.uid() and p.kind = 'junior' and p.is_active;
  if not found then
    raise exception 'not_your_child' using errcode = '42501';
  end if;
  select g.needs_approval into v_needs from public.junior_programs g
   where g.id = p_program and g.active;
  if not found then
    raise exception 'program_not_found' using errcode = 'P0002';
  end if;
  if not v_needs then
    raise exception 'approval_not_needed' using errcode = 'P0001';
  end if;
  if char_length(v_note) > 1000 then                                                       -- 0066
    raise exception 'note_too_long' using errcode = '22001';                               -- 0066
  end if;                                                                                  -- 0066

  -- Conditional (hard rule 3): a second tap, or a request after Tara has
  -- decided, changes nothing; a second tap with a note adds it to a request
  -- still waiting, so a parent who asked from an old app can still say why.
  insert into public.program_approvals as a (player_id, program_id, status, source, requested_by, requested_at,
                                             request_note)                                -- 0066
  values (p_child, p_program, 'requested', 'parent', auth.uid(), now(), v_note)          -- 0066
  on conflict on constraint program_approvals_pkey do update                               -- 0066
     set request_note = excluded.request_note                                              -- 0066
   where a.status = 'requested' and excluded.request_note is not null;                     -- 0066

  select a.status into v_status from public.program_approvals a
   where a.player_id = p_child and a.program_id = p_program;
  if v_status = 'declined' then
    raise exception 'approval_declined' using errcode = 'P0001';
  end if;
  return query select p_child, p_program, v_status;
end;
$$;
revoke all on function public.request_program_approval(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.request_program_approval(uuid, uuid, text) to authenticated;

drop function public.admin_program_approvals();
create function public.admin_program_approvals()
returns table (player_id uuid, child_first_name text, child_last_name text,
               date_of_birth date, age int,
               parent_account_id uuid, parent_first_name text, parent_last_name text, parent_phone text,
               program_id uuid, program_name text, status text, source text,
               requested_at timestamptz, decided_at timestamptz,
               request_note text)                                                          -- 0066
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select a.player_id, p.first_name, p.last_name, p.date_of_birth, public.player_age(p.date_of_birth),
           acc.id, acc.first_name, acc.last_name, acc.phone,
           a.program_id, g.name, a.status, a.source, a.requested_at, a.decided_at,
           a.request_note                                                                  -- 0066
      from public.program_approvals a
      join public.players p    on p.id = a.player_id
      join public.accounts acc on acc.id = p.account_id
      join public.junior_programs g on g.id = a.program_id
     where p.is_active and acc.deleted_at is null
     order by (a.status = 'requested') desc, a.requested_at nulls last, p.last_name, p.first_name, g.sort_order;
end;
$$;
revoke all on function public.admin_program_approvals() from public, anon, authenticated;
grant execute on function public.admin_program_approvals() to authenticated;

-- An account deleted: its children's request notes go, as its own notes do.
create or replace function public.clear_request_notes_on_delete()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  update public.program_approvals a set request_note = null
    from public.players p
   where p.id = a.player_id and p.account_id = new.id and a.request_note is not null;
  return new;
end;
$$;
revoke all on function public.clear_request_notes_on_delete() from public, anon, authenticated;
drop trigger if exists clear_request_notes_on_delete on public.accounts;
create trigger clear_request_notes_on_delete
  after update of deleted_at on public.accounts
  for each row when (old.deleted_at is null and new.deleted_at is not null)
  execute function public.clear_request_notes_on_delete();

-- 3. ----------------------------------------------------------------------
drop function public.pro_week();
create function public.pro_week()
returns table (clinic_id uuid, clinic_name text, starts_at timestamptz, ends_at timestamptz,
               registration_id uuid, first_name text, last_name text, court_number smallint,
               no_show boolean, late_cancel boolean,
               adult_rating numeric)                                                       -- 0066
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_pro();
  -- pro_today's columns exactly (decision 0025: the column list is the
  -- contract), for today and the six New York days after it.
  return query
    select c.id, c.name, c.starts_at, c.ends_at,
           r.id, p.first_name, p.last_name, r.court_number, r.no_show, r.late_cancel,
           p.adult_rating                                                                  -- 0066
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
               adult_rating numeric)                                                       -- 0066
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_pro();
  return query
    select c.id, c.name, c.starts_at, c.ends_at,
           r.id, p.first_name, p.last_name, r.court_number, r.no_show, r.late_cancel,
           p.adult_rating                                                                  -- 0066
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
