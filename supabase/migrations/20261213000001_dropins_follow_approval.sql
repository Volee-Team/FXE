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
--   2. A program that does not: a date is 'approved' at once (decided_at
--      now, decided_by null: nobody decided, the rule did) only when all of
--      these hold, and 'requested' for Tara as before otherwise (full days
--      still come to her):
--        a. the date has space (below);
--        b. this family could register for the session now, as
--           junior_sign_up decides it: a session with sign-up open asks
--           until the member opening for a member family and the public one
--           for any other (a drop-in-only session has no window);
--        c. no other child of this account already holds an approved
--           drop-in on that class. Without it a parent could ask for one
--           child after another and read the cap off the answers (hard
--           rule 1: no parent learns a cap or a count).
--      The CASE is written closed: anything unknown is 'requested'.
--   3. Tara's alert (dropin_request, 20261211000004) names only the dates
--      that wait for her. A date approved at once tells her nothing (it is
--      on her roster).
--   4. The parent gets Tara's approval words for each date approved at once
--      (dropin_approved, junior_dropin_approved_text, as admin_decide_dropin
--      sends): a record, and apps 1.1.0 to 1.1.2 still say "Tara will
--      confirm each date." Not under the 24-hour cap: that cap is on what a
--      parent puts on Tara's phone, and this goes to the parent.
--
-- Space on a date is the cap minus who is on that class: children signed up
-- ('in') less those who said they can't attend that date (an absence frees
-- no place when the same child came anyway, as a live walk-in linked to
-- them), approved drop-ins that date, and walk-ins not yet linked to a
-- child that date (a linked one is already counted as its drop-in or
-- sign-up, 20261210000005). The first three are the numbers Tara's roster
-- shows against the cap (admin_junior_session_days); there is no other
-- definition of a full date. Requested dates hold no place, as before.
--
-- Two writers taking the last place on one date at once: the session row is
-- locked FOR UPDATE (was FOR SHARE), as junior_sign_up does for the cap, so
-- the second waits for the first to commit and then counts its drop-in
-- (junior_dropin_space_race.sh). The insert is its own statement, so it
-- reads after the wait. admin_decide_dropin now takes the same lock before
-- its update (session first, then the drop-in, the order every other writer
-- takes), so Tara's approval and a parent's date approved at once are
-- counted one after the other too. Capacity still never blocks Tara.
--
-- A second tap on a date already asked for changes nothing, as before: a
-- date waiting for Tara is not approved by tapping again.
--
-- Accepted for now (decision 0070, question 208): after registration opens
-- a sign-up counts only sign-ups, not approved drop-ins, so a date can go
-- over the cap, as when Tara approves past it today; and Tara cannot take
-- back a date approved at once (she still decides whether to charge it).
--
-- Each function is the previous body with only the lines marked "-- 0070"
-- added or changed: junior_request_dropins from 20261211000004,
-- admin_decide_dropin from 20261210000006. Charging
-- (admin_charge_junior_dropin) asks only for status 'approved', so a date
-- approved here is charged like one Tara approved.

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
  v_early boolean;                                                      -- 0070
  v_ok    date[];                                                       -- 0070
  v_d     date;                                                         -- 0070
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
  -- anytime"). Was: from public_opens_at.                              -- 0070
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
  -- 0070: before this family could register, every date asks Tara (junior_sign_up's window).
  v_early := j.signup_open and (now() < j.member_opens_at or (not m and now() < j.public_opens_at));   -- 0070
  -- A date already asked for or approved is left as it is: a second tap
  -- changes nothing (hard rule 3).
  -- 203: the dates this call actually created, for Tara's notification.
  -- 0070: only those that wait for her ('requested').
  with ins as (                                                         -- 203
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents,
                                     decided_at)                                                    -- 0070
  select p_session, p_child, auth.uid(), x.d,
         case when not v_asks and not v_early and not sp.family_dup and sp.open                     -- 0070
              then 'approved' else 'requested' end, m, v_price,                                     -- 0070
         case when not v_asks and not v_early and not sp.family_dup and sp.open                     -- 0070
              then now() end                                                                        -- 0070
    from (select distinct unnest(p_dates) as d) x
    cross join lateral (                                                                            -- 0070
      select j.capacity                                                                             -- 0070
             - (select count(*) from public.junior_session_signups s                               -- 0070
                 where s.session_id = p_session and s.status = 'in')                                -- 0070
             + (select count(*) from public.junior_session_absences a                              -- 0070
                  join public.junior_session_signups s on s.id = a.signup_id                       -- 0070
                 where s.session_id = p_session and s.status = 'in' and a.class_date = x.d          -- 0070
                   and not exists (select 1 from public.junior_walkins v                            -- 0070
                                    where v.session_id = p_session and v.class_date = x.d           -- 0070
                                      and v.player_id = s.player_id and v.removed_at is null))      -- 0070
             - (select count(*) from public.junior_dropins y                                       -- 0070
                 where y.session_id = p_session and y.class_date = x.d and y.status = 'approved')   -- 0070
             - (select count(*) from public.junior_walkins w                                       -- 0070
                 where w.session_id = p_session and w.class_date = x.d                              -- 0070
                   and w.player_id is null and w.removed_at is null) > 0 as open,                   -- 0070
           exists (select 1 from public.junior_dropins f                                            -- 0070
                     join public.players fp on fp.id = f.player_id                                  -- 0070
                    where f.session_id = p_session and f.class_date = x.d                           -- 0070
                      and f.status = 'approved' and fp.account_id = c.account_id) as family_dup) sp -- 0070
  on conflict (session_id, player_id, class_date) where status in ('requested', 'approved') do nothing
  returning class_date, status)                                                                     -- 0070
  select array_agg(i.class_date order by i.class_date) filter (where i.status = 'requested'),      -- 0070
         array_agg(i.class_date order by i.class_date) filter (where i.status = 'approved')        -- 0070
    into v_new, v_ok from ins i;                                                                    -- 0070

  -- 0070: each date approved at once, the parent's record in Tara's words,
  -- as her approval sends it (admin_decide_dropin). No cap: it is theirs.
  foreach v_d in array coalesce(v_ok, '{}'::date[]) loop                                           -- 0070
    perform public.notify_account(auth.uid(), 'dropin_approved', 'player', p_child,                -- 0070
                                  public.junior_dropin_approved_text(p_session, v_d));              -- 0070
  end loop;                                                                                         -- 0070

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

create or replace function public.admin_decide_dropin(p_dropin uuid, p_approve boolean)
returns table (dropin_id uuid, status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v text;
  r public.junior_dropins;                                              -- 186
begin
  perform public.require_admin();
  if p_approve is null then
    raise exception 'decision_required' using errcode = '22023';
  end if;
  -- 0070: the session first, then the drop-in, as every writer takes them,
  -- so a parent's date approved at once counts this approval (or waits for
  -- it). Capacity still never blocks Tara.
  perform 1 from public.junior_sessions j                               -- 0070
   where j.id = (select d.session_id from public.junior_dropins d where d.id = p_dropin)   -- 0070
     for update;                                                        -- 0070
  update public.junior_dropins d
     set status = case when p_approve then 'approved' else 'declined' end,
         decided_at = now(), decided_by = auth.uid()
   where d.id = p_dropin and d.status = 'requested'
  returning d.* into r;                                                 -- 186
  if not found then
    if exists (select 1 from public.junior_dropins d where d.id = p_dropin) then
      raise exception 'dropin_not_open' using errcode = 'P0001';
    end if;
    raise exception 'dropin_not_found' using errcode = 'P0002';
  end if;
  v := r.status;                                                        -- 186
  -- 186: the parent hears the answer, about their child (a 'player' note,
  -- as level_request). A deleted account is told nothing.
  if exists (select 1 from public.accounts a
              where a.id = r.account_id and a.deleted_at is null) then
    if p_approve then
      perform public.notify_account(r.account_id, 'dropin_approved', 'player', r.player_id,
                                    public.junior_dropin_approved_text(r.session_id, r.class_date));
    else                                                                -- 2026-12-10
      perform public.notify_account(r.account_id, 'dropin_declined', 'player', r.player_id,
        (select p.first_name from public.players p where p.id = r.player_id)
        || '''s drop-in on ' || to_char(r.class_date, 'Dy Mon FMDD') || ' wasn''t approved.');
    end if;
  end if;
  return query select p_dropin, v;
end;
$$;
revoke all on function public.admin_decide_dropin(uuid, boolean) from public, anon, authenticated;
grant execute on function public.admin_decide_dropin(uuid, boolean) to authenticated;
