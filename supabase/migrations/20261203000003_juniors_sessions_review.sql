-- 20261203000003_juniors_sessions_review.sql
--
-- Decision 0063, "Review". The sql-auditor read 20261203000001 and
-- 20261203000002 before they went anywhere: no critical, one high, two
-- mediums, six lows. Each fix below is pinned by a probe row that went red
-- on 20261203000002 first.
--
--  H1  A junior fee Stripe left held (processing, retry_window_passed), or
--      that was declined or disputed, appeared on none of Tara's money
--      screens: payments_ledger, admin_money_disputes and money_rows all
--      read through registrations, and no junior read returned a payment
--      id for admin_resolve_held_payment or admin_resolve_decline. The
--      shared views stay as the apps on phones read them; instead her
--      juniors roster and drop-in list now carry the fee's payment id and
--      Stripe's code, and admin_junior_fees_to_follow_up lists every held,
--      failed or disputed junior fee with its id (her Action Needed).
--  M1  follow_junior_membership repriced a session that had ended and a
--      drop-in already played (charged after class, so always exposed).
--      Decision 0055: what has ended keeps what it was. Now only a session
--      still running and a drop-in whose class has not ended, as
--      follow_membership's c.ends_at > now().
--  M2  A child signed up for the whole session kept their drop-ins on it,
--      so one class could be charged twice and counted twice. Signing up
--      (by the parent or by Tara) now cancels the child's drop-ins on that
--      session whose class has not started; one already played still owes
--      (default, question 178).
--  L1  delete_my_account against Tara's membership switch on the same
--      family could deadlock (account -> sign-ups -> players against
--      adult -> child -> sign-ups). The deletion trigger now locks the
--      family's players first, adult then children by id, and the
--      membership sync locks the children by id before updating them.
--  L2  Canceling a session left past drop-in requests open, approvable and
--      then chargeable. Every request still open is now canceled with it;
--      only an approved drop-in already played keeps owing.
--  L3  The backfill and a child moved to another account changed the
--      child's membership without moving their unpaid bookings. The follow
--      now hangs on the child's own membership changing, whatever changed
--      it, and runs once here for children already made.
--  L5  A session of a program Tara has archived could still be booked by
--      id. junior_sign_up and junior_request_dropins answer
--      session_not_found, as the list already hides it.
--
-- Second pass (the sql-auditor on this file, 2026-11-30). It is on no
-- database yet, so the fixes are made here, as 20261118000002's were:
--  S1  H1 missed refunds: a refund Stripe held or failed was on no list, and
--      a fee refunded in full read "paid". junior_fee_state now says
--      refund_pending and refunded, and the follow-up list carries held and
--      failed refunds with the refund's id.
--  S2  The follow-up list showed every old decline of a booking, and the
--      declines of bookings that no longer owe. Now the newest charge of a
--      booking that still owes (a sign-up still in, an approved drop-in).
--  S3  L3 moved the price but not the payer: a child Tara moves to another
--      account now takes their unpaid, uncharged bookings still to come to
--      that account, membership changed or not.
--
-- Not changed, noted in decision 0063: stripe-charge's canceled-clinic
-- lookup answers a 400 for a junior fee (registration_id null) and the
-- charge goes on, which is what we want, but it is a logged error, and a
-- fee claimed in the instant before admin_cancel_junior_session is sent
-- (L4, for whenever Alex next touches the function). Decision 0063 itself
-- is the record the migration cites (L6).

-- M1 ----------------------------------------------------------------------
create or replace function public.follow_junior_membership(p_child uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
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
     and s.status = 'in' and s.was_member is distinct from m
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
$$;

-- L1, L3: the sync only sets the children; their bookings follow below ------
create or replace function public.sync_family_membership()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_acct  uuid;
begin
  foreach v_acct in array array_remove(array[new.account_id,
                                              case when tg_op = 'UPDATE' and old.account_id is distinct from new.account_id
                                                   then old.account_id end], null)
  loop
    -- L1: the children in id order, the order the deletion trigger takes.
    perform 1 from public.players p
     where p.account_id = v_acct and p.kind = 'junior' order by p.id for no key update;
    -- L3: the follow is junior_membership_follows, on the child's own row.
    update public.players p set is_member = public.family_is_member(v_acct)
     where p.account_id = v_acct and p.kind = 'junior'
       and p.is_member is distinct from public.family_is_member(v_acct);
  end loop;
  return null;
end;
$$;

-- L3: whatever changes a child's membership (the family's switch, a move to
-- another account, the backfill), their unpaid bookings follow.
create or replace function public.junior_membership_follows()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  -- S3: a child moved to another family is that family's to pay for, from
  -- here on: unpaid bookings with no fee on its way and still to come.
  if old.account_id is distinct from new.account_id then
    perform 1 from public.junior_session_signups where player_id = new.id order by id for update;
    perform 1 from public.junior_dropins where player_id = new.id order by id for update;
    update public.junior_session_signups s
       set account_id = new.account_id
      from public.junior_sessions j
     where j.id = s.session_id and s.player_id = new.id and s.status = 'in'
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
$$;
create trigger junior_membership_follows
  after update of is_member, account_id on public.players
  for each row when (new.kind = 'junior'
                     and (old.is_member is distinct from new.is_member
                          or old.account_id is distinct from new.account_id))
  execute function public.junior_membership_follows();


-- M2: the session now covers the child's drop-ins still to come -----------
create or replace function public.junior_signup_covers_dropins(p_session uuid, p_child uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  update public.junior_dropins d
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where d.session_id = p_session and d.player_id = p_child
     and d.status in ('requested', 'approved')
     and now() < public.junior_class_starts_at(p_session, d.class_date);
  update public.payments p
     set status = 'canceled', failure_reason = 'dropin_canceled'
   where p.status = 'pending' and p.kind <> 'refund' and p.stripe_payment_intent_id is null
     and p.junior_dropin_id in (select d.id from public.junior_dropins d
                                 where d.session_id = p_session and d.player_id = p_child and d.status = 'canceled');
end;
$$;

-- M2, L5 ------------------------------------------------------------------
create or replace function public.junior_sign_up(p_session uuid, p_child uuid)
returns table (signup_id uuid, status text, price_cents integer)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  c     public.players;
  j     public.junior_sessions;
  m     boolean;
  v_id  uuid;
  v_price integer;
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
  if exists (select 1 from public.junior_programs g where g.id = j.program_id and g.needs_approval)
     and not exists (select 1 from public.program_approvals a
                      where a.player_id = p_child and a.program_id = j.program_id and a.status = 'approved') then
    raise exception 'program_approval_required' using errcode = 'P0001';
  end if;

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
  if (select count(*) from public.junior_session_signups s
       where s.session_id = p_session and s.status = 'in') >= j.capacity then
    raise exception 'session_full' using errcode = 'P0001';
  end if;

  v_price := case when m then j.member_price_cents else j.nonmember_price_cents end;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (p_session, p_child, auth.uid(), 'in', 'parent', m, v_price)
  returning id into v_id;
  perform public.junior_signup_covers_dropins(p_session, p_child);   -- M2
  return query select v_id, 'in'::text, v_price;
end;
$$;

-- M2 ----------------------------------------------------------------------
create or replace function public.admin_add_to_session(p_session uuid, p_child uuid)
returns table (signup_id uuid, status text, price_cents integer)
language plpgsql security definer set search_path = public, pg_temp
as $$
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
  m := public.family_is_member(c.account_id);
  v_price := case when m then j.member_price_cents else j.nonmember_price_cents end;
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (p_session, p_child, c.account_id, 'in', 'tara', m, v_price)
  returning id into v_id;
  perform public.junior_signup_covers_dropins(p_session, p_child);   -- M2
  return query select v_id, 'in'::text, v_price;
end;
$$;

-- L5 ----------------------------------------------------------------------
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
  if now() < j.public_opens_at then
    raise exception 'registration_not_open' using errcode = 'P0001';
  end if;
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

-- L2 ----------------------------------------------------------------------
create or replace function public.admin_cancel_junior_session(p_session uuid)
returns public.junior_sessions
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v public.junior_sessions;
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
     and (p.junior_signup_id in (select s.id from public.junior_session_signups s
                                  where s.session_id = p_session and s.status = 'canceled')
       or p.junior_dropin_id in (select d.id from public.junior_dropins d
                                  where d.session_id = p_session and d.status = 'canceled'));
  return v;
end;
$$;

-- L1 ----------------------------------------------------------------------
create or replace function public.accounts_deleted_cancel_junior()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  -- L1: the family's players first, adult then children by id, the order
  -- Tara's membership switch takes them, before any booking.
  perform 1 from public.players p where p.account_id = new.id
   order by (p.kind = 'adult') desc, p.id for no key update;
  update public.junior_session_signups s
     set status = 'canceled', canceled_at = now(), canceled_by = new.id
    from public.junior_sessions j
   where j.id = s.session_id and s.account_id = new.id and s.status = 'in'
     and now() < public.junior_class_ends_at(j.id, j.last_date);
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
$$;

-- S1: what the roster says about the money, refunds included ------------
create or replace function public.junior_fee_state(p_signup uuid, p_dropin uuid)
returns text
language sql stable security definer set search_path = public, pg_temp
as $$
  select coalesce((
    select case
             when x.status = 'processing' and x.failure_reason in ('retry_window_passed', 'idempotency_error') then 'held'
             when x.status in ('pending', 'processing') then 'processing'
             when x.status = 'succeeded' then
               case when exists (select 1 from public.payments f
                                  where f.refunds_payment_id = x.id and f.kind = 'refund'
                                    and f.status in ('pending', 'processing')) then 'refund_pending'
                    when coalesce((select sum(f.amount_cents) from public.payments f
                                    where f.refunds_payment_id = x.id and f.kind = 'refund'
                                      and f.status = 'succeeded' and public.payment_is_real(f.livemode)), 0)
                         >= x.amount_cents then 'refunded'
                    else 'paid' end
             when x.status = 'failed' and x.resolved_at is not null then 'resolved'
             when x.status = 'failed' then 'failed'
             else 'not_charged' end
      from public.payments x
     where ((p_signup is not null and x.junior_signup_id = p_signup)
         or (p_dropin is not null and x.junior_dropin_id = p_dropin))
       and x.kind <> 'refund' and public.payment_is_real(x.livemode)
     order by x.created_at desc, x.id desc limit 1),
    case when coalesce((select s.paid_at from public.junior_session_signups s where s.id = p_signup),
                       (select d.paid_at from public.junior_dropins d where d.id = p_dropin)) is not null
         then 'paid' else 'not_charged' end);
$$;

-- H1: her rosters carry the latest fee's id and Stripe's code ------------
drop function public.admin_junior_session_roster(uuid);
create function public.admin_junior_session_roster(p_session uuid)
returns table (signup_id uuid, child_id uuid, child_first_name text, child_last_name text, age int,
               parent_account_id uuid, parent_first_name text, parent_last_name text, parent_phone text,
               status text, source text, was_member boolean, price_cents integer, price_set_by_admin boolean,
               fee_state text, payment_id uuid, failure_code text, signed_up_at timestamptz, canceled_at timestamptz, cant_attend date[])
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select s.id, p.id, p.first_name, p.last_name, public.player_age(p.date_of_birth),
           a.id, a.first_name, a.last_name, a.phone,
           s.status, s.source, s.was_member, s.price_cents, s.price_set_by_admin,
           public.junior_fee_state(s.id, null), f.id, f.failure_code, s.signed_up_at, s.canceled_at,
           array(select x.class_date from public.junior_session_absences x where x.signup_id = s.id order by 1)
      from public.junior_session_signups s
      join public.players p  on p.id = s.player_id
      join public.accounts a on a.id = s.account_id
      left join lateral (select x.id, x.failure_code from public.payments x
                          where x.junior_signup_id = s.id and x.kind <> 'refund'
                          order by x.created_at desc, x.id desc limit 1) f on true
     where s.session_id = p_session
     order by (s.status = 'canceled'), p.last_name, p.first_name, s.signed_up_at;
end;
$$;

drop function public.admin_junior_dropins(uuid);
create function public.admin_junior_dropins(p_session uuid default null)
returns table (dropin_id uuid, session_id uuid, program_name text, class_date date, starts_at timestamptz,
               child_id uuid, child_first_name text, child_last_name text, age int,
               parent_account_id uuid, parent_first_name text, parent_last_name text, parent_phone text,
               status text, was_member boolean, price_cents integer, price_set_by_admin boolean,
               no_show boolean, fee_state text, payment_id uuid, failure_code text, requested_at timestamptz, decided_at timestamptz)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select d.id, j.id, g.name, d.class_date, public.junior_class_starts_at(j.id, d.class_date),
           p.id, p.first_name, p.last_name, public.player_age(p.date_of_birth),
           a.id, a.first_name, a.last_name, a.phone,
           d.status, d.was_member, d.price_cents, d.price_set_by_admin, d.no_show,
           public.junior_fee_state(null, d.id), f.id, f.failure_code, d.requested_at, d.decided_at
      from public.junior_dropins d
      join public.junior_sessions j on j.id = d.session_id
      join public.junior_programs g on g.id = j.program_id
      join public.players p  on p.id = d.player_id
      join public.accounts a on a.id = d.account_id
      left join lateral (select x.id, x.failure_code from public.payments x
                          where x.junior_dropin_id = d.id and x.kind <> 'refund'
                          order by x.created_at desc, x.id desc limit 1) f on true
     where p_session is null or d.session_id = p_session
     order by d.class_date, (d.status = 'requested') desc, p.last_name, p.first_name, d.requested_at;
end;
$$;

-- H1: every junior fee that needs her: held by Stripe (she checks Stripe,
-- then admin_resolve_held_payment), declined and not yet resolved
-- (charge again, or admin_resolve_decline), or under an open dispute.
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
           case when x.dispute_status is not null then 'disputed'
                when x.kind = 'refund' and x.status = 'processing' then 'refund_held'
                when x.kind = 'refund' then 'refund_failed'
                when x.status = 'processing' then 'held'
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
            or (x.dispute_status is not null and x.dispute_status not in ('won', 'lost', 'warning_closed')))
     order by x.updated_at, x.id;
end;
$$;

-- L3: children made before 20261203000002 had their membership flipped by
-- its backfill with nothing following; follow once now (a no-op where
-- nothing is owed).
select public.follow_membership(p.id), public.follow_junior_membership(p.id)
  from public.players p where p.kind = 'junior';

-- Grants --------------------------------------------------------------------
revoke all on function public.junior_membership_follows() from public, anon, authenticated;
revoke all on function public.junior_signup_covers_dropins(uuid, uuid) from public, anon, authenticated;
revoke all on function public.admin_junior_session_roster(uuid) from public, anon, authenticated;
revoke all on function public.admin_junior_dropins(uuid) from public, anon, authenticated;
revoke all on function public.admin_junior_fees_to_follow_up() from public, anon, authenticated;
grant execute on function public.admin_junior_session_roster(uuid) to authenticated;
grant execute on function public.admin_junior_dropins(uuid) to authenticated;
grant execute on function public.admin_junior_fees_to_follow_up() to authenticated;
