-- 20261210000006_junior_notices.sql
--
-- Question 186 left two moments silent: Tara gave her words for an approved
-- drop-in ("We have space today at 4pm! See you then", 20261203000004) and
-- none for a sign-up going through or a declined drop-in. John approved the
-- wording on 2026-12-10 ("what you have sound good"):
--
--   a sign-up    "Quinn is in Red Dot, Mondays at 4:00 PM, starting Jan 4."
--   a decline    "Quinn's drop-in on Mon Jan 11 wasn't approved."
--
-- Tara names most programs by weekday ("Red Dot Mondays"); there the weekday
-- is not said twice: "Quinn is in Red Dot Mondays at 4:00 PM, starting Jan 4."
-- "Starting" names the first class still to come, so a late join reads true.
--
-- 1. junior_signup_notice(): a trigger after a sign-up row is written as
--    You're In ('in'), from the parent's own sign-up or Tara adding the child
--    (admin_add_to_session), so both paths speak alike. To the account that
--    booked, about the child (a 'player' notice, as the drop-in one).
-- 2. admin_decide_dropin(): 20261203000004's body, and on a decline the
--    parent hears it. A deleted account is told nothing, as for an approval.

-- ----------------------------------------------------------------- 1 ----
create function public.junior_signup_notice()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  j public.junior_sessions;
  v_program text;
  v_child text;
begin
  if new.status <> 'in' or not exists (select 1 from public.accounts a
                                        where a.id = new.account_id and a.deleted_at is null) then
    return null;
  end if;
  select * into j from public.junior_sessions where id = new.session_id;
  select g.name into v_program from public.junior_programs g where g.id = j.program_id;
  select p.first_name into v_child from public.players p where p.id = new.player_id;
  perform public.notify_account(new.account_id, 'session_signed_up', 'player', new.player_id,
    v_child || ' is in ' || v_program
    || case when public.junior_program_day(v_program) = 8
            then ', ' || to_char(j.first_date, 'FMDay') || 's' else '' end
    || ' at ' || to_char(j.start_time, 'FMHH12:MI AM')
    -- The first class still to come: a parent joining in week three is not
    -- told a start date already past (the sql-auditor, 2026-12-10).
    || ', starting ' || to_char(coalesce(
         (select min(d)::date from public.junior_session_dates(j.id) d
           where d::date >= public.new_york_date(now())), j.first_date), 'Mon FMDD') || '.');
  return null;
end;
$$;
comment on function public.junior_signup_notice() is
  'Trigger: tells the booking account a session sign-up went through, in the words John approved 2026-12-10 (question 186).';
create trigger junior_signup_notice
  after insert on public.junior_session_signups
  for each row execute function public.junior_signup_notice();

-- ----------------------------------------------------------------- 2 ----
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

revoke all on function public.junior_signup_notice() from public, anon, authenticated;
