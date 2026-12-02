-- 20261203000002_juniors_sessions.sql
--
-- Juniors phase 2, the server (decision 0063): school-year sessions,
-- drop-ins, and Elite by the day. John, 2026-11-30: "Tara adjust price,
-- weeks, there's a sign up and she charges the card. Not a day to day. 1
-- group that is day to day, drop in."
--
--   1. junior_sessions: one program, one weekday, a date range, a time, a
--      cap, a member and non-member price for the whole session and for a
--      drop-in, and separate member and non-member opening times. Monday and
--      Wednesday are two sessions, each its own purchase with its own cap
--      (question 146; 167 confirmed by John 2026-11-30). signup_open false
--      makes a session drop-in only ("1 group that is day to day"). Tara
--      writes, publishes and cancels them; nothing here names a program.
--   2. junior_session_skips: Tara's days off. A class date is a date in the
--      range on the session's weekday that is not a day off.
--   3. junior_session_signups: a child in a whole session (in / canceled),
--      with the price snapshot taken at sign-up (Tara's override wins). The
--      cap is decided in one place, junior_sign_up, under the session's FOR
--      UPDATE lock. Full is full: no session waitlist, no offers (John,
--      2026-11-30); a parent of a full session asks for drop-ins instead.
--      Junior Elite and any program that needs approval: approval first.
--   4. junior_dropins: a parent asks for one or more class dates of any
--      session, full or not, with a saved card. Tara approves or declines
--      each date (even an approved Elite child). Pending requests hold no
--      place. A canceled drop-in is free before class; after class Tara
--      charges, and a no-show is still charged.
--   5. junior_session_absences: Can't Attend, informational, no refund.
--   6. Money: Tara's tap writes a pending payments row (session_fee or
--      dropin_fee) that the existing stripe-charge sends; a success marks
--      the sign-up or drop-in paid. payments.registration_id becomes
--      nullable beside two new FKs, exactly one set. NO edge function
--      changes (see the decision record for why that is safe).
--   7. Elite by the day (John, 2026-11-30): an Elite day is a clinics row,
--      audience juniors, tied to its program (clinics.junior_program_id),
--      so it opens and fills exactly like an adult clinic (Thursday 08:00
--      members, Friday noon everyone, the Waitlist when full, Move In,
--      Charge after the day). Added: the program-approval check on every
--      way a parent gets a child onto it, a read for the new app (the old
--      apps' clinics_public still shows no juniors clinic: phase 0's rule),
--      and a child's membership mirrored from the family (below).
--   8. Membership for a child is the family's: true when the account has an
--      active adult player who is a member (family_is_member). A child's
--      players.is_member is kept equal to it by trigger, so every existing
--      clinic path (windows, prices, follow_membership) reads the right
--      value with no change to its body.
--
-- Information hiding (hard rule 1): parents read their own children only,
-- and never a count, a cap, another child or spots remaining. No table here
-- has a client grant.
--
-- Probes: tests/sql/junior_sessions.sql, junior_dropins.sql,
-- junior_money.sql, junior_elite_days.sql, junior_grants.sql and
-- junior_capacity_race.sh (red first, each rule broken once).

-- ============================================================ 1. sessions
create table public.junior_sessions (
  id                           uuid primary key default gen_random_uuid(),
  program_id                   uuid not null references public.junior_programs(id) on delete restrict,
  title                        text not null default '',
  first_date                   date not null,
  last_date                    date not null,
  -- 0 = Sunday, as Postgres DOW. 2000-01-02 was a Sunday; date minus date
  -- is an integer, so this is immutable where extract() on a date may not be.
  weekday                      smallint generated always as
                                 (((((first_date - date '2000-01-02') % 7) + 7) % 7)::smallint) stored,
  start_time                   time not null,
  end_time                     time not null,
  capacity                     integer not null check (capacity > 0),
  member_price_cents           integer not null check (member_price_cents >= 0),
  nonmember_price_cents        integer not null check (nonmember_price_cents >= 0),
  dropin_member_price_cents    integer not null check (dropin_member_price_cents >= 0),
  dropin_nonmember_price_cents integer not null check (dropin_nonmember_price_cents >= 0),
  member_opens_at              timestamptz not null,
  public_opens_at              timestamptz not null,
  signup_open                  boolean not null default true,
  status                       text not null default 'draft' check (status in ('draft', 'published', 'canceled')),
  published_at                 timestamptz,
  canceled_at                  timestamptz,
  canceled_by                  uuid references public.accounts(id) on delete set null,
  created_at                   timestamptz not null default now(),
  updated_at                   timestamptz not null default now(),
  constraint junior_session_dates_in_order check (last_date >= first_date),
  constraint junior_session_one_weekday check (((last_date - first_date) % 7) = 0),
  constraint junior_session_times_in_order check (end_time > start_time),
  constraint junior_session_public_after_member check (public_opens_at >= member_opens_at)
);
comment on table public.junior_sessions is
  'Decision 0063. One program on one weekday over a date range: each weekday '
  'is its own purchase with its own cap (question 146). Tara''s alone; parents '
  'read it through junior_sessions_for_child, which carries no cap or count.';
comment on column public.junior_sessions.signup_open is
  'False: drop-in only (John 2026-11-30, "1 group that is day to day"). Tara''s switch.';

revoke all on public.junior_sessions from public, anon, authenticated;
alter table public.junior_sessions enable row level security;

create table public.junior_session_skips (
  id          uuid primary key default gen_random_uuid(),
  session_id  uuid not null references public.junior_sessions(id) on delete restrict,
  skip_date   date not null,
  note        text not null default '',
  created_by  uuid references public.accounts(id) on delete set null,
  created_at  timestamptz not null default now(),
  removed_at  timestamptz,
  removed_by  uuid references public.accounts(id) on delete set null
);
create unique index junior_session_skips_live on public.junior_session_skips (session_id, skip_date)
  where removed_at is null;
comment on table public.junior_session_skips is
  'Tara''s days off in a session (question 166). Taking one back archives the row (removed_at).';

revoke all on public.junior_session_skips from public, anon, authenticated;
alter table public.junior_session_skips enable row level security;

create table public.junior_session_signups (
  id                 uuid primary key default gen_random_uuid(),
  session_id         uuid not null references public.junior_sessions(id) on delete restrict,
  player_id          uuid not null references public.players(id) on delete restrict,
  account_id         uuid not null references public.accounts(id) on delete restrict,
  status             text not null check (status in ('in', 'canceled')),
  source             text not null check (source in ('parent', 'tara')),
  was_member         boolean not null,
  price_cents        integer not null check (price_cents >= 0),
  price_set_by_admin boolean not null default false,
  signed_up_at       timestamptz not null default now(),
  canceled_at        timestamptz,
  canceled_by        uuid references public.accounts(id) on delete set null,
  paid_at            timestamptz
);
create unique index junior_session_signups_one_live on public.junior_session_signups (session_id, player_id)
  where status = 'in';
create index junior_session_signups_player on public.junior_session_signups (player_id);
comment on table public.junior_session_signups is
  'A child in a whole session. price_cents is the snapshot at sign-up; Tara''s '
  'override sets price_set_by_admin. account_id is the account that booked and pays.';

revoke all on public.junior_session_signups from public, anon, authenticated;
alter table public.junior_session_signups enable row level security;

create table public.junior_session_absences (
  signup_id   uuid not null references public.junior_session_signups(id) on delete restrict,
  class_date  date not null,
  reported_by uuid references public.accounts(id) on delete set null,
  reported_at timestamptz not null default now(),
  primary key (signup_id, class_date)
);
comment on table public.junior_session_absences is
  'Can''t Attend (spec 02): informational for Tara, no refund or price change.';

revoke all on public.junior_session_absences from public, anon, authenticated;
alter table public.junior_session_absences enable row level security;

create table public.junior_dropins (
  id                 uuid primary key default gen_random_uuid(),
  session_id         uuid not null references public.junior_sessions(id) on delete restrict,
  player_id          uuid not null references public.players(id) on delete restrict,
  account_id         uuid not null references public.accounts(id) on delete restrict,
  class_date         date not null,
  status             text not null check (status in ('requested', 'approved', 'declined', 'canceled')),
  was_member         boolean not null,
  price_cents        integer not null check (price_cents >= 0),
  price_set_by_admin boolean not null default false,
  no_show            boolean not null default false,
  requested_at       timestamptz not null default now(),
  decided_at         timestamptz,
  decided_by         uuid references public.accounts(id) on delete set null,
  canceled_at        timestamptz,
  canceled_by        uuid references public.accounts(id) on delete set null,
  paid_at            timestamptz
);
create unique index junior_dropins_one_live on public.junior_dropins (session_id, player_id, class_date)
  where status in ('requested', 'approved');
create index junior_dropins_player on public.junior_dropins (player_id);
create index junior_dropins_session_date on public.junior_dropins (session_id, class_date);
comment on table public.junior_dropins is
  'One requested class date. Tara approves or declines each (spec 02). The price '
  'is the one shown when the parent asked; Tara''s override wins.';

revoke all on public.junior_dropins from public, anon, authenticated;
alter table public.junior_dropins enable row level security;

-- ============================================================ 6. payments
alter table public.payments alter column registration_id drop not null;
alter table public.payments
  add column junior_signup_id uuid references public.junior_session_signups(id) on delete restrict,
  add column junior_dropin_id uuid references public.junior_dropins(id) on delete restrict;
alter table public.payments
  add constraint payments_one_parent
    check (num_nonnulls(registration_id, junior_signup_id, junior_dropin_id) = 1),
  add constraint payments_junior_kind check (
        (kind <> 'session_fee' or junior_signup_id is not null)
    and (kind <> 'dropin_fee'  or junior_dropin_id is not null)
    and (junior_signup_id is null or kind in ('session_fee', 'refund'))
    and (junior_dropin_id is null or kind in ('dropin_fee', 'refund')));
-- One live fee per sign-up and per drop-in: the same shape as
-- payments_one_live_charge, which a null registration_id does not reach.
create unique index payments_one_live_session_fee on public.payments (junior_signup_id)
  where kind = 'session_fee' and status in ('pending', 'processing', 'succeeded') and livemode is not false;
create unique index payments_one_live_dropin_fee on public.payments (junior_dropin_id)
  where kind = 'dropin_fee' and status in ('pending', 'processing', 'succeeded') and livemode is not false;
comment on column public.payments.junior_signup_id is
  'A session_fee (or its refund): the junior sign-up it is for (decision 0063).';
comment on column public.payments.junior_dropin_id is
  'A dropin_fee (or its refund): the junior drop-in it is for (decision 0063).';

-- A refund names the charge it refunds. Its parent (registration, sign-up or
-- drop-in) is the charge's: filled here when the writer left all three empty,
-- which is what admin_refund_payment and stripe-webhook's dashboard-refund
-- path do for a junior fee (they copy registration_id, null for one). A
-- clinic refund arrives with registration_id set and is not touched.
create or replace function public.payments_refund_inherits_parent()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  if new.kind = 'refund' and new.refunds_payment_id is not null
     and new.registration_id is null and new.junior_signup_id is null and new.junior_dropin_id is null then
    select o.registration_id, o.junior_signup_id, o.junior_dropin_id
      into new.registration_id, new.junior_signup_id, new.junior_dropin_id
      from public.payments o where o.id = new.refunds_payment_id;
  end if;
  return new;
end;
$$;
create trigger payments_refund_inherits_parent
  before insert on public.payments
  for each row execute function public.payments_refund_inherits_parent();

-- Paid follows the money, as payments_sync_registration_paid does for a
-- clinic fee: a live success marks it paid, a live full refund (which goes
-- processing -> succeeded) unmarks it. Test-mode money (livemode false)
-- changes nothing. A separate trigger, so the clinic one is untouched.
create or replace function public.payments_sync_junior_paid()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_kind public.payment_kind;
begin
  if new.livemode is false then
    return null;
  end if;
  if new.status = 'succeeded' and old.status is distinct from 'succeeded' then
    if new.kind = 'session_fee' then
      update public.junior_session_signups set paid_at = now()
       where id = new.junior_signup_id and paid_at is null;
    elsif new.kind = 'dropin_fee' then
      update public.junior_dropins set paid_at = now()
       where id = new.junior_dropin_id and paid_at is null;
    elsif new.kind = 'refund' then
      select o.kind into v_kind from public.payments o where o.id = new.refunds_payment_id;
      if v_kind = 'session_fee' then
        update public.junior_session_signups set paid_at = null where id = new.junior_signup_id;
      elsif v_kind = 'dropin_fee' then
        update public.junior_dropins set paid_at = null where id = new.junior_dropin_id;
      end if;
    end if;
  end if;
  return null;
end;
$$;
create trigger payments_sync_junior_paid
  after update of status on public.payments
  for each row execute function public.payments_sync_junior_paid();

-- ============================================================ 8. membership
-- John, 2026-11-30: a child's rate follows the parent account's membership,
-- "true if the account has an active adult player with is_member".
create or replace function public.family_is_member(p_account uuid)
returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$
  select exists (select 1 from public.players p
                  where p.account_id = p_account and p.kind = 'adult'
                    and p.is_active and p.is_member);
$$;

-- A child's own is_member is always the family's, on every write.
create or replace function public.junior_membership_from_family()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  new.is_member := public.family_is_member(new.account_id);
  return new;
end;
$$;
create trigger junior_membership_from_family
  before insert or update on public.players
  for each row when (new.kind = 'junior')
  execute function public.junior_membership_from_family();

-- An unpaid sign-up or drop-in not yet charged, and not priced by Tara,
-- follows the family's membership, as a clinic registration does (decision
-- 0055). Rows are locked first; the UPDATE then reads with a fresh snapshot
-- (READ COMMITTED), so a charge that committed meanwhile is seen.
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
     and not public.junior_has_live_fee(s.id, null);
  update public.junior_dropins d
     set was_member = m,
         price_cents = case when m then j.dropin_member_price_cents else j.dropin_nonmember_price_cents end
    from public.junior_sessions j
   where j.id = d.session_id and d.player_id = p_child
     and d.status in ('requested', 'approved') and d.was_member is distinct from m
     and not d.price_set_by_admin and d.paid_at is null
     and not public.junior_has_live_fee(null, d.id);
end;
$$;

-- When an adult's membership or Active switch changes (admin_set_membership,
-- Tara's Active switch, delete_my_account) or an adult row appears, the
-- account's children follow, and so do their unpaid clinic registrations
-- (follow_membership, unchanged) and their sign-ups and drop-ins.
create or replace function public.sync_family_membership()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_child uuid;
  v_acct  uuid;
begin
  foreach v_acct in array array_remove(array[new.account_id,
                                              case when tg_op = 'UPDATE' and old.account_id is distinct from new.account_id
                                                   then old.account_id end], null)
  loop
    for v_child in
      update public.players p set is_member = public.family_is_member(v_acct)
       where p.account_id = v_acct and p.kind = 'junior'
         and p.is_member is distinct from public.family_is_member(v_acct)
      returning p.id
    loop
      perform public.follow_membership(v_child);
      perform public.follow_junior_membership(v_child);
    end loop;
  end loop;
  return null;
end;
$$;
create trigger sync_family_membership_update
  after update of is_member, is_active, kind, account_id on public.players
  for each row when (new.kind = 'adult' or old.kind = 'adult')
  execute function public.sync_family_membership();
create trigger sync_family_membership_insert
  after insert on public.players
  for each row when (new.kind = 'adult')
  execute function public.sync_family_membership();

-- ============================================================ helpers
create or replace function public.junior_class_starts_at(p_session uuid, p_date date)
returns timestamptz
language sql stable security definer set search_path = public, pg_temp
as $$
  select ((p_date + j.start_time) at time zone 'America/New_York')
    from public.junior_sessions j where j.id = p_session;
$$;

create or replace function public.junior_class_ends_at(p_session uuid, p_date date)
returns timestamptz
language sql stable security definer set search_path = public, pg_temp
as $$
  select ((p_date + j.end_time) at time zone 'America/New_York')
    from public.junior_sessions j where j.id = p_session;
$$;

create or replace function public.junior_is_class_date(p_session uuid, p_date date)
returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$
  select coalesce((
    select p_date between j.first_date and j.last_date
       and ((p_date - j.first_date) % 7) = 0
       and not exists (select 1 from public.junior_session_skips k
                        where k.session_id = j.id and k.skip_date = p_date and k.removed_at is null)
      from public.junior_sessions j where j.id = p_session), false);
$$;

create or replace function public.junior_session_dates(p_session uuid)
returns setof date
language sql stable security definer set search_path = public, pg_temp
as $$
  select d::date
    from public.junior_sessions j,
         generate_series(j.first_date, j.last_date, interval '7 days') d
   where j.id = p_session
     and not exists (select 1 from public.junior_session_skips k
                      where k.session_id = j.id and k.skip_date = d::date and k.removed_at is null)
   order by 1;
$$;

-- A live fee: pending, processing, or succeeded and not refunded in full;
-- the same rule as registration_has_live_fee.
create or replace function public.junior_has_live_fee(p_signup uuid, p_dropin uuid)
returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.payments x
     where ((p_signup is not null and x.junior_signup_id = p_signup)
         or (p_dropin is not null and x.junior_dropin_id = p_dropin))
       and x.kind <> 'refund'
       and x.status in ('pending', 'processing', 'succeeded')
       and public.payment_is_real(x.livemode)
       and x.amount_cents > coalesce((
             select sum(f.amount_cents) from public.payments f
              where f.refunds_payment_id = x.id and f.kind = 'refund'
                and f.status = 'succeeded' and public.payment_is_real(f.livemode)), 0));
$$;

-- What Tara's roster says about the money: paid, held (needs her in
-- Stripe), processing, failed (Action Needed), or not_charged.
create or replace function public.junior_fee_state(p_signup uuid, p_dropin uuid)
returns text
language sql stable security definer set search_path = public, pg_temp
as $$
  select case
    when coalesce((select s.paid_at from public.junior_session_signups s where s.id = p_signup),
                  (select d.paid_at from public.junior_dropins d where d.id = p_dropin)) is not null then 'paid'
    else coalesce((
      select case when x.status = 'processing' and x.failure_reason in ('retry_window_passed', 'idempotency_error') then 'held'
                  when x.status in ('pending', 'processing') then 'processing'
                  when x.status = 'succeeded' then 'paid'
                  when x.status = 'failed' and x.resolved_at is not null then 'resolved'
                  when x.status = 'failed' then 'failed'
                  else 'not_charged' end
        from public.payments x
       where ((p_signup is not null and x.junior_signup_id = p_signup)
           or (p_dropin is not null and x.junior_dropin_id = p_dropin))
         and x.kind <> 'refund' and public.payment_is_real(x.livemode)
       order by x.created_at desc, x.id desc limit 1), 'not_charged')
  end;
$$;

-- The signed-in parent's own active child, locked against removal
-- (remove_my_child takes it FOR UPDATE), else not_your_child.
create or replace function public.junior_own_child(p_child uuid)
returns public.players
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v public.players;
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  select * into v from public.players p
   where p.id = p_child and p.account_id = auth.uid() and p.kind = 'junior' and p.is_active
   for key share;
  if not found then
    raise exception 'not_your_child' using errcode = '42501';
  end if;
  return v;
end;
$$;

create or replace function public.junior_require_waiver(p_child uuid)
returns void
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  if public.junior_waiver_version() is null then
    raise exception 'junior_waiver_not_available' using errcode = 'P0001';
  elsif not public.junior_waiver_signed(p_child) then
    raise exception 'junior_waiver_required' using errcode = 'P0001';
  end if;
end;
$$;

-- A saved card is the summary the webhook writes (card_last4), as for
-- clinics (decision 0015 §5); a card whose last charge was declined holds
-- nothing (decision 0024), with Stripe's code in the HINT.
create or replace function public.junior_require_card(p_account uuid)
returns void
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  a public.accounts;
begin
  select * into a from public.accounts where id = p_account;
  if a.stripe_customer_id is null or a.card_last4 is null then
    raise exception 'card_required' using errcode = 'P0001';
  end if;
  if a.card_declined_at is not null then
    raise exception 'card_declined' using errcode = 'P0001', hint = coalesce(a.card_decline_code, '');
  end if;
end;
$$;

-- ============================================================ Tara: sessions
-- p_id null makes a draft. Editing keeps every sign-up's price (snapshots).
create or replace function public.admin_save_junior_session(
  p_id uuid, p_program uuid, p_title text,
  p_first_date date, p_last_date date, p_start_time time, p_end_time time,
  p_capacity integer,
  p_member_price_cents integer, p_nonmember_price_cents integer,
  p_dropin_member_price_cents integer, p_dropin_nonmember_price_cents integer,
  p_member_opens_at timestamptz, p_public_opens_at timestamptz,
  p_signup_open boolean)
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
          member_opens_at, public_opens_at, signup_open)
      values (p_program, left(btrim(coalesce(p_title, '')), 80), p_first_date, p_last_date, p_start_time, p_end_time,
          p_capacity, p_member_price_cents, p_nonmember_price_cents,
          p_dropin_member_price_cents, p_dropin_nonmember_price_cents,
          p_member_opens_at, p_public_opens_at, coalesce(p_signup_open, true))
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
           signup_open = coalesce(p_signup_open, j.signup_open), updated_at = now()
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

create or replace function public.admin_publish_junior_session(p_session uuid)
returns public.junior_sessions
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v public.junior_sessions;
begin
  perform public.require_admin();
  update public.junior_sessions
     set status = 'published', published_at = now(), updated_at = now()
   where id = p_session and status = 'draft'
  returning * into v;
  if not found then
    if exists (select 1 from public.junior_sessions where id = p_session) then
      raise exception 'session_not_draft' using errcode = 'P0001';
    end if;
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;
  return v;
end;
$$;

-- Canceling a session cancels its sign-ups and every drop-in whose class has
-- not ended, and every fee not yet sent to Stripe for them. A fee already
-- with Stripe is refunded by hand. A drop-in already played keeps owing.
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
  update public.junior_dropins d
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where d.session_id = p_session and d.status in ('requested', 'approved')
     and now() < public.junior_class_ends_at(p_session, d.class_date);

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

create or replace function public.admin_add_session_skip(p_session uuid, p_date date, p_note text default null)
returns setof date
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  perform 1 from public.junior_sessions where id = p_session for update;
  if not found then
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;
  if not public.junior_is_class_date(p_session, p_date) then
    raise exception 'not_a_class_date' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.junior_dropins d
              where d.session_id = p_session and d.class_date = p_date
                and d.status in ('requested', 'approved')) then
    raise exception 'date_has_dropins' using errcode = 'P0001';
  end if;
  insert into public.junior_session_skips (session_id, skip_date, note, created_by)
  values (p_session, p_date, left(btrim(coalesce(p_note, '')), 200), auth.uid());
  return query select * from public.junior_session_dates(p_session);
end;
$$;

create or replace function public.admin_remove_session_skip(p_session uuid, p_date date)
returns setof date
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  update public.junior_session_skips
     set removed_at = now(), removed_by = auth.uid()
   where session_id = p_session and skip_date = p_date and removed_at is null;
  if not found then
    raise exception 'skip_not_found' using errcode = 'P0002';
  end if;
  return query select * from public.junior_session_dates(p_session);
end;
$$;

-- ============================================================ parents: sessions
-- The published sessions a parent can see for one child: dates, times, this
-- child's prices and opening, and this child's own sign-up. No cap, no
-- count, nobody else (hard rule 1).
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
           array(select public.junior_session_dates(j.id)),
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
     order by g.sort_order, j.weekday, j.first_date, j.id;
end;
$$;

-- Register for Session. The one place a sign-up decides capacity: under the
-- session's FOR UPDATE lock, as register_for_clinic does for a clinic.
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
  if not found or j.status = 'draft' then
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
  return query select v_id, 'in'::text, v_price;
end;
$$;

-- Can't Attend: informational, no refund (spec 02). Until the class starts.
create or replace function public.junior_cant_attend(p_signup uuid, p_date date)
returns table (signup_id uuid, class_date date)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  s public.junior_session_signups;
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  select x.* into s from public.junior_session_signups x
    join public.players p on p.id = x.player_id
   where x.id = p_signup and p.account_id = auth.uid() and p.kind = 'junior' and p.is_active;
  if not found then
    raise exception 'not_your_child' using errcode = '42501';
  end if;
  if s.status <> 'in' then
    raise exception 'not_signed_up' using errcode = 'P0001';
  end if;
  if not public.junior_is_class_date(s.session_id, p_date) then
    raise exception 'not_a_class_date' using errcode = 'P0001';
  end if;
  if now() >= public.junior_class_starts_at(s.session_id, p_date) then
    raise exception 'class_started' using errcode = 'P0001';
  end if;
  insert into public.junior_session_absences (signup_id, class_date, reported_by)
  values (p_signup, p_date, auth.uid())
  on conflict do nothing;
  return query select p_signup, p_date;
end;
$$;

-- ============================================================ parents: drop-ins
-- Request Drop-In: one or more dates of one session, full or not, sign-up
-- open or not. All dates or none. Pending requests hold no place. No program
-- approval asked: Tara's yes on each date is the gate (John, 2026-11-30).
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
  if not found or j.status = 'draft' then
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

-- Cancel a drop-in, asked for or approved: free any time before class starts.
create or replace function public.junior_cancel_dropin(p_dropin uuid)
returns table (dropin_id uuid, status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  x public.junior_dropins;
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  select d.* into x from public.junior_dropins d
    join public.players p on p.id = d.player_id
   where d.id = p_dropin and p.account_id = auth.uid() and p.kind = 'junior';
  if not found then
    raise exception 'not_your_child' using errcode = '42501';
  end if;
  if now() >= public.junior_class_starts_at(x.session_id, x.class_date) then
    raise exception 'class_started' using errcode = 'P0001';
  end if;
  update public.junior_dropins d
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where d.id = p_dropin and d.status in ('requested', 'approved')
  returning d.* into x;
  if not found then
    raise exception 'dropin_not_open' using errcode = 'P0001';
  end if;
  return query select x.id, x.status;
end;
$$;

-- Everything the family has booked: sign-ups (with the dates reported as
-- Can't Attend) and drop-ins, for this account's own children only.
create or replace function public.my_junior_bookings()
returns table (kind text, id uuid, child_id uuid, child_first_name text,
               session_id uuid, program_name text, title text, weekday smallint,
               class_date date, start_time time, end_time time,
               status text, price_cents integer, paid boolean, cant_attend date[])
language plpgsql stable security definer set search_path = public, pg_temp
as $$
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
$$;

-- ============================================================ Tara: people
-- Tara puts a child in a session herself: no cap, window, approval or waiver
-- question, as place_player for a clinic (decisions 3 and 4).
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
  return query select v_id, 'in'::text, v_price;
end;
$$;

create or replace function public.admin_cancel_signup(p_signup uuid)
returns table (signup_id uuid, status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  update public.junior_session_signups
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where id = p_signup and junior_session_signups.status = 'in';
  if not found then
    if exists (select 1 from public.junior_session_signups where id = p_signup) then
      raise exception 'not_signed_up' using errcode = 'P0001';
    end if;
    raise exception 'signup_not_found' using errcode = 'P0002';
  end if;
  update public.payments
     set status = 'canceled', failure_reason = 'signup_canceled'
   where junior_signup_id = p_signup and payments.status = 'pending'
     and kind <> 'refund' and stripe_payment_intent_id is null;
  return query select p_signup, 'canceled'::text;
end;
$$;

-- Tara's price for one child (a late join, a deal). Not once it is paid or
-- a fee is on its way: the fee would not match.
create or replace function public.admin_set_signup_price(p_signup uuid, p_price_cents integer)
returns table (signup_id uuid, price_cents integer)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  s public.junior_session_signups;
begin
  perform public.require_admin();
  if p_price_cents is null or p_price_cents < 0 then
    raise exception 'invalid_price' using errcode = '22023';
  end if;
  select * into s from public.junior_session_signups x where x.id = p_signup for update;
  if not found then
    raise exception 'signup_not_found' using errcode = 'P0002';
  end if;
  if s.paid_at is not null or public.junior_has_live_fee(p_signup, null) then
    raise exception 'already_charged' using errcode = 'P0001';
  end if;
  update public.junior_session_signups x
     set price_cents = p_price_cents, price_set_by_admin = true
   where x.id = p_signup;
  return query select p_signup, p_price_cents;
end;
$$;

create or replace function public.admin_set_dropin_price(p_dropin uuid, p_price_cents integer)
returns table (dropin_id uuid, price_cents integer)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  d public.junior_dropins;
begin
  perform public.require_admin();
  if p_price_cents is null or p_price_cents < 0 then
    raise exception 'invalid_price' using errcode = '22023';
  end if;
  select * into d from public.junior_dropins x where x.id = p_dropin for update;
  if not found then
    raise exception 'dropin_not_found' using errcode = 'P0002';
  end if;
  if d.paid_at is not null or public.junior_has_live_fee(null, p_dropin) then
    raise exception 'already_charged' using errcode = 'P0001';
  end if;
  update public.junior_dropins x
     set price_cents = p_price_cents, price_set_by_admin = true
   where x.id = p_dropin;
  return query select p_dropin, p_price_cents;
end;
$$;

-- Approve or decline one requested date, once (hard rule 3). Capacity never
-- blocks Tara: her roster shows the day's numbers.
create or replace function public.admin_decide_dropin(p_dropin uuid, p_approve boolean)
returns table (dropin_id uuid, status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v text;
begin
  perform public.require_admin();
  if p_approve is null then
    raise exception 'decision_required' using errcode = '22023';
  end if;
  update public.junior_dropins d
     set status = case when p_approve then 'approved' else 'declined' end,
         decided_at = now(), decided_by = auth.uid()
   where d.id = p_dropin and d.status = 'requested'
  returning d.status into v;
  if not found then
    if exists (select 1 from public.junior_dropins d where d.id = p_dropin) then
      raise exception 'dropin_not_open' using errcode = 'P0001';
    end if;
    raise exception 'dropin_not_found' using errcode = 'P0002';
  end if;
  return query select p_dropin, v;
end;
$$;

-- A no-show still owes (spec 02); the mark is for her roster. From the
-- class's start, on an approved drop-in.
create or replace function public.admin_set_dropin_no_show(p_dropin uuid, p_no_show boolean)
returns table (dropin_id uuid, no_show boolean)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  d public.junior_dropins;
begin
  perform public.require_admin();
  select * into d from public.junior_dropins x where x.id = p_dropin for update;
  if not found then
    raise exception 'dropin_not_found' using errcode = 'P0002';
  end if;
  if d.status <> 'approved' then
    raise exception 'dropin_not_approved' using errcode = 'P0001';
  end if;
  if now() < public.junior_class_starts_at(d.session_id, d.class_date) then
    raise exception 'class_not_started' using errcode = 'P0001';
  end if;
  update public.junior_dropins x set no_show = coalesce(p_no_show, false) where x.id = p_dropin;
  return query select p_dropin, coalesce(p_no_show, false);
end;
$$;

-- ============================================================ Tara: charge
-- Her Charge tap: a pending payments row that stripe-charge sends, exactly
-- as admin_charge_player for a clinic. Nothing here calls Stripe and
-- nothing charges without her tap. One live fee per sign-up (the unique
-- index is the backstop; the lock and the check give the friendly answer).
create or replace function public.admin_charge_junior_signup(p_signup uuid)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  s public.junior_session_signups;
  v public.payments;
begin
  perform public.require_admin();
  if not public.payments_enabled() then
    raise exception 'payments_disabled' using errcode = 'P0001';
  end if;
  select * into s from public.junior_session_signups x where x.id = p_signup;
  if not found then
    raise exception 'signup_not_found' using errcode = 'P0002';
  end if;
  -- Session first, sign-up second: the order every other writer takes.
  perform 1 from public.junior_sessions j where j.id = s.session_id for share;
  select * into s from public.junior_session_signups x where x.id = p_signup for update;
  if s.status <> 'in' then
    raise exception 'not_owed' using errcode = 'P0001';
  end if;
  if s.paid_at is not null or public.junior_has_live_fee(p_signup, null) then
    raise exception 'already_charged' using errcode = 'P0001';
  end if;
  if s.price_cents <= 0 then
    raise exception 'not_owed' using errcode = 'P0001';
  end if;
  begin
    insert into public.payments (junior_signup_id, account_id, kind, amount_cents, requested_by)
    values (p_signup, s.account_id, 'session_fee', s.price_cents, auth.uid())
    returning * into v;
  exception when unique_violation then
    raise exception 'already_charged' using errcode = 'P0001';
  end;
  return jsonb_build_object('payment_id', v.id, 'kind', v.kind, 'amount_cents', v.amount_cents);
end;
$$;

-- After class: an approved drop-in owes, came or no-show.
create or replace function public.admin_charge_junior_dropin(p_dropin uuid)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  d public.junior_dropins;
  v public.payments;
begin
  perform public.require_admin();
  if not public.payments_enabled() then
    raise exception 'payments_disabled' using errcode = 'P0001';
  end if;
  select * into d from public.junior_dropins x where x.id = p_dropin;
  if not found then
    raise exception 'dropin_not_found' using errcode = 'P0002';
  end if;
  perform 1 from public.junior_sessions j where j.id = d.session_id for share;
  select * into d from public.junior_dropins x where x.id = p_dropin for update;
  if d.status <> 'approved' then
    raise exception 'not_owed' using errcode = 'P0001';
  end if;
  if now() < public.junior_class_ends_at(d.session_id, d.class_date) then
    raise exception 'class_not_over' using errcode = 'P0001';
  end if;
  if d.paid_at is not null or public.junior_has_live_fee(null, p_dropin) then
    raise exception 'already_charged' using errcode = 'P0001';
  end if;
  if d.price_cents <= 0 then
    raise exception 'not_owed' using errcode = 'P0001';
  end if;
  begin
    insert into public.payments (junior_dropin_id, account_id, kind, amount_cents, requested_by)
    values (p_dropin, d.account_id, 'dropin_fee', d.price_cents, auth.uid())
    returning * into v;
  exception when unique_violation then
    raise exception 'already_charged' using errcode = 'P0001';
  end;
  return jsonb_build_object('payment_id', v.id, 'kind', v.kind, 'amount_cents', v.amount_cents);
end;
$$;

-- ============================================================ Tara: reads
create or replace function public.admin_junior_sessions()
returns table (id uuid, program_id uuid, program_name text, title text, weekday smallint,
               first_date date, last_date date, start_time time, end_time time, capacity integer,
               member_price_cents integer, nonmember_price_cents integer,
               dropin_member_price_cents integer, dropin_nonmember_price_cents integer,
               member_opens_at timestamptz, public_opens_at timestamptz, signup_open boolean,
               status text, class_dates date[], days_off date[],
               signed_up integer, dropins_requested integer)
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
           (select count(*) from public.junior_dropins d where d.session_id = j.id and d.status = 'requested')::int
      from public.junior_sessions j
      join public.junior_programs g on g.id = j.program_id
     order by (j.status = 'canceled'), j.first_date desc, g.sort_order, j.weekday, j.id;
end;
$$;

-- Her session roster: every sign-up, canceled ones too, with the money and
-- the dates reported as Can't Attend.
create or replace function public.admin_junior_session_roster(p_session uuid)
returns table (signup_id uuid, child_id uuid, child_first_name text, child_last_name text, age int,
               parent_account_id uuid, parent_first_name text, parent_last_name text, parent_phone text,
               status text, source text, was_member boolean, price_cents integer, price_set_by_admin boolean,
               fee_state text, signed_up_at timestamptz, canceled_at timestamptz, cant_attend date[])
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select s.id, p.id, p.first_name, p.last_name, public.player_age(p.date_of_birth),
           a.id, a.first_name, a.last_name, a.phone,
           s.status, s.source, s.was_member, s.price_cents, s.price_set_by_admin,
           public.junior_fee_state(s.id, null), s.signed_up_at, s.canceled_at,
           array(select x.class_date from public.junior_session_absences x where x.signup_id = s.id order by 1)
      from public.junior_session_signups s
      join public.players p  on p.id = s.player_id
      join public.accounts a on a.id = s.account_id
     where s.session_id = p_session
     order by (s.status = 'canceled'), p.last_name, p.first_name, s.signed_up_at;
end;
$$;

-- Drop-ins: one session's, or every session's when p_session is null (her
-- Action Needed reads the requested ones).
create or replace function public.admin_junior_dropins(p_session uuid default null)
returns table (dropin_id uuid, session_id uuid, program_name text, class_date date, starts_at timestamptz,
               child_id uuid, child_first_name text, child_last_name text, age int,
               parent_account_id uuid, parent_first_name text, parent_last_name text, parent_phone text,
               status text, was_member boolean, price_cents integer, price_set_by_admin boolean,
               no_show boolean, fee_state text, requested_at timestamptz, decided_at timestamptz)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select d.id, j.id, g.name, d.class_date, public.junior_class_starts_at(j.id, d.class_date),
           p.id, p.first_name, p.last_name, public.player_age(p.date_of_birth),
           a.id, a.first_name, a.last_name, a.phone,
           d.status, d.was_member, d.price_cents, d.price_set_by_admin, d.no_show,
           public.junior_fee_state(null, d.id), d.requested_at, d.decided_at
      from public.junior_dropins d
      join public.junior_sessions j on j.id = d.session_id
      join public.junior_programs g on g.id = j.program_id
      join public.players p  on p.id = d.player_id
      join public.accounts a on a.id = d.account_id
     where p_session is null or d.session_id = p_session
     order by d.class_date, (d.status = 'requested') desc, p.last_name, p.first_name, d.requested_at;
end;
$$;

-- Each class date against the cap (spec 02: "Show confirmed session
-- players, reported absences and approved drop-ins against each date's cap.
-- Pending requests remain separate").
create or replace function public.admin_junior_session_days(p_session uuid)
returns table (class_date date, starts_at timestamptz, capacity integer, signed_up integer,
               cant_attend integer, dropins_approved integer, dropins_requested integer)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select d.d, public.junior_class_starts_at(p_session, d.d), j.capacity,
           (select count(*) from public.junior_session_signups s
             where s.session_id = p_session and s.status = 'in')::int,
           (select count(*) from public.junior_session_absences x
              join public.junior_session_signups s on s.id = x.signup_id
             where s.session_id = p_session and s.status = 'in' and x.class_date = d.d)::int,
           (select count(*) from public.junior_dropins x
             where x.session_id = p_session and x.class_date = d.d and x.status = 'approved')::int,
           (select count(*) from public.junior_dropins x
             where x.session_id = p_session and x.class_date = d.d and x.status = 'requested')::int
      from public.junior_sessions j, public.junior_session_dates(p_session) as d(d)
     where j.id = p_session
     order by 1;
end;
$$;

-- ============================================================ 7. Elite by the day
alter table public.clinics
  add column junior_program_id uuid references public.junior_programs(id) on delete restrict;
alter table public.clinics
  add constraint clinics_program_is_juniors check (junior_program_id is null or audience = 'juniors');
comment on column public.clinics.junior_program_id is
  'Decision 0063: a juniors clinic for one program (Elite runs by the day, like '
  'an adult clinic). A program that needs approval admits only approved children.';

create or replace function public.admin_set_clinic_program(p_clinic uuid, p_program uuid)
returns table (clinic_id uuid, program_id uuid)
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  if p_program is not null and not exists (select 1 from public.junior_programs g where g.id = p_program) then
    raise exception 'program_not_found' using errcode = 'P0002';
  end if;
  begin
    update public.clinics c set junior_program_id = p_program where c.id = p_clinic;
  exception when check_violation then
    raise exception 'not_a_juniors_clinic' using errcode = 'P0001';
  end;
  if not found then
    raise exception 'clinic_not_found' using errcode = 'P0002';
  end if;
  return query select p_clinic, p_program;
end;
$$;

create or replace function public.admin_junior_clinic_programs()
returns table (clinic_id uuid, program_id uuid, program_name text)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return query
    select c.id, g.id, g.name from public.clinics c
      join public.junior_programs g on g.id = c.junior_program_id
     order by c.starts_at;
end;
$$;

-- A child reaches a clinic of a program that needs approval only once
-- approved: register_for_clinic and request_late_spot both insert, so the
-- guard sits on the rows, like guard_player_kind. Tara, and writes with no
-- one signed in, are exempt as there.
create or replace function public.guard_junior_program_approval()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_program uuid;
begin
  if auth.uid() is null or public.is_admin() then
    return new;
  end if;
  select c.junior_program_id into v_program
    from public.clinics c join public.junior_programs g on g.id = c.junior_program_id
   where c.id = new.clinic_id and g.needs_approval;
  if v_program is not null
     and not exists (select 1 from public.program_approvals a
                      where a.player_id = new.player_id and a.program_id = v_program and a.status = 'approved') then
    raise exception 'program_approval_required' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
create trigger guard_registration_program_approval
  before insert or update of clinic_id, player_id on public.registrations
  for each row execute function public.guard_junior_program_approval();
create trigger guard_late_request_program_approval
  before insert or update of clinic_id, player_id on public.late_requests
  for each row execute function public.guard_junior_program_approval();

-- The new app's list of a child's clinics by the day (Elite): never a cap
-- or a count; the child's own registration only. The apps already on phones
-- still read clinics_public, which shows no juniors clinic (phase 0).
create or replace function public.junior_clinics_for_child(p_child uuid)
returns table (clinic_id uuid, name text, program_id uuid, program_name text, description text,
               starts_at timestamptz, ends_at timestamptz, duration_minutes integer, clinic_status text,
               price_cents integer, opens_at timestamptz, closes_at timestamptz,
               needs_approval boolean, approval_status text,
               registration_id uuid, registration_status text)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  c public.players;
  m boolean;
begin
  c := public.junior_own_child(p_child);
  m := c.is_member;
  return query
    select k.id, k.name, g.id, g.name, k.description, k.starts_at, k.ends_at, k.duration_minutes,
           k.status::text,
           case when m then k.member_price_cents else k.nonmember_price_cents end,
           case when m then k.member_opens_at else k.public_opens_at end,
           k.closes_at, g.needs_approval,
           (select a.status from public.program_approvals a where a.player_id = p_child and a.program_id = g.id),
           r.id, r.status::text
      from public.clinics k
      join public.junior_programs g on g.id = k.junior_program_id
      left join lateral (select r2.id, r2.status from public.registrations r2
                          where r2.clinic_id = k.id and r2.player_id = p_child
                          order by r2.registered_at desc, r2.id limit 1) r on true
     where k.audience = 'juniors' and k.ends_at > now() and g.active
       and (k.status = 'published' or (k.status = 'canceled' and r.id is not null))
     order by k.starts_at, k.id;
end;
$$;

-- ============================================================ removal and deletion
-- remove_my_child (latest body, 20261118000002) plus one condition: a
-- sign-up still running or a drop-in still to come is on Tara's side too.
create or replace function public.remove_my_child(p_child uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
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
                 where l.player_id = p_child and l.status = 'pending')
     -- 20261203000002: a session still running, or a drop-in still to come.
     or exists (select 1 from public.junior_session_signups s
                 where s.player_id = p_child and s.status = 'in'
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
$$;

-- delete_my_account gives back clinic spots still to come. The same for a
-- deleted account's juniors bookings, on the deletion itself (deleted_at
-- set), so delete_my_account's body is unchanged: running sign-ups and
-- drop-ins still to come are canceled, with any fee not yet sent.
create or replace function public.accounts_deleted_cancel_junior()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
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
create trigger accounts_deleted_cancel_junior
  after update of deleted_at on public.accounts
  for each row when (old.deleted_at is null and new.deleted_at is not null)
  execute function public.accounts_deleted_cancel_junior();

-- ============================================================ backfill
-- Children made before this migration take the family's membership.
update public.players p set is_member = public.family_is_member(p.account_id)
 where p.kind = 'junior' and p.is_member is distinct from public.family_is_member(p.account_id);

-- ============================================================ grants
-- Internal: no client executes these.
revoke all on function public.payments_refund_inherits_parent() from public, anon, authenticated;
revoke all on function public.payments_sync_junior_paid() from public, anon, authenticated;
revoke all on function public.family_is_member(uuid) from public, anon, authenticated;
revoke all on function public.junior_membership_from_family() from public, anon, authenticated;
revoke all on function public.follow_junior_membership(uuid) from public, anon, authenticated;
revoke all on function public.sync_family_membership() from public, anon, authenticated;
revoke all on function public.junior_class_starts_at(uuid, date) from public, anon, authenticated;
revoke all on function public.junior_class_ends_at(uuid, date) from public, anon, authenticated;
revoke all on function public.junior_is_class_date(uuid, date) from public, anon, authenticated;
revoke all on function public.junior_session_dates(uuid) from public, anon, authenticated;
revoke all on function public.junior_has_live_fee(uuid, uuid) from public, anon, authenticated;
revoke all on function public.junior_fee_state(uuid, uuid) from public, anon, authenticated;
revoke all on function public.junior_own_child(uuid) from public, anon, authenticated;
revoke all on function public.junior_require_waiver(uuid) from public, anon, authenticated;
revoke all on function public.junior_require_card(uuid) from public, anon, authenticated;
revoke all on function public.guard_junior_program_approval() from public, anon, authenticated;
revoke all on function public.accounts_deleted_cancel_junior() from public, anon, authenticated;

-- Client-callable: revoked from everyone, then granted to authenticated.
-- Each checks who is calling itself (require_admin, or the parent's child).
revoke all on function public.admin_save_junior_session(uuid, uuid, text, date, date, time, time, integer, integer, integer, integer, integer, timestamptz, timestamptz, boolean) from public, anon, authenticated;
revoke all on function public.admin_publish_junior_session(uuid) from public, anon, authenticated;
revoke all on function public.admin_cancel_junior_session(uuid) from public, anon, authenticated;
revoke all on function public.admin_add_session_skip(uuid, date, text) from public, anon, authenticated;
revoke all on function public.admin_remove_session_skip(uuid, date) from public, anon, authenticated;
revoke all on function public.admin_add_to_session(uuid, uuid) from public, anon, authenticated;
revoke all on function public.admin_cancel_signup(uuid) from public, anon, authenticated;
revoke all on function public.admin_set_signup_price(uuid, integer) from public, anon, authenticated;
revoke all on function public.admin_set_dropin_price(uuid, integer) from public, anon, authenticated;
revoke all on function public.admin_decide_dropin(uuid, boolean) from public, anon, authenticated;
revoke all on function public.admin_set_dropin_no_show(uuid, boolean) from public, anon, authenticated;
revoke all on function public.admin_charge_junior_signup(uuid) from public, anon, authenticated;
revoke all on function public.admin_charge_junior_dropin(uuid) from public, anon, authenticated;
revoke all on function public.admin_junior_sessions() from public, anon, authenticated;
revoke all on function public.admin_junior_session_roster(uuid) from public, anon, authenticated;
revoke all on function public.admin_junior_dropins(uuid) from public, anon, authenticated;
revoke all on function public.admin_junior_session_days(uuid) from public, anon, authenticated;
revoke all on function public.admin_set_clinic_program(uuid, uuid) from public, anon, authenticated;
revoke all on function public.admin_junior_clinic_programs() from public, anon, authenticated;
revoke all on function public.junior_sessions_for_child(uuid) from public, anon, authenticated;
revoke all on function public.junior_sign_up(uuid, uuid) from public, anon, authenticated;
revoke all on function public.junior_cant_attend(uuid, date) from public, anon, authenticated;
revoke all on function public.junior_request_dropins(uuid, uuid, date[]) from public, anon, authenticated;
revoke all on function public.junior_cancel_dropin(uuid) from public, anon, authenticated;
revoke all on function public.my_junior_bookings() from public, anon, authenticated;
revoke all on function public.junior_clinics_for_child(uuid) from public, anon, authenticated;
revoke all on function public.remove_my_child(uuid) from public, anon, authenticated;

grant execute on function public.admin_save_junior_session(uuid, uuid, text, date, date, time, time, integer, integer, integer, integer, integer, timestamptz, timestamptz, boolean) to authenticated;
grant execute on function public.admin_publish_junior_session(uuid) to authenticated;
grant execute on function public.admin_cancel_junior_session(uuid) to authenticated;
grant execute on function public.admin_add_session_skip(uuid, date, text) to authenticated;
grant execute on function public.admin_remove_session_skip(uuid, date) to authenticated;
grant execute on function public.admin_add_to_session(uuid, uuid) to authenticated;
grant execute on function public.admin_cancel_signup(uuid) to authenticated;
grant execute on function public.admin_set_signup_price(uuid, integer) to authenticated;
grant execute on function public.admin_set_dropin_price(uuid, integer) to authenticated;
grant execute on function public.admin_decide_dropin(uuid, boolean) to authenticated;
grant execute on function public.admin_set_dropin_no_show(uuid, boolean) to authenticated;
grant execute on function public.admin_charge_junior_signup(uuid) to authenticated;
grant execute on function public.admin_charge_junior_dropin(uuid) to authenticated;
grant execute on function public.admin_junior_sessions() to authenticated;
grant execute on function public.admin_junior_session_roster(uuid) to authenticated;
grant execute on function public.admin_junior_dropins(uuid) to authenticated;
grant execute on function public.admin_junior_session_days(uuid) to authenticated;
grant execute on function public.admin_set_clinic_program(uuid, uuid) to authenticated;
grant execute on function public.admin_junior_clinic_programs() to authenticated;
grant execute on function public.junior_sessions_for_child(uuid) to authenticated;
grant execute on function public.junior_sign_up(uuid, uuid) to authenticated;
grant execute on function public.junior_cant_attend(uuid, date) to authenticated;
grant execute on function public.junior_request_dropins(uuid, uuid, date[]) to authenticated;
grant execute on function public.junior_cancel_dropin(uuid) to authenticated;
grant execute on function public.my_junior_bookings() to authenticated;
grant execute on function public.junior_clinics_for_child(uuid) to authenticated;
grant execute on function public.remove_my_child(uuid) to authenticated;
