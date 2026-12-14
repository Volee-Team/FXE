-- 20261213000001_dropins_follow_approval.sql
--
-- Decision 0070 (Tara, 2026-12-13): "The only players that need approval
-- is junior elite and elite. Not red dot." Until now every drop-in date a
-- parent asked for waited for her (decision 0063: each date needs her
-- approval). Now a program's own switch, junior_programs.needs_approval,
-- decides it:
--
--   1. A program that needs approval (Elite, Junior Elite): unchanged. Every
--      date is 'requested', even for a child Tara approved for the program.
--   2. A program that does not: a date with space is 'approved' at once
--      (decided_at now, decided_by null: nobody decided, the rule did). A
--      date without space is 'requested' and goes to Tara as before (full
--      days still come to her).
--   3. Tara's alert (dropin_request, 20261211000004) names only the dates
--      that wait for her. A date approved at once tells her nothing (it is
--      on her roster) and tells the parent nothing (they tapped it and see
--      it on screen). admin_decide_dropin's notice to the parent is for her
--      approval and is not sent here.
--
-- Space on a date is the cap minus who is on that class: children signed up
-- ('in') less those who said they can't attend that date, approved drop-ins
-- that date, and walk-ins not yet linked to a child that date (a linked one
-- is already counted as its drop-in or sign-up, 20261210000005). The first
-- three are the numbers Tara's roster shows against the cap
-- (admin_junior_session_days); there is no other definition of a full date.
-- Requested dates hold no place, as before.
--
-- Two parents taking the last place on one date at once: the session row is
-- locked FOR UPDATE (was FOR SHARE), as junior_sign_up does for the cap, so
-- the second waits for the first to commit and then counts its drop-in
-- (junior_dropin_space_race.sh). The insert is its own statement, so it
-- reads after the wait.
--
-- A second tap on a date already asked for changes nothing, as before: a
-- date waiting for Tara is not approved by tapping again.
--
-- The body is 20261211000004's with only the lines marked "-- 0070" added
-- or changed. Charging (admin_charge_junior_dropin) asks only for status
-- 'approved', so a date approved here is charged like one Tara approved.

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
  v_new   date[];                                                       -- 203
  v_days  text;                                                         -- 203
  v_body  text;                                                         -- 203
  v_admin uuid;                                                         -- 203
  v_asks  boolean;                                                      -- 0070
begin
  c := public.junior_own_child(p_child);
  perform public.junior_require_waiver(p_child);
  perform public.junior_require_card(auth.uid());

  select * into j from public.junior_sessions where id = p_session for update;   -- 0070
  if not found or j.status = 'draft'
     or not exists (select 1 from public.junior_programs g where g.id = j.program_id and g.active) then   -- L5
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;
  if j.status = 'canceled' then
    raise exception 'session_canceled' using errcode = 'P0001';
  end if;
  -- Any time once published (Tara, 2026-12-01, question 176: "Drop ins
  -- anytime"); her approval is the gate. Was: from public_opens_at.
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

  foreach d in array p_dates loop
    if d is null or not public.junior_is_class_date(p_session, d) then
      raise exception 'not_a_class_date' using errcode = 'P0001';
    end if;
    if now() >= public.junior_class_starts_at(p_session, d) then
      raise exception 'class_started' using errcode = 'P0001';
    end if;
    if exists (select 1 from public.junior_dropins x
                where x.session_id = p_session and x.player_id = p_child
                  and x.class_date = d and x.status = 'declined') then
      raise exception 'dropin_declined' using errcode = 'P0001';
    end if;
  end loop;

  m := public.family_is_member(c.account_id);
  v_price := case when m then j.dropin_member_price_cents else j.dropin_nonmember_price_cents end;
  -- 0070: a program that needs approval asks Tara for every date.
  select g.needs_approval into v_asks from public.junior_programs g where g.id = j.program_id;   -- 0070
  -- A date already asked for or approved is left as it is: a second tap
  -- changes nothing (hard rule 3).
  -- 203: the dates this call actually created, for Tara's notification.
  -- 0070: only those that wait for her ('requested').
  with ins as (                                                         -- 203
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents,
                                     decided_at)                                                    -- 0070
  select p_session, p_child, auth.uid(), x.d,
         case when v_asks or not sp.open then 'requested' else 'approved' end, m, v_price,         -- 0070
         case when v_asks or not sp.open then null else now() end                                   -- 0070
    from (select distinct unnest(p_dates) as d) x
    cross join lateral (                                                                            -- 0070
      select j.capacity                                                                             -- 0070
             - (select count(*) from public.junior_session_signups s                               -- 0070
                 where s.session_id = p_session and s.status = 'in')                                -- 0070
             + (select count(*) from public.junior_session_absences a                              -- 0070
                  join public.junior_session_signups s on s.id = a.signup_id                       -- 0070
                 where s.session_id = p_session and s.status = 'in' and a.class_date = x.d)         -- 0070
             - (select count(*) from public.junior_dropins y                                       -- 0070
                 where y.session_id = p_session and y.class_date = x.d and y.status = 'approved')   -- 0070
             - (select count(*) from public.junior_walkins w                                       -- 0070
                 where w.session_id = p_session and w.class_date = x.d                              -- 0070
                   and w.player_id is null and w.removed_at is null) > 0 as open) sp                -- 0070
  on conflict (session_id, player_id, class_date) where status in ('requested', 'approved') do nothing
  returning class_date, status)                                                                     -- 0070
  select array_agg(i.class_date order by i.class_date) filter (where i.status = 'requested')       -- 0070
    into v_new from ins i;                                                                          -- 0070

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
