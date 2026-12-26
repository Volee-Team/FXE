-- Elite drop-ins open week by week (decision 0071). Tara, 2026-12-26: "they
-- can sign up for the session or members get first dibs Thursday 8am - Friday
-- noon for the following week to drop in to elite. At noon Friday, nonmembers
-- can drop in for the following week." Every other group keeps "Drop ins
-- anytime" (2026-12-01).
--
-- A switch per session, off unless Tara turns it on; no program is named here.
-- With it on, a class date opens to a family when a clinic on that date would
-- open to them (member_opens_at / public_opens_at of its Sunday to Saturday
-- week). Whether Tara must approve the date is unchanged (decision 0070).
--
-- Each function is its newest body with only the lines marked "-- 0071" added
-- or changed: junior_request_dropins from 20261213000001,
-- junior_sessions_for_child from 20261207000002, admin_save_junior_session and
-- admin_junior_sessions from 20261203000002.
--
-- Undo: docs/decisions/0071-dropins-open-week-by-week.md.

alter table public.junior_sessions add column dropins_by_week boolean not null default false;
comment on column public.junior_sessions.dropins_by_week is
  'True: a drop-in date opens with its week, members Thursday 08:00 and everyone '
  'else Friday noon (decision 0071). False: any date, any time. Tara''s switch.';

-- When one class date opens for drop-ins to a member or non-member family.
-- Null: this session has no such rule.
create function public.junior_dropin_opens_at(p_session uuid, p_date date, p_member boolean)
returns timestamptz
language sql stable security definer set search_path = public, pg_temp
as $$
  select case when p_member then public.member_opens_at(x.starts) else public.public_opens_at(x.starts) end
    from public.junior_sessions j
    cross join lateral (select public.junior_class_starts_at(j.id, p_date) as starts) x
   where j.id = p_session and j.dropins_by_week;
$$;
revoke all on function public.junior_dropin_opens_at(uuid, date, boolean) from public, anon, authenticated;

create or replace function public.junior_request_dropins(p_session uuid, p_child uuid, p_dates date[])
returns table (dropin_id uuid, class_date date, status text, price_cents integer)
language plpgsql security definer set search_path = public, pg_temp
as $$
#variable_conflict use_column
declare
  c   public.players;
  j   public.junior_sessions;
  m   boolean;
  d   date;
  v_price integer;
  v_new   date[];
  v_days  text;
  v_body  text;
  v_admin uuid;
  v_asks  boolean;
  v_early boolean;
  v_ok    date[];
  v_d     date;
begin
  c := public.junior_own_child(p_child);
  perform public.junior_require_waiver(p_child);
  perform public.junior_require_card(auth.uid());

  select * into j from public.junior_sessions where id = p_session for update;
  if not found or j.status = 'draft'
     or not exists (select 1 from public.junior_programs g where g.id = j.program_id and g.active) then
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;
  if j.status = 'canceled' then
    raise exception 'session_canceled' using errcode = 'P0001';
  end if;
  -- Any time once published (Tara, 2026-12-01, question 176: "Drop ins
  -- anytime"), unless the session opens week by week (0071, below).
  if p_dates is null or cardinality(p_dates) = 0 then
    raise exception 'dates_required' using errcode = '22023';
  end if;
  if cardinality(p_dates) > 60 then
    raise exception 'too_many_dates' using errcode = '22023';
  end if;
  if exists (select 1 from public.junior_session_signups s
              where s.session_id = p_session and s.player_id = p_child and s.status = 'in') then
    raise exception 'already_signed_up' using errcode = 'P0001';
  end if;

  m := public.family_is_member(c.account_id);                           -- 0071 (moved up)
  foreach d in array p_dates loop
    if d is null or not public.junior_is_class_date(p_session, d) then
      raise exception 'not_a_class_date' using errcode = 'P0001';
    end if;
    if now() >= public.junior_class_starts_at(p_session, d) then
      raise exception 'class_started' using errcode = 'P0001';
    end if;
    if now() < public.junior_dropin_opens_at(p_session, d, m) then       -- 0071
      raise exception 'dropin_not_open_yet' using errcode = 'P0001';     -- 0071
    end if;                                                              -- 0071
    if exists (select 1 from public.junior_dropins x
                where x.session_id = p_session and x.player_id = p_child
                  and x.class_date = d and x.status = 'declined') then
      raise exception 'dropin_declined' using errcode = 'P0001';
    end if;
  end loop;

  v_price := case when m then j.dropin_member_price_cents else j.dropin_nonmember_price_cents end;
  -- 0070: a program that needs approval asks Tara for every date.
  select g.needs_approval into v_asks from public.junior_programs g where g.id = j.program_id;
  -- 0070: before this family could register, every date asks Tara (junior_sign_up's window).
  v_early := j.signup_open and (now() < j.member_opens_at or (not m and now() < j.public_opens_at));
  -- A date already asked for or approved is left as it is: a second tap
  -- changes nothing (hard rule 3).
  -- 203: the dates this call actually created, for Tara's notification.
  -- 0070: only those that wait for her ('requested').
  with ins as (
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents,
                                     decided_at)
  select p_session, p_child, auth.uid(), x.d,
         case when not v_asks and not v_early and not sp.family_dup and sp.open
              then 'approved' else 'requested' end, m, v_price,
         case when not v_asks and not v_early and not sp.family_dup and sp.open
              then now() end
    from (select distinct unnest(p_dates) as d) x
    cross join lateral (
      select j.capacity
             - (select count(*) from public.junior_session_signups s
                 where s.session_id = p_session and s.status = 'in')
             + (select count(*) from public.junior_session_absences a
                  join public.junior_session_signups s on s.id = a.signup_id
                 where s.session_id = p_session and s.status = 'in' and a.class_date = x.d
                   and not exists (select 1 from public.junior_walkins v
                                    where v.session_id = p_session and v.class_date = x.d
                                      and v.player_id = s.player_id and v.removed_at is null))
             - (select count(*) from public.junior_dropins y
                 where y.session_id = p_session and y.class_date = x.d and y.status = 'approved')
             - (select count(*) from public.junior_walkins w
                 where w.session_id = p_session and w.class_date = x.d
                   and w.player_id is null and w.removed_at is null) > 0 as open,
           exists (select 1 from public.junior_dropins f
                     join public.players fp on fp.id = f.player_id
                    where f.session_id = p_session and f.class_date = x.d
                      and f.status = 'approved' and fp.account_id = c.account_id) as family_dup) sp
  on conflict (session_id, player_id, class_date) where status in ('requested', 'approved') do nothing
  returning class_date, status)
  select array_agg(i.class_date order by i.class_date) filter (where i.status = 'requested'),
         array_agg(i.class_date order by i.class_date) filter (where i.status = 'approved')
    into v_new, v_ok from ins i;

  -- 0070: each date approved at once, the parent's record in Tara's words,
  -- as her approval sends it (admin_decide_dropin). No cap: it is theirs.
  foreach v_d in array coalesce(v_ok, '{}'::date[]) loop
    perform public.notify_account(auth.uid(), 'dropin_approved', 'player', p_child,
                                  public.junior_dropin_approved_text(p_session, v_d));
  end loop;

  -- 203: a call that created a date tells every admin once, about the
  -- child, naming the new dates as "Mon Jan 11", "Mon Jan 11 and Mon Jan
  -- 18", or "Mon Jan 11, Mon Jan 18 and Mon Jan 25". Under the cap.
  if cardinality(v_new) > 0 and public.junior_request_alert_allowed() then
    v_days := case when cardinality(v_new) = 1 then to_char(v_new[1], 'Dy Mon FMDD')
                   else (select string_agg(to_char(x, 'Dy Mon FMDD'), ', ' order by x)
                           from unnest(v_new[1:cardinality(v_new) - 1]) x)
                        || ' and ' || to_char(v_new[cardinality(v_new)], 'Dy Mon FMDD') end;
    select ac.first_name || ' ' || ac.last_name || ' asked to drop '
           || c.first_name || ' into ' || g.name || ' on ' || v_days || '.'
      into v_body
      from public.accounts ac, public.junior_programs g
     where ac.id = auth.uid() and g.id = j.program_id;
    for v_admin in select public.admin_account_ids() loop
      perform public.notify_account(v_admin, 'dropin_request', 'player', p_child, v_body);
    end loop;
  end if;

  return query
    select x.id, x.class_date, x.status, x.price_cents
      from public.junior_dropins x
     where x.session_id = p_session and x.player_id = p_child
       and x.class_date = any (p_dates) and x.status in ('requested', 'approved')
     order by x.class_date;
end;
$$;
revoke all on function public.junior_request_dropins(uuid, uuid, date[]) from public, anon, authenticated;
grant execute on function public.junior_request_dropins(uuid, uuid, date[]) to authenticated;

-- A child not signed up is given only the dates open to the family, so every
-- app and page already in use offers only those. A signed-up child keeps them
-- all: Can't Attend picks from them.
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
           array(select x.d from public.junior_session_dates(j.id) x(d)                       -- 0071
                  where s.id is not null                                                      -- 0071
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
     order by public.junior_program_rank(g.name), g.sort_order, j.weekday, j.first_date, j.id;
end;
$$;
revoke all on function public.junior_sessions_for_child(uuid) from public, anon, authenticated;
grant execute on function public.junior_sessions_for_child(uuid) to authenticated;

-- Dropped first: a second version beside the old one would make a call with
-- today's 15 arguments match both. A page that does not send the new one
-- leaves the switch as it is.
drop function public.admin_save_junior_session(uuid, uuid, text, date, date, time, time, integer, integer, integer, integer, integer,
  timestamptz, timestamptz, boolean);
create function public.admin_save_junior_session(
  p_id uuid, p_program uuid, p_title text,
  p_first_date date, p_last_date date, p_start_time time, p_end_time time,
  p_capacity integer,
  p_member_price_cents integer, p_nonmember_price_cents integer,
  p_dropin_member_price_cents integer, p_dropin_nonmember_price_cents integer,
  p_member_opens_at timestamptz, p_public_opens_at timestamptz,
  p_signup_open boolean,
  p_dropins_by_week boolean default null)                               -- 0071
returns public.junior_sessions
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v public.junior_sessions;
begin
  perform public.require_admin();
  if p_program is null or p_first_date is null or p_last_date is null
     or p_start_time is null or p_end_time is null or p_capacity is null
     or p_member_price_cents is null or p_nonmember_price_cents is null
     or p_dropin_member_price_cents is null or p_dropin_nonmember_price_cents is null
     or p_member_opens_at is null or p_public_opens_at is null then
    raise exception 'missing_required_field' using errcode = '22023';
  end if;
  if not exists (select 1 from public.junior_programs g where g.id = p_program) then
    raise exception 'program_not_found' using errcode = 'P0002';
  end if;

  begin
    if p_id is null then
      insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time,
          capacity, member_price_cents, nonmember_price_cents,
          dropin_member_price_cents, dropin_nonmember_price_cents,
          member_opens_at, public_opens_at, signup_open, dropins_by_week)   -- 0071
      values (p_program, left(btrim(coalesce(p_title, '')), 80), p_first_date, p_last_date, p_start_time, p_end_time,
          p_capacity, p_member_price_cents, p_nonmember_price_cents,
          p_dropin_member_price_cents, p_dropin_nonmember_price_cents,
          p_member_opens_at, p_public_opens_at, coalesce(p_signup_open, true),
          coalesce(p_dropins_by_week, false))                          -- 0071
      returning * into v;
      return v;
    end if;

    select * into v from public.junior_sessions where id = p_id for update;
    if not found then
      raise exception 'session_not_found' using errcode = 'P0002';
    end if;
    if v.status = 'canceled' then
      raise exception 'session_canceled' using errcode = 'P0001';
    end if;
    if p_program <> v.program_id
       and (exists (select 1 from public.junior_session_signups s where s.session_id = p_id)
            or exists (select 1 from public.junior_dropins d where d.session_id = p_id)) then
      raise exception 'session_has_bookings' using errcode = 'P0001';
    end if;

    update public.junior_sessions j
       set program_id = p_program, title = left(btrim(coalesce(p_title, '')), 80),
           first_date = p_first_date, last_date = p_last_date,
           start_time = p_start_time, end_time = p_end_time, capacity = p_capacity,
           member_price_cents = p_member_price_cents, nonmember_price_cents = p_nonmember_price_cents,
           dropin_member_price_cents = p_dropin_member_price_cents,
           dropin_nonmember_price_cents = p_dropin_nonmember_price_cents,
           member_opens_at = p_member_opens_at, public_opens_at = p_public_opens_at,
           signup_open = coalesce(p_signup_open, j.signup_open),
           dropins_by_week = coalesce(p_dropins_by_week, j.dropins_by_week),   -- 0071
           updated_at = now()
     where j.id = p_id
    returning * into v;
  exception when check_violation then
    raise exception 'invalid_session' using errcode = '22023';
  end;

  -- A drop-in still asked for or approved must stay on a class date.
  if exists (select 1 from public.junior_dropins d
              where d.session_id = p_id and d.status in ('requested', 'approved')
                and not public.junior_is_class_date(p_id, d.class_date)) then
    raise exception 'date_has_dropins' using errcode = 'P0001';
  end if;
  return v;
end;
$$;
revoke all on function public.admin_save_junior_session(uuid, uuid, text, date, date, time, time, integer, integer, integer, integer, integer,
  timestamptz, timestamptz, boolean, boolean) from public, anon, authenticated;
grant execute on function public.admin_save_junior_session(uuid, uuid, text, date, date, time, time, integer, integer, integer, integer, integer,
  timestamptz, timestamptz, boolean, boolean) to authenticated;

-- Dropped first: a new column at the end changes the return type.
drop function public.admin_junior_sessions();
create function public.admin_junior_sessions()
returns table (id uuid, program_id uuid, program_name text, title text, weekday smallint,
               first_date date, last_date date, start_time time, end_time time, capacity integer,
               member_price_cents integer, nonmember_price_cents integer,
               dropin_member_price_cents integer, dropin_nonmember_price_cents integer,
               member_opens_at timestamptz, public_opens_at timestamptz, signup_open boolean,
               status text, class_dates date[], days_off date[],
               signed_up integer, dropins_requested integer,
               dropins_by_week boolean)                                 -- 0071
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select j.id, g.id, g.name, j.title, j.weekday, j.first_date, j.last_date, j.start_time, j.end_time,
           j.capacity, j.member_price_cents, j.nonmember_price_cents,
           j.dropin_member_price_cents, j.dropin_nonmember_price_cents,
           j.member_opens_at, j.public_opens_at, j.signup_open, j.status,
           array(select public.junior_session_dates(j.id)),
           array(select k.skip_date from public.junior_session_skips k
                  where k.session_id = j.id and k.removed_at is null order by 1),
           (select count(*) from public.junior_session_signups s where s.session_id = j.id and s.status = 'in')::int,
           (select count(*) from public.junior_dropins d where d.session_id = j.id and d.status = 'requested')::int,
           j.dropins_by_week                                            -- 0071
      from public.junior_sessions j
      join public.junior_programs g on g.id = j.program_id
     order by (j.status = 'canceled'), j.first_date desc, g.sort_order, j.weekday, j.id;
end;
$$;
revoke all on function public.admin_junior_sessions() from public, anon, authenticated;
grant execute on function public.admin_junior_sessions() to authenticated;
