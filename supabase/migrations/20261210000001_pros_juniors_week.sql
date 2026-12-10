-- 20261210000001_pros_juniors_week.sql
--
-- Juniors phase 3, part 1 (decision 0068): the pros see the children.
-- Tara's spec, section 05: "Pros can see child names, ages and parent
-- contact information; mark Came / No-show; see reported absences and
-- cancellations ... Keep pending requests separate from confirmed
-- attendees." Decision 0061 kept children from pros until this phase.
--
-- Elite days (juniors clinics) are not here: a child there is still hidden
-- from pro_week, pro_today, the rounds and the courts, five guards that move
-- together in their own change (launch checklist J10).
--
-- 1. junior_session_no_shows: a session child marked No-show on one date.
--    A drop-in already has junior_dropins.no_show.
-- 2. pro_junior_week(): the session classes today and the six days after,
--    each child with age, parent and phone, Session or Drop-In, absences,
--    canceled drop-ins and pending requests apart.
-- 3. pro_set_junior_no_show(): Came / No-show, on today's class once it
--    has started. A charged drop-in is locked, as a charged clinic is for
--    pro_set_no_show. Pros never touch money (spec 05, "Only Tara controls
--    money"): a drop-in no-show is billed the same as attending.

-- ----------------------------------------------------------------- 1 ----
create table public.junior_session_no_shows (
  signup_id  uuid not null references public.junior_session_signups(id) on delete restrict,
  class_date date not null,
  marked_by  uuid references public.accounts(id) on delete set null,
  marked_at  timestamptz not null default now(),
  primary key (signup_id, class_date)
);
alter table public.junior_session_no_shows enable row level security;
-- No client reads or writes it: pro_junior_week and pro_set_junior_no_show
-- are the only doors (hard rule 11: revoke what the defaults granted).
revoke all on table public.junior_session_no_shows from public, anon, authenticated;
comment on table public.junior_session_no_shows is
  'A session child marked No-show on one class date, by a pro (decision 0068). No row means Came.';

-- ----------------------------------------------------------------- 2 ----
create function public.pro_junior_week()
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
             exists (select 1 from public.junior_session_no_shows x
                      where x.signup_id = s.id and x.class_date = c.cdate) as ns
        from classes c
        join public.junior_session_signups s on s.session_id = c.sid and s.status = 'in'
      union all
      -- 'dropin' approved, 'requested' pending, 'canceled' by the parent
      -- or Tara. Declined dates are not the pros' concern.
      select c.sid, c.cdate,
             case x.status when 'approved' then 'dropin' else x.status end,
             x.id, x.player_id, x.account_id, false, x.no_show
        from classes c
        join public.junior_dropins x on x.session_id = c.sid and x.class_date = c.cdate
                                    and x.status in ('approved', 'requested', 'canceled')
    )
    select c.sid, c.pname, c.title, c.cdate, c.s_at, c.e_at,
           k.k, k.rid, p.id, p.first_name, p.last_name, public.player_age(p.date_of_birth),
           a.first_name, a.last_name, a.phone,
           k.abs, k.ns
      from classes c
      left join kids k on k.sid = c.sid and k.cdate = c.cdate
      left join public.players p  on p.id = k.pid
      left join public.accounts a on a.id = k.aid
     order by c.s_at, c.pname, c.sid,
              array_position(array['session', 'dropin', 'requested', 'canceled'], k.k),
              p.last_name, p.first_name, k.rid;
end;
$$;
comment on function public.pro_junior_week() is
  'A pro''s juniors classes today and the six days after, each child with age, parent, phone, Session or Drop-In (decision 0068).';

-- ----------------------------------------------------------------- 3 ----
create function public.pro_set_junior_no_show(p_signup uuid, p_dropin uuid, p_date date, p_no_show boolean)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  s public.junior_session_signups;
  d public.junior_dropins;
  v_session uuid;
  v_date date;
begin
  perform public.require_pro();
  if p_no_show is null or (p_signup is null) = (p_dropin is null) then
    raise exception 'invalid_argument' using errcode = '22023';
  end if;

  if p_signup is not null then
    select * into s from public.junior_session_signups x where x.id = p_signup for update;
    if not found or s.status <> 'in' then
      raise exception 'signup_not_found' using errcode = 'P0002';
    end if;
    v_session := s.session_id;
    v_date := p_date;
    if v_date is null or not public.junior_is_class_date(v_session, v_date) then
      raise exception 'not_a_class_date' using errcode = 'P0001';
    end if;
  else
    select * into d from public.junior_dropins x where x.id = p_dropin for update;
    if not found then
      raise exception 'dropin_not_found' using errcode = 'P0002';
    end if;
    if d.status <> 'approved' then
      raise exception 'dropin_not_approved' using errcode = 'P0001';
    end if;
    v_session := d.session_id;
    v_date := d.class_date;
  end if;

  if not exists (select 1 from public.junior_sessions j where j.id = v_session and j.status = 'published') then
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;
  -- Today's class only, as a pro's clinic marks are (require_pro_today),
  -- and only once it has started, as Tara's drop-in mark is.
  if v_date <> public.new_york_date(now()) then
    raise exception 'not_today' using errcode = 'P0001';
  end if;
  if now() < public.junior_class_starts_at(v_session, v_date) then
    raise exception 'class_not_started' using errcode = 'P0001';
  end if;

  if p_signup is not null then
    if p_no_show then
      insert into public.junior_session_no_shows (signup_id, class_date, marked_by)
      values (p_signup, v_date, auth.uid())
      on conflict (signup_id, class_date) do nothing;
    else
      delete from public.junior_session_no_shows x
       where x.signup_id = p_signup and x.class_date = v_date;
    end if;
  else
    -- A charged drop-in is Tara's record now (pro_set_no_show's clinic_locked).
    if public.junior_has_live_fee(null, p_dropin) then
      raise exception 'clinic_locked' using errcode = 'P0001';
    end if;
    update public.junior_dropins x set no_show = p_no_show where x.id = p_dropin;
  end if;
end;
$$;
comment on function public.pro_set_junior_no_show(uuid, uuid, date, boolean) is
  'A pro marks Came / No-show for a session child (signup and date) or an approved drop-in, on today''s class once started (decision 0068).';

-- ------------------------------------------------------------- grants ----
revoke all on function public.pro_junior_week() from public, anon, authenticated;
revoke all on function public.pro_set_junior_no_show(uuid, uuid, date, boolean) from public, anon, authenticated;
grant execute on function public.pro_junior_week() to authenticated;
grant execute on function public.pro_set_junior_no_show(uuid, uuid, date, boolean) to authenticated;
