-- 20261201000004_juniors_tara_answers_1201.sql
--
-- Tara's answers of 2026-12-01 to the juniors questions (decision 0063,
-- "Tara's answers"), relayed by John. Only the three with a database
-- consequence are here; the rest confirm defaults already built.
--
--   176  "Drop ins anytime": a parent may ask for a drop-in as soon as the
--        session is published, no longer from its public opening. Tara's
--        approval is the gate, and nothing shows a parent the cap or the
--        count ("I don't want juniors or their parents to see how many we
--        are taking / capping at").
--   186  Approving a drop-in tells the parent, in her words: "We have space
--        today at 4pm! See you then". "today" and "4pm" are the class's own
--        day and start time: "today" when the class is today in New York,
--        otherwise "on Monday, January 12". The filled-in template waits
--        for John's approval (docs/copy-review.md) before any build ships
--        it. No notification on a decline: she gave none.
--   185  "Junior shows": junior session fees count on the board report,
--        dated by the session's first class. "Is it easy to NOT show drop
--        ins tho on the report?": yes, drop-in fees stay off.
--
-- Each function below is the previous body with only the marked lines
-- changed (junior_request_dropins from 20261201000003, admin_decide_dropin
-- from 20261201000002, admin_board_report from 20260929000004).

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
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  select p_session, p_child, auth.uid(), x.d, 'requested', m, v_price
    from (select distinct unnest(p_dates) as d) x
  on conflict (session_id, player_id, class_date) where status in ('requested', 'approved') do nothing;

  return query
    select x.id, x.class_date, x.status, x.price_cents
      from public.junior_dropins x
     where x.session_id = p_session and x.player_id = p_child
       and x.class_date = any (p_dates) and x.status in ('requested', 'approved')
     order by x.class_date;
end;
$$;

-- The words of a drop-in approval (186). Internal: no client calls it.
create or replace function public.junior_dropin_approved_text(p_session uuid, p_date date)
returns text
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  t time;
  v_when text;
  v_time text;
begin
  select j.start_time into t from public.junior_sessions j where j.id = p_session;
  v_when := case when p_date = (now() at time zone 'America/New_York')::date
                 then 'today'
                 else 'on ' || to_char(p_date, 'FMDay, FMMonth FMDD') end;
  v_time := to_char(t, 'FMHH12')
            || case when extract(minute from t) = 0 then '' else to_char(t, ':MI') end
            || lower(to_char(t, 'AM'));
  return 'We have space ' || v_when || ' at ' || v_time || '! See you then';
end;
$$;
revoke all on function public.junior_dropin_approved_text(uuid, date) from public, anon, authenticated;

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
  -- 186: the parent hears an approval, about their child (a 'player' note,
  -- as level_request). A deleted account is told nothing.
  if p_approve and exists (select 1 from public.accounts a
                            where a.id = r.account_id and a.deleted_at is null) then
    perform public.notify_account(r.account_id, 'dropin_approved', 'player', r.player_id,
                                  public.junior_dropin_approved_text(r.session_id, r.class_date));
  end if;
  return query select p_dropin, v;
end;
$$;

create or replace function public.admin_board_report(p_from date, p_to date)
 RETURNS TABLE(period_from date, period_to date, member_attendances integer, nonmember_attendances integer, member_players integer, nonmember_players integer, clinics integer, fees_due_cents bigint, collected_cents bigint, board_share_cents bigint, board_share_of_due_cents bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
-- Every column reference below is qualified: in plpgsql the RETURNS TABLE
-- names (clinics, collected_cents, ...) are variables, and an unqualified
-- column of the same name would be ambiguous.
declare
  v_pct numeric := public.board_share_percent();
begin
  perform public.require_admin();
  if p_from is null or p_to is null or p_from > p_to then
    raise exception 'invalid_period' using errcode = '22023';
  end if;

  return query
  with attended as (
    select r.player_id,
           r.clinic_id,
           (r.was_member is true)  as member,
           r.price_cents_charged   as cents
      from public.registrations r
      join public.clinics c on c.id = r.clinic_id
     where r.status = 'in'
       and not r.no_show
       and c.status <> 'canceled'
       and c.ends_at <= now()
       and (c.starts_at at time zone 'America/New_York')::date between p_from and p_to
  ),
  fees as (
    select p.id, p.amount_cents,
           -- A lost dispute: what Stripe withdrew for it left (20260928200001).
           case when p.dispute_status = 'lost' then p.dispute_withdrawn_cents else 0 end as lost_cents
      from public.payments p
      join public.registrations r on r.id = p.registration_id
      join public.clinics c       on c.id = r.clinic_id
     where p.status = 'succeeded'
       and p.kind in ('clinic_fee', 'late_cancel', 'no_show')
       and p.livemode is not false          -- test mode is not income (20260927200001)
       and (c.starts_at at time zone 'America/New_York')::date between p_from and p_to
    union all
    -- Junior session fees (Tara, 2026-12-01, question 185: "Junior shows"),
    -- dated by the session's first class. Drop-in fees stay off ("Is it
    -- easy to NOT show drop ins tho on the report?").
    select p.id, p.amount_cents,
           case when p.dispute_status = 'lost' then p.dispute_withdrawn_cents else 0 end as lost_cents
      from public.payments p
      join public.junior_session_signups s on s.id = p.junior_signup_id
      join public.junior_sessions j        on j.id = s.session_id
     where p.status = 'succeeded'
       and p.kind = 'session_fee'
       and p.livemode is not false
       and j.first_date between p_from and p_to
  ),
  session_due as (
    -- What session sign-ups owe once the session has begun, as `attended`
    -- counts a clinic once it has ended. Not in the attendance counts.
    select coalesce(sum(s.price_cents), 0)::bigint as cents
      from public.junior_session_signups s
      join public.junior_sessions j on j.id = s.session_id
     where s.status = 'in'
       and j.status <> 'canceled'
       and j.first_date between p_from and p_to
       and public.junior_class_starts_at(j.id, j.first_date) <= now()
  ),
  refunded as (
    select x.amount_cents
      from public.payments x
      join fees f on f.id = x.refunds_payment_id
     where x.kind = 'refund'
       and x.status = 'succeeded'
       and x.livemode is not false
  ),
  att as (
    select count(*) filter (where a.member)                        as m_att,
           count(*) filter (where not a.member)                    as n_att,
           count(distinct a.player_id) filter (where a.member)     as m_ppl,
           count(distinct a.player_id) filter (where not a.member) as n_ppl,
           count(distinct a.clinic_id)                             as n_clinics,
           (coalesce(sum(a.cents), 0) + (select sd.cents from session_due sd))::bigint as due
      from attended a
  ),
  income as (
    select (coalesce((select sum(f.amount_cents) from fees f), 0)
          - coalesce((select sum(x.amount_cents) from refunded x), 0)
          - coalesce((select sum(f.lost_cents) from fees f), 0))::bigint as got
  )
  select p_from,
         p_to,
         t.m_att::int,
         t.n_att::int,
         t.m_ppl::int,
         t.n_ppl::int,
         t.n_clinics::int,
         t.due,
         i.got,
         -- Half up in both signs: floor(x + 0.5). Postgres round() on numeric
         -- goes half AWAY from zero, which is half down below zero; collected
         -- is only negative on bad data, but the rule is the rule.
         floor(i.got * v_pct / 100.0 + 0.5)::bigint,
         floor(t.due * v_pct / 100.0 + 0.5)::bigint
    from att t
   cross join income i;
end;
$function$;
