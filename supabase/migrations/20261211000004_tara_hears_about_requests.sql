-- 20261211000004_tara_hears_about_requests.sql
--
-- Issue #203, ask 1 (Alex agreed 2026-12-11; Tara has been told it is
-- coming). Tara said "Just need to see the requests": a parent's program
-- approval request or drop-in request sat until she happened to open
-- Action Needed. Now each new request tells every admin, as a late request
-- does (request_late_spot, 20261210000002): a notifications row, which the
-- push trigger sends to her phone with the row's body as the lock-screen
-- text. No app build is needed.
--
-- Only a request row that did not exist before tells her: not a second
-- tap, a note added to a waiting request, a request after she decided, her
-- own preapproval (admin_preapprove_program, untouched), or a drop-in date
-- already asked for. A drop-in call tells her once, naming its new dates.
-- A parent's note is never in the words.
--
-- At most 10 notices per parent in any 24 hours (review of PR #206): a
-- parent could otherwise add a child, ask, remove it and repeat, or ask for
-- a drop-in, cancel and ask again, and put their own text on Tara's lock
-- screen without end. Past the cap the request saves exactly as before;
-- only the notice is skipped. The cap lives in junior_request_alert_allowed.
--
-- Admin-facing words are ours (docs/notifications.md: she said "any
-- sensible wording"): the defaults below, one place in each function.
-- Question 196 (docs/questions-for-tara.md) offers her the chance to change them.
--
-- Each function is the previous body with only the lines marked "-- 203"
-- added or changed: request_program_approval from 20261207000002,
-- junior_request_dropins from 20261203000004.

-- Internal: no client calls it. True while the caller's requests have told
-- the admins fewer than v_cap times in the last 24 hours, counting program
-- and drop-in requests about any of the caller's children, removed ones
-- included. A call tells each admin once, so the number of calls is the most
-- any one admin was told: counting per call this way stays right when two
-- calls share a timestamp (one transaction) and when the admins change.
-- The parent's own advisory lock, held to the end of the caller's
-- transaction, makes two requests at once count one after the other, so the
-- cap is exact (request_notify_race.sh). Volatile, so the count after the
-- wait reads what the other request committed.
create or replace function public.junior_request_alert_allowed()
returns boolean
language plpgsql volatile security definer set search_path = public, pg_temp
as $$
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
             and nt.type in ('program_request', 'dropin_request')
             and nt.created_at > now() - interval '24 hours'
           group by nt.account_id) x;
  return v_told < v_cap;
end;
$$;
revoke all on function public.junior_request_alert_allowed() from public, anon, authenticated;

create or replace function public.request_program_approval(p_child uuid, p_program uuid, p_note text default null)
returns table (player_id uuid, program_id uuid, status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_needs boolean;
  v_status text;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');                                 -- 0066
  v_new boolean;                                                                           -- 203
  v_body text;                                                                             -- 203
  v_admin uuid;                                                                            -- 203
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
  -- 203: xmax is 0 only on a row this statement inserted; an added note
  -- returns false, and a conflict that changes nothing returns no row (null).
  insert into public.program_approvals as a (player_id, program_id, status, source, requested_by, requested_at,
                                             request_note)                                -- 0066
  values (p_child, p_program, 'requested', 'parent', auth.uid(), now(), v_note)          -- 0066
  on conflict on constraint program_approvals_pkey do update                               -- 0066
     set request_note = excluded.request_note                                              -- 0066
   where a.status = 'requested' and excluded.request_note is not null                      -- 0066
  returning (a.xmax = 0) into v_new;                                                       -- 203

  -- 203: a new request tells every admin, about the child, under the cap.
  if v_new and public.junior_request_alert_allowed() then
    select ac.first_name || ' ' || ac.last_name || ' asked to approve '
           || p.first_name || ' for ' || g.name || '.'
      into v_body
      from public.accounts ac, public.players p, public.junior_programs g
     where ac.id = auth.uid() and p.id = p_child and g.id = p_program;
    for v_admin in select public.admin_account_ids() loop
      perform public.notify_account(v_admin, 'program_request', 'player', p_child, v_body);
    end loop;
  end if;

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
begin
  c := public.junior_own_child(p_child);
  perform public.junior_require_waiver(p_child);
  perform public.junior_require_card(auth.uid());

  select * into j from public.junior_sessions where id = p_session for share;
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
  -- A date already asked for or approved is left as it is: a second tap
  -- changes nothing (hard rule 3).
  -- 203: the dates this call actually created, for Tara's notification.
  with ins as (                                                         -- 203
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  select p_session, p_child, auth.uid(), x.d, 'requested', m, v_price
    from (select distinct unnest(p_dates) as d) x
  on conflict (session_id, player_id, class_date) where status in ('requested', 'approved') do nothing
  returning class_date)                                                 -- 203
  select array_agg(i.class_date order by i.class_date) into v_new from ins i;   -- 203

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
