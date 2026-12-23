-- Canceling a juniors session told no parent, and nothing said which paid
-- fees were left to refund.
--
-- admin_cancel_junior_session tells each family with a live sign-up or a
-- drop-in still to come, and every pro, in cancel_clinic's words, once per
-- account. Like cancel_clinic it refuses nothing, and a session never
-- published tells nobody.
--
-- admin_junior_fees_to_follow_up gains the state paid_canceled: a fee paid
-- for a session since canceled, until a refund is made.

create or replace function public.admin_cancel_junior_session(p_session uuid)
returns public.junior_sessions
language plpgsql security definer set search_path = public, pg_temp
as $$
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
           where s.session_id = p_session and s.status = 'in'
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
   where session_id = p_session and status = 'in';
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
$$;

create or replace function public.admin_junior_fees_to_follow_up()
returns table (payment_id uuid, state text, kind public.payment_kind, amount_cents integer,
               signup_id uuid, dropin_id uuid, session_id uuid, program_name text, class_date date,
               child_first_name text, child_last_name text,
               parent_account_id uuid, parent_first_name text, parent_last_name text, parent_phone text,
               failure_code text, failure_reason text, dispute_status text, dispute_due_by timestamptz,
               updated_at timestamptz)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select x.id,
           case when x.dispute_status is not null and x.dispute_status not in ('won', 'lost', 'warning_closed') then 'disputed'
                when x.kind = 'refund' and x.status = 'processing' then 'refund_held'
                when x.kind = 'refund' then 'refund_failed'
                when x.status = 'processing' then 'held'
                when x.status = 'succeeded' then 'paid_canceled'
                else 'failed' end,
           x.kind, x.amount_cents, s.id, d.id, j.id, g.name, d.class_date,
           p.first_name, p.last_name, a.id, a.first_name, a.last_name, a.phone,
           x.failure_code, x.failure_reason, x.dispute_status, x.dispute_due_by, x.updated_at
      from public.payments x
      left join public.junior_session_signups s on s.id = x.junior_signup_id
      left join public.junior_dropins d         on d.id = x.junior_dropin_id
      join public.junior_sessions j  on j.id = coalesce(s.session_id, d.session_id)
      join public.junior_programs g  on g.id = j.program_id
      join public.players p          on p.id = coalesce(s.player_id, d.player_id)
      join public.accounts a         on a.id = x.account_id
     where (x.junior_signup_id is not null or x.junior_dropin_id is not null)
       and public.payment_is_real(x.livemode)
       and (-- held by Stripe, a fee or (S1) a refund
            (x.status = 'processing' and x.failure_reason in ('retry_window_passed', 'idempotency_error'))
            -- S1: a refund that failed, with none tried since
            or (x.kind = 'refund' and x.status = 'failed'
                and not exists (select 1 from public.payments r
                                 where r.refunds_payment_id = x.refunds_payment_id and r.kind = 'refund'
                                   and r.status in ('pending', 'processing', 'succeeded')))
            -- S2: the newest charge of a booking that still owes, declined
            or (x.kind <> 'refund' and x.status = 'failed' and x.resolved_at is null
                and not public.junior_has_live_fee(x.junior_signup_id, x.junior_dropin_id)
                and coalesce(s.paid_at, d.paid_at) is null
                and (s.status = 'in' or d.status = 'approved')
                and not exists (select 1 from public.payments y
                                 where y.kind <> 'refund'
                                   and ((x.junior_signup_id is not null and y.junior_signup_id = x.junior_signup_id)
                                     or (x.junior_dropin_id is not null and y.junior_dropin_id = x.junior_dropin_id))
                                   and (y.created_at, y.id) > (x.created_at, x.id)))
            -- Paid, and the session is canceled: gone once refunded in full,
            -- or once any refund was started after the cancel.
            or (x.kind <> 'refund' and x.status = 'succeeded'
                and j.status = 'canceled' and coalesce(s.status, d.status) = 'canceled'
                and coalesce(x.dispute_status, '') <> 'lost'
                and public.junior_has_live_fee(x.junior_signup_id, x.junior_dropin_id)
                and x.replaced_at is null
                and not exists (select 1 from public.payments r
                                 where r.refunds_payment_id = x.id and r.kind = 'refund'
                                   and r.status in ('pending', 'processing', 'succeeded')
                                   and r.created_at >= j.canceled_at))
            or (x.dispute_status is not null and x.dispute_status not in ('won', 'lost', 'warning_closed')))
     order by x.updated_at, x.id;
end;
$$;
