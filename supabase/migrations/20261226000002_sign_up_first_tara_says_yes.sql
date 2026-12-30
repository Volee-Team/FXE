-- Sign up first, Tara says yes or no after (decision 0073).
--
-- Tara, 2026-12-27: "can you just remove the rule that they need approval to
-- sign up? Instead, let them sign up and then allow me to say yes, they can
-- come in or no, they cannot. Don't call it a waitlist, maybe just call it
-- Tara will confirm your spot in the clinic momentarily."
--
-- In a program that needs approval, a child Tara has already approved goes
-- straight in, as before. Any other child's sign-up is 'requested': it holds
-- no place, is never charged, is on no roster and in no count, until she
-- answers. Yes makes it 'in'; no makes it 'declined', and the parent cannot
-- ask again for that session unless she approves the child for the program
-- later. Every other program is unchanged.
--
-- Read every function here that is not new as its newest body with only the
-- lines marked "-- 0073" added or changed:
--   junior_sign_up                  20261203000003
--   admin_add_to_session            20261203000003
--   junior_membership_follows       20261203000003
--   follow_junior_membership        20261203000003
--   junior_request_alert_allowed    20261211000004
--   junior_programs_for_child       20261207000002
--   junior_sessions_for_child       20261226000001
--   admin_cancel_junior_session     20261223000002
--   accounts_deleted_cancel_junior  20261203000003
--   admin_junior_session_roster     20261223000013
--   remove_my_child                 20261223000004
--   my_junior_bookings              20261203000002
-- create or replace keeps each one's grants.
--
-- Undo: docs/decisions/0073-juniors-sign-up-then-tara-says-yes.md.

-- ============================================================ 1. the status
alter table public.junior_session_signups drop constraint junior_session_signups_status_check;
alter table public.junior_session_signups
  add constraint junior_session_signups_status_check
    check (status in ('requested', 'in', 'declined', 'canceled')),
  add column never_in boolean not null default false,
  add column decided_at timestamptz,
  add column decided_by uuid references public.accounts(id) on delete set null;
comment on column public.junior_session_signups.status is
  'requested: waiting for Tara (decision 0073), holds no place and owes nothing. '
  'in: signed up. declined: she said no. canceled: taken back.';
comment on column public.junior_session_signups.never_in is
  'True from a request until a yes: a canceled row that was never in is not a '
  'canceled sign-up, and is not on the roster (decision 0073).';
comment on column public.junior_session_signups.decided_at is
  'When Tara answered a requested sign-up; null for one that never waited.';

-- One row per child and session that is not canceled: waiting, in, or a no.
drop index public.junior_session_signups_one_live;
create unique index junior_session_signups_one_live on public.junior_session_signups (session_id, player_id)
  where status <> 'canceled';

-- Does her no still stand? Her newest word wins: a child she approved for the
-- program after the no may sign up (decision 0073).
create function public.junior_no_stands(p_signup uuid)
returns boolean
language sql stable set search_path = public, pg_temp
as $$
  select exists (select 1 from public.junior_session_signups s
                  where s.id = p_signup and s.status = 'declined'
                    and not exists (select 1 from public.program_approvals a
                                      join public.junior_sessions j on j.id = s.session_id
                                     where a.player_id = s.player_id and a.program_id = j.program_id
                                       and a.status = 'approved' and a.decided_at > s.decided_at));
$$;
revoke all on function public.junior_no_stands(uuid) from public, anon, authenticated;

-- ============================================================ 2. the parent

create or replace function public.junior_request_alert_allowed()
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_cap constant integer := 10;   -- notices per parent per rolling 24 hours
  v_told integer;
begin
  perform pg_advisory_xact_lock(hashtextextended('junior_request_alert:' || auth.uid()::text, 0));
  select coalesce(max(x.n), 0) into v_told
    from (select count(*) as n
            from public.notifications nt
            join public.players p on p.id = nt.entity_id
           where p.account_id = auth.uid()
             and nt.type in ('program_request', 'dropin_request', 'signup_request')   -- 0073
             and nt.created_at > now() - interval '24 hours'
           group by nt.account_id) x;
  return v_told < v_cap;
end;
$function$;

create or replace function public.junior_sign_up(p_session uuid, p_child uuid)
 RETURNS TABLE(signup_id uuid, status text, price_cents integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c     public.players;
  j     public.junior_sessions;
  m     boolean;
  v_id  uuid;
  v_price integer;
  v_status text;                                                       -- 0073
  v_body  text;                                                        -- 0073
  v_admin uuid;                                                        -- 0073
begin
  c := public.junior_own_child(p_child);
  perform public.junior_require_waiver(p_child);
  perform public.junior_require_card(auth.uid());

  select * into j from public.junior_sessions where id = p_session for update;
  if not found or j.status = 'draft'
     or not exists (select 1 from public.junior_programs g where g.id = j.program_id and g.active) then   -- L5
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;
  if j.status = 'canceled' then
    raise exception 'session_canceled' using errcode = 'P0001';
  end if;
  if not j.signup_open then
    raise exception 'dropin_only' using errcode = 'P0001';
  end if;
  -- 0073: no approval is needed to ask. A child not approved for a program
  -- that needs it waits for Tara's answer.
  v_status := case when public.junior_program_approved(p_child, j.program_id)
                     or not exists (select 1 from public.junior_programs g
                                     where g.id = j.program_id and g.needs_approval)
                   then 'in' else 'requested' end;                      -- 0073

  m := public.family_is_member(c.account_id);
  if now() < j.member_opens_at or (not m and now() < j.public_opens_at) then
    raise exception 'registration_not_open' using errcode = 'P0001';
  end if;
  if now() >= public.junior_class_starts_at(p_session, j.last_date) then
    raise exception 'session_over' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.junior_session_signups s
              where s.session_id = p_session and s.player_id = p_child and s.status = 'in') then
    raise exception 'already_signed_up' using errcode = 'P0001';
  end if;
  -- 0073: a second tap while waiting changes nothing and is told so, not
  -- refused: app 1.1.2 still shows Register then.
  select s.id, s.price_cents into v_id, v_price
    from public.junior_session_signups s
   where s.session_id = p_session and s.player_id = p_child and s.status = 'requested';
  if found then
    return query select v_id, 'requested'::text, v_price;
    return;
  end if;
  -- 0073: her no stands for the parent, as a declined drop-in date does,
  -- until she approves the child for the program.
  if exists (select 1 from public.junior_session_signups s
              where s.session_id = p_session and s.player_id = p_child
                and public.junior_no_stands(s.id)) then
    raise exception 'signup_declined' using errcode = 'P0001';
  end if;
  if (select count(*) from public.junior_session_signups s
       where s.session_id = p_session and s.status = 'in') >= j.capacity then
    raise exception 'session_full' using errcode = 'P0001';
  end if;

  v_price := case when m then j.member_price_cents else j.nonmember_price_cents end;
  update public.junior_session_signups s                                -- 0073: a no she has gone back on
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where s.session_id = p_session and s.player_id = p_child and s.status = 'declined';
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents, never_in)
  values (p_session, p_child, auth.uid(), v_status, 'parent', m, v_price, v_status = 'requested')   -- 0073
  returning id into v_id;
  if v_status = 'requested' then                                        -- 0073
    -- The parent reads Tara's own line; every admin hears once, under the
    -- same cap as a drop-in request.
    perform public.notify_account(auth.uid(), 'signup_waiting', 'player', p_child,
                                  'Tara will confirm your spot in the clinic momentarily.');
    if public.junior_request_alert_allowed() then
      select ac.first_name || ' ' || ac.last_name || ' asked to sign up '
             || c.first_name || ' for ' || g.name || '.'
        into v_body
        from public.accounts ac, public.junior_programs g
       where ac.id = auth.uid() and g.id = j.program_id;
      for v_admin in select public.admin_account_ids() loop
        perform public.notify_account(v_admin, 'signup_request', 'player', p_child, v_body);
      end loop;
    end if;
  else
    perform public.junior_signup_covers_dropins(p_session, p_child);   -- M2
  end if;
  return query select v_id, v_status, v_price;
end;
$function$;

-- The parent takes back a sign-up Tara has not answered. Only while it waits:
-- her yes and this cannot both win (hard rule 3). Nobody is told: a request
-- she never answered is not a cancel, as with drop-in dates.
create function public.junior_cancel_signup(p_signup uuid)
returns table (signup_id uuid, status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if not exists (select 1 from public.junior_session_signups s
                   join public.players p on p.id = s.player_id
                  where s.id = p_signup and p.account_id = auth.uid() and p.kind = 'junior') then
    raise exception 'not_your_child' using errcode = '42501';
  end if;
  update public.junior_session_signups s
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where s.id = p_signup and s.status = 'requested';
  if not found then
    raise exception 'signup_not_open' using errcode = 'P0001';
  end if;
  return query select p_signup, 'canceled'::text;
end;
$$;
revoke all on function public.junior_cancel_signup(uuid) from public, anon, authenticated;
grant execute on function public.junior_cancel_signup(uuid) to authenticated;

-- What a parent's page reads. needs_approval stays the program's own, so the
-- drop-in button and its "Tara will confirm each date." line stay right.
-- approval_status now answers "may this family register": 'approved' in every
-- program that needs approval, except where she said no to this session. Apps
-- 1.1.2 and 1.1.3 show Register on exactly that.
create or replace function public.junior_sessions_for_child(p_child uuid)
 RETURNS TABLE(session_id uuid, program_id uuid, program_name text, title text, weekday smallint, first_date date, last_date date, start_time time without time zone, end_time time without time zone, class_dates date[], days_off date[], price_cents integer, dropin_price_cents integer, signup_open boolean, signup_opens_at timestamp with time zone, dropins_open_at timestamp with time zone, needs_approval boolean, approval_status text, my_signup_id uuid, my_signup_status text)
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
           s.id, s.status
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
$function$;

-- needs_approval here means "show what Tara decided": true only for a child
-- with an answer or a request already on file, so Approved still shows and no
-- app offers Request Approval any more.
create or replace function public.junior_programs_for_child(p_child uuid)
 RETURNS TABLE(id uuid, name text, description text, age_guidance text, needs_approval boolean, sort_order integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c public.players;
  ny date := (now() at time zone 'America/New_York')::date;
begin
  c := public.junior_own_child(p_child);
  return query
    select g.id, g.name, g.description, g.age_guidance,
           g.needs_approval and exists (select 1 from public.program_approvals a              -- 0073
                                         where a.player_id = c.id and a.program_id = g.id),   -- 0073
           g.sort_order
      from public.junior_programs g
     where g.active
       and (public.junior_age_fits(g.age_guidance, c.date_of_birth)
            or exists (select 1 from public.program_approvals a
                        where a.player_id = c.id and a.program_id = g.id
                          and a.status in ('requested', 'approved'))
            or exists (select 1 from public.junior_session_signups s
                         join public.junior_sessions j on j.id = s.session_id
                        where s.player_id = c.id and s.status in ('requested', 'in') and j.program_id = g.id   -- 0073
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
$function$;

-- A sign-up she never answered leaves Bookings when its session is over.
create or replace FUNCTION public.my_junior_bookings()
 RETURNS TABLE(kind text, id uuid, child_id uuid, child_first_name text, session_id uuid, program_name text, title text, weekday smallint, class_date date, start_time time without time zone, end_time time without time zone, status text, price_cents integer, paid boolean, cant_attend date[])
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  return query
    select 'session'::text, s.id, p.id, p.first_name, j.id, g.name, j.title, j.weekday,
           null::date, j.start_time, j.end_time, s.status, s.price_cents, s.paid_at is not null,
           array(select a.class_date from public.junior_session_absences a where a.signup_id = s.id order by 1)
      from public.junior_session_signups s
      join public.players p on p.id = s.player_id
      join public.junior_sessions j on j.id = s.session_id
      join public.junior_programs g on g.id = j.program_id
     where p.account_id = auth.uid() and p.kind = 'junior' and p.is_active
       and (s.status <> 'requested' or now() < public.junior_class_ends_at(j.id, j.last_date))   -- 0073
    union all
    select 'dropin'::text, d.id, p.id, p.first_name, j.id, g.name, j.title, j.weekday,
           d.class_date, j.start_time, j.end_time, d.status, d.price_cents, d.paid_at is not null,
           null::date[]
      from public.junior_dropins d
      join public.players p on p.id = d.player_id
      join public.junior_sessions j on j.id = d.session_id
      join public.junior_programs g on g.id = j.program_id
     where p.account_id = auth.uid() and p.kind = 'junior' and p.is_active
     order by 3, 1, 10, 5;
end;
$function$
;

create or replace function public.remove_my_child(p_child uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  perform 1 from public.players p
   where p.id = p_child and p.account_id = auth.uid() and p.kind = 'junior' and p.is_active
   for update;
  if not found then
    raise exception 'not_your_child' using errcode = '42501';
  end if;
  -- A spot still to come, or a late request Tara has not answered, is on
  -- her side: the parent cancels it first.
  if exists (select 1 from public.registrations r
               join public.clinics c on c.id = r.clinic_id
              where r.player_id = p_child and c.starts_at > now()
                and r.status in ('in', 'pool', 'response_needed'))
     or exists (select 1 from public.late_requests l
                  join public.clinics c on c.id = l.clinic_id
                 where l.player_id = p_child and l.status = 'pending' and c.ends_at > now())
     -- 20261203000002: a session still running, or a drop-in still to come.
     or exists (select 1 from public.junior_session_signups s
                 where s.player_id = p_child and s.status in ('requested', 'in')     -- 0073
                   and now() < public.junior_class_ends_at(s.session_id,
                                 (select j.last_date from public.junior_sessions j where j.id = s.session_id)))
     or exists (select 1 from public.junior_dropins d
                 where d.player_id = p_child and d.status in ('requested', 'approved')
                   and now() < public.junior_class_starts_at(d.session_id, d.class_date)) then
    raise exception 'child_has_upcoming' using errcode = 'P0001';
  end if;
  update public.players p set is_active = false
   where p.id = p_child and p.is_active;
end;
$function$;

-- ============================================================ 3. Tara
-- Every sign-up that waits for her, and every one she said no to: one
-- session's, or all. One whose session is over is past answering.
create function public.admin_junior_signup_requests(p_session uuid default null)
returns table (signup_id uuid, session_id uuid, program_name text, title text, weekday smallint,
               start_time time, first_date date, last_date date,
               child_id uuid, child_first_name text, child_last_name text, age integer,
               parent_account_id uuid, parent_first_name text, parent_last_name text, parent_phone text,
               status text, requested_at timestamptz, decided_at timestamptz,
               signed_up integer, capacity integer)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select s.id, j.id, g.name, j.title, j.weekday, j.start_time, j.first_date, j.last_date,
           p.id, p.first_name, p.last_name, public.player_age(p.date_of_birth),
           a.id, a.first_name, a.last_name, a.phone,
           s.status, s.signed_up_at, s.decided_at,
           (select count(*) from public.junior_session_signups x
             where x.session_id = j.id and x.status = 'in')::int, j.capacity
      from public.junior_session_signups s
      join public.junior_sessions j on j.id = s.session_id
      join public.junior_programs g on g.id = j.program_id
      join public.players p  on p.id = s.player_id
      join public.accounts a on a.id = s.account_id
     where (s.status = 'declined'
            or (s.status = 'requested' and now() < public.junior_class_ends_at(j.id, j.last_date)))
       and (p_session is null or s.session_id = p_session)
     order by (s.status = 'requested') desc, s.signed_up_at, s.id;
end;
$$;
revoke all on function public.admin_junior_signup_requests(uuid) from public, anon, authenticated;
grant execute on function public.admin_junior_signup_requests(uuid) to authenticated;

-- Her yes or no. The session first, then the sign-up, as every writer takes
-- them. Capacity never blocks her (her page asks first when it is full).
create function public.admin_decide_signup(p_signup uuid, p_approve boolean)
returns table (signup_id uuid, status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  r public.junior_session_signups;
begin
  perform public.require_admin();
  if p_approve is null then
    raise exception 'decision_required' using errcode = '22023';
  end if;
  perform 1 from public.junior_sessions j
   where j.id = (select s.session_id from public.junior_session_signups s where s.id = p_signup)
     for update;
  -- After the last class a yes would charge for nothing and tell the parent
  -- the child is in.
  if exists (select 1 from public.junior_session_signups s
               join public.junior_sessions j on j.id = s.session_id
              where s.id = p_signup and s.status = 'requested'
                and now() >= public.junior_class_ends_at(j.id, j.last_date)) then
    raise exception 'session_over' using errcode = 'P0001';
  end if;
  update public.junior_session_signups s
     set status = case when p_approve then 'in' else 'declined' end,
         never_in = not p_approve,
         decided_at = now(), decided_by = auth.uid()
   where s.id = p_signup and s.status = 'requested'
  returning s.* into r;
  if not found then
    if exists (select 1 from public.junior_session_signups s where s.id = p_signup) then
      raise exception 'signup_not_open' using errcode = 'P0001';
    end if;
    raise exception 'signup_not_found' using errcode = 'P0002';
  end if;
  if p_approve then
    -- The parent is told by junior_signup_notice, as for any sign-up.
    perform public.junior_signup_covers_dropins(r.session_id, r.player_id);
  elsif exists (select 1 from public.accounts a where a.id = r.account_id and a.deleted_at is null) then
    perform public.notify_account(r.account_id, 'signup_declined', 'player', r.player_id,
      (select p.first_name from public.players p where p.id = r.player_id) || '''s spot in '
      || (select g.name from public.junior_sessions j join public.junior_programs g on g.id = j.program_id
           where j.id = r.session_id)
      || ' wasn''t approved.');
  end if;
  return query select r.id, r.status;
end;
$$;
revoke all on function public.admin_decide_signup(uuid, boolean) from public, anon, authenticated;
grant execute on function public.admin_decide_signup(uuid, boolean) to authenticated;

-- The roster stays the children who are in, or were: her phone (1.1.3) would
-- list a waiting child there as one signed up, and a request taken back was
-- never a sign-up to call canceled.
create or replace function public.admin_junior_session_roster(p_session uuid)
 RETURNS TABLE(signup_id uuid, child_id uuid, child_first_name text, child_last_name text, age integer, parent_account_id uuid, parent_first_name text, parent_last_name text, parent_phone text, status text, source text, was_member boolean, price_cents integer, price_set_by_admin boolean, fee_state text, payment_id uuid, failure_code text, signed_up_at timestamp with time zone, canceled_at timestamp with time zone, cant_attend date[], no_shows date[])
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  perform public.require_admin();
  return query
    select s.id, p.id, p.first_name, p.last_name, public.player_age(p.date_of_birth),
           a.id, a.first_name, a.last_name, a.phone,
           s.status, s.source, s.was_member, s.price_cents, s.price_set_by_admin,
           public.junior_fee_state(s.id, null), f.id, f.failure_code, s.signed_up_at, s.canceled_at,
           array(select x.class_date from public.junior_session_absences x where x.signup_id = s.id order by 1),
           array(select n.class_date from public.junior_session_no_shows n
                  where n.signup_id = s.id and n.no_show order by 1)
      from public.junior_session_signups s
      join public.players p  on p.id = s.player_id
      join public.accounts a on a.id = s.account_id
      left join lateral (select x.id, x.failure_code from public.payments x
                          where x.junior_signup_id = s.id and x.kind <> 'refund'
                            and x.replaced_at is null
                          order by x.created_at desc, x.id desc limit 1) f on true
     where s.session_id = p_session and s.status in ('in', 'canceled') and not s.never_in   -- 0073
     order by (s.status = 'canceled'), p.last_name, p.first_name, s.signed_up_at;
end;
$function$;

-- Her Add on a child who is waiting is her yes to that sign-up. After her own
-- no it replaces the no, so a later Remove does not bring the no back.
create or replace function public.admin_add_to_session(p_session uuid, p_child uuid)
 RETURNS TABLE(signup_id uuid, status text, price_cents integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c public.players;
  j public.junior_sessions;
  m boolean;
  v_id uuid;
  v_price integer;
begin
  perform public.require_admin();
  select * into c from public.players p where p.id = p_child and p.kind = 'junior' and p.is_active for key share;
  if not found then
    raise exception 'child_not_found' using errcode = 'P0002';
  end if;
  select * into j from public.junior_sessions where id = p_session for update;
  if not found then
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;
  if j.status = 'canceled' then
    raise exception 'session_canceled' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.junior_session_signups s
              where s.session_id = p_session and s.player_id = p_child and s.status = 'in') then
    raise exception 'already_signed_up' using errcode = 'P0001';
  end if;
  update public.junior_session_signups s                                -- 0073
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where s.session_id = p_session and s.player_id = p_child and s.status = 'declined';
  update public.junior_session_signups s                                -- 0073
     set status = 'in', never_in = false, decided_at = now(), decided_by = auth.uid()
   where s.session_id = p_session and s.player_id = p_child and s.status = 'requested'
  returning s.id, s.price_cents into v_id, v_price;
  if found then
    perform public.junior_signup_covers_dropins(p_session, p_child);
    return query select v_id, 'in'::text, v_price;
    return;
  end if;
  m := public.family_is_member(c.account_id);
  v_price := case when m then j.member_price_cents else j.nonmember_price_cents end;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (p_session, p_child, c.account_id, 'in', 'tara', m, v_price)
  returning id into v_id;
  perform public.junior_signup_covers_dropins(p_session, p_child);   -- M2
  return query select v_id, 'in'::text, v_price;
end;
$function$;

-- The parent's "is in" line at her yes: the same one a sign-up sends
-- (junior_signup_notice, 20261210000006, unchanged).
create trigger junior_signup_approved_notice
  after update of status on public.junior_session_signups
  for each row when (old.status = 'requested' and new.status = 'in')
  execute function public.junior_signup_notice();

-- A canceled session tells and closes the waiting ones too.
create or replace function public.admin_cancel_junior_session(p_session uuid)
 RETURNS junior_sessions
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v public.junior_sessions;
  v_name text;
  r record;
begin
  perform public.require_admin();
  update public.junior_sessions
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid(), updated_at = now()
   where id = p_session and status in ('draft', 'published')
  returning * into v;
  if not found then
    if exists (select 1 from public.junior_sessions where id = p_session) then
      raise exception 'session_canceled' using errcode = 'P0001';
    end if;
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;

  -- Before the bookings below are canceled: they are who to tell.
  if v.published_at is not null then
    select coalesce(nullif(btrim(v.title), ''), g.name) into v_name
      from public.junior_programs g where g.id = v.program_id;
    for r in
      select x.account_id, (array_agg(x.player_id order by x.player_id))[1] as player_id
        from (
          select s.account_id, s.player_id
            from public.junior_session_signups s
           where s.session_id = p_session and s.status in ('requested', 'in')     -- 0073
          union all
          select d.account_id, d.player_id
            from public.junior_dropins d
           where d.session_id = p_session and d.status in ('requested', 'approved')
             and now() < public.junior_class_ends_at(p_session, d.class_date)
          union all
          select a.id, (select p.id from public.players p
                         where p.account_id = a.id
                         order by (p.kind = 'adult') desc, p.is_active desc, p.created_at, p.id
                         limit 1)
            from public.accounts a
           where a.role = 'pro'
        ) x
        join public.accounts a on a.id = x.account_id and a.deleted_at is null
       group by x.account_id
    loop
      perform public.notify_account(r.account_id, 'clinic_canceled', 'player', r.player_id,
        v_name || ' has been canceled.');
    end loop;
  end if;

  update public.junior_session_signups
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where session_id = p_session and status in ('requested', 'in');               -- 0073
  -- L2: every request still open, and every approved drop-in still to be
  -- played. An approved one already played keeps owing.
  update public.junior_dropins d
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where d.session_id = p_session
     and (d.status = 'requested'
          or (d.status = 'approved' and now() < public.junior_class_ends_at(p_session, d.class_date)));

  update public.payments p
     set status = 'canceled', failure_reason = 'session_canceled'
   where p.status = 'pending' and p.kind <> 'refund' and p.stripe_payment_intent_id is null
     and p.first_attempted_at is null
     and (p.junior_signup_id in (select s.id from public.junior_session_signups s
                                  where s.session_id = p_session and s.status = 'canceled')
       or p.junior_dropin_id in (select d.id from public.junior_dropins d
                                  where d.session_id = p_session and d.status = 'canceled'));
  -- One already tried may have reached Stripe. Left pending, the next Charge
  -- would send it again, so it is held for her to look up: Went through or
  -- Did not go through (admin_resolve_held_payment).
  update public.payments p
     set status = 'processing', failure_reason = 'retry_window_passed'
   where p.status = 'pending' and p.kind <> 'refund'
     and (p.junior_signup_id in (select s.id from public.junior_session_signups s
                                  where s.session_id = p_session and s.status = 'canceled')
       or p.junior_dropin_id in (select d.id from public.junior_dropins d
                                  where d.session_id = p_session and d.status = 'canceled'));
  return v;
end;
$function$;

-- ============================================================ 4. what follows the family
-- A waiting sign-up keeps the family's price and the family's account, as a
-- waiting drop-in date does, so her yes makes a right one.
create or replace function public.follow_junior_membership(p_child uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  m boolean;
begin
  select is_member into m from public.players where id = p_child;
  perform 1 from public.junior_session_signups where player_id = p_child order by id for update;
  perform 1 from public.junior_dropins where player_id = p_child order by id for update;
  update public.junior_session_signups s
     set was_member = m,
         price_cents = case when m then j.member_price_cents else j.nonmember_price_cents end
    from public.junior_sessions j
   where j.id = s.session_id and s.player_id = p_child
     and s.status in ('requested', 'in') and s.was_member is distinct from m   -- 0073
     and not s.price_set_by_admin and s.paid_at is null
     and j.status <> 'canceled'
     and now() < public.junior_class_ends_at(j.id, j.last_date)        -- M1
     and not public.junior_has_live_fee(s.id, null);
  update public.junior_dropins d
     set was_member = m,
         price_cents = case when m then j.dropin_member_price_cents else j.dropin_nonmember_price_cents end
    from public.junior_sessions j
   where j.id = d.session_id and d.player_id = p_child
     and d.status in ('requested', 'approved') and d.was_member is distinct from m
     and not d.price_set_by_admin and d.paid_at is null
     and j.status <> 'canceled'                                         -- M1
     and now() < public.junior_class_ends_at(d.session_id, d.class_date)
     and not public.junior_has_live_fee(null, d.id);
end;
$function$;

create or replace function public.junior_membership_follows()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  -- S3: a child moved to another family is that family's to pay for, from
  -- here on: unpaid bookings with no fee on its way and still to come.
  if old.account_id is distinct from new.account_id then
    perform 1 from public.junior_session_signups where player_id = new.id order by id for update;
    perform 1 from public.junior_dropins where player_id = new.id order by id for update;
    update public.junior_session_signups s
       set account_id = new.account_id
      from public.junior_sessions j
     where j.id = s.session_id and s.player_id = new.id and s.status in ('requested', 'in')   -- 0073
       and s.paid_at is null and not public.junior_has_live_fee(s.id, null)
       and now() < public.junior_class_ends_at(j.id, j.last_date);
    update public.junior_dropins d
       set account_id = new.account_id
     where d.player_id = new.id and d.status in ('requested', 'approved')
       and d.paid_at is null and not public.junior_has_live_fee(null, d.id)
       and now() < public.junior_class_ends_at(d.session_id, d.class_date);
  end if;
  if old.is_member is distinct from new.is_member then
    perform public.follow_membership(new.id);
    perform public.follow_junior_membership(new.id);
  end if;
  return null;
end;
$function$;

create or replace function public.accounts_deleted_cancel_junior()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  -- L1: the family's players first, adult then children by id, the order
  -- Tara's membership switch takes them, before any booking.
  perform 1 from public.players p where p.account_id = new.id
   order by (p.kind = 'adult') desc, p.id for no key update;
  update public.junior_session_signups s
     set status = 'canceled', canceled_at = now(), canceled_by = new.id
    from public.junior_sessions j
   where j.id = s.session_id and s.account_id = new.id
     and (s.status = 'requested'                                        -- 0073
          or (s.status = 'in' and now() < public.junior_class_ends_at(j.id, j.last_date)));
  update public.junior_dropins d
     set status = 'canceled', canceled_at = now(), canceled_by = new.id
   where d.account_id = new.id and d.status in ('requested', 'approved')
     and now() < public.junior_class_starts_at(d.session_id, d.class_date);
  update public.payments p
     set status = 'canceled', failure_reason = 'account_deleted'
   where p.account_id = new.id and p.status = 'pending' and p.kind <> 'refund'
     and p.stripe_payment_intent_id is null
     and (p.junior_signup_id in (select s.id from public.junior_session_signups s where s.status = 'canceled')
       or p.junior_dropin_id in (select d.id from public.junior_dropins d where d.status = 'canceled'));
  return null;
end;
$function$;
