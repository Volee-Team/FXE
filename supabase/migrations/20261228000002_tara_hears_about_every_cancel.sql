-- Tara is told when someone deletes their account while in an upcoming clinic
-- (question 211) and when a parent cancels an approved drop-in (212): decision
-- 0072 point 7. Both send the notice a player's own cancel sends (#15).
--
-- A deletion sends one per spot given back. It says "Deleted Player", the name
-- a deletion leaves everywhere else: a notice is kept, so the real name in it
-- would outlive the account (20261223000006).
--
-- Clinic spots are canceled in delete_my_account and drop-ins in the deleted_at
-- trigger, each in one place only, so nothing is told twice. A deletion run
-- again finds nothing left to cancel and tells nobody.
--
-- Bodies: delete_my_account from 20261011000001, the trigger and
-- junior_cancel_dropin from 20261203000002; "-- 0072" marks what changed.

-- cancel_registration's sentence, for the two new places that say it.
create function public.player_canceled_text(p_who text, p_what text, p_starts timestamptz)
returns text
language sql stable set search_path = public, pg_temp
as $$
  select p_who || ' canceled ' || p_what
         || ' on ' || to_char(p_starts at time zone 'America/New_York', 'FMDay, Mon FMDD')
         || ' at ' || to_char(p_starts at time zone 'America/New_York', 'FMHH12:MI AM') || '.';
$$;
revoke all on function public.player_canceled_text(text, text, timestamptz) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.delete_my_account()
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_id   uuid := auth.uid();
  v_role text;
  v_spot  record;                                                      -- 0072
  v_admin uuid;                                                        -- 0072
begin
  if v_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  select role into v_role from public.accounts where id = v_id;
  if v_role is null then
    raise exception 'account_not_found' using errcode = 'P0002';
  end if;
  if v_role = 'admin' then
    raise exception 'admin_cannot_delete' using errcode = 'P0001';
  end if;

  -- Personal data goes; the account row and its id stay so history keeps
  -- its foreign keys. The email is replaced with a value that can never be
  -- signed in with or mailed (RFC 2606 reserves .invalid).
  update public.accounts
     set first_name = 'Deleted', last_name = 'Account',
         email      = 'deleted-' || v_id || '@deleted.invalid',
         phone      = null,
         card_brand = null, card_last4 = null, card_added_at = null,
         deleted_at = coalesce(deleted_at, now())
   where id = v_id;

  update public.players
     set first_name = 'Deleted', last_name = 'Player',
         date_of_birth = null, level_note = null, is_active = false
   where account_id = v_id;

  -- A push token is a device, not history; a notification is personal.
  delete from public.devices       where account_id = v_id;
  delete from public.notifications where account_id = v_id;

  -- Spots in clinics still to come are given back; their rows stay as
  -- canceled (hard rule 4). A clinic already played is history and keeps
  -- its "in": that is the record she said to keep, and the row Money reads.
  -- Her notes to Tara are her own words: gone on every registration, played
  -- or not (decision 0039). Tara's notes about her stay, as before.
  update public.registrations r
     set player_note = null
    from public.players p
   where p.id = r.player_id and p.account_id = v_id
     and r.player_note is not null;

  -- 0072: each one tells the admins, as the player's own cancel does (#15). The
  -- name is the one a deletion leaves. Not for a clinic Tara already canceled.
  for v_spot in
    with gone as (
      update public.registrations r
         set status = 'canceled', canceled_at = now(), canceled_by = v_id
        from public.players p, public.clinics c
       where p.id = r.player_id and p.account_id = v_id
         and c.id = r.clinic_id and c.starts_at > now()
         and r.status in ('in', 'pool', 'response_needed')
      returning r.id, c.name, c.starts_at, c.status as clinic_status)
    select * from gone where gone.clinic_status <> 'canceled' order by gone.starts_at, gone.id
  loop
    for v_admin in select public.admin_account_ids() loop
      perform public.notify_account(v_admin, 'player_canceled', 'registration', v_spot.id,
        public.player_canceled_text('Deleted Player', v_spot.name, v_spot.starts_at));
    end loop;
  end loop;

  return v_id;
end;
$function$
;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

-- From 20261226000002 (decision 0073: a waiting sign-up closes too).
CREATE OR REPLACE FUNCTION public.accounts_deleted_cancel_junior()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_date  record;                                                      -- 0072
  v_admin uuid;                                                        -- 0072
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
  -- 0072: an approved one tells the admins, as junior_cancel_dropin does. This
  -- runs before the names are cleared, so the child's is never read here.
  for v_date in
    with was as (
      select d.id, d.status from public.junior_dropins d
       where d.account_id = new.id and d.status in ('requested', 'approved')
         and now() < public.junior_class_starts_at(d.session_id, d.class_date)
         for update),
    gone as (
      update public.junior_dropins d
         set status = 'canceled', canceled_at = now(), canceled_by = new.id
        from was
       where d.id = was.id
      returning d.id, d.player_id, d.session_id, d.class_date, was.status as was_status)
    select x.player_id, g.name, public.junior_class_starts_at(x.session_id, x.class_date) as starts_at
      from gone x
      join public.junior_sessions j on j.id = x.session_id
      join public.junior_programs g on g.id = j.program_id
     where x.was_status = 'approved' order by 3, x.id
  loop
    for v_admin in select public.admin_account_ids() loop
      perform public.notify_account(v_admin, 'player_canceled', 'player', v_date.player_id,
        public.player_canceled_text('Deleted Player', v_date.name, v_date.starts_at));
    end loop;
  end loop;
  update public.payments p
     set status = 'canceled', failure_reason = 'account_deleted'
   where p.account_id = new.id and p.status = 'pending' and p.kind <> 'refund'
     and p.stripe_payment_intent_id is null
     and (p.junior_signup_id in (select s.id from public.junior_session_signups s where s.status = 'canceled')
       or p.junior_dropin_id in (select d.id from public.junior_dropins d where d.status = 'canceled'));
  return null;
end;
$function$
;
revoke all on function public.accounts_deleted_cancel_junior() from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.junior_cancel_dropin(p_dropin uuid)
 RETURNS TABLE(dropin_id uuid, status text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  x public.junior_dropins;
  v_was   text;                                                        -- 0072
  v_body  text;                                                        -- 0072
  v_admin uuid;                                                        -- 0072
begin
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  select d.* into x from public.junior_dropins d
    join public.players p on p.id = d.player_id
   where d.id = p_dropin and p.account_id = auth.uid() and p.kind = 'junior'
     for update of d;                                                   -- 0072
  if not found then
    raise exception 'not_your_child' using errcode = '42501';
  end if;
  if now() >= public.junior_class_starts_at(x.session_id, x.class_date) then
    raise exception 'class_started' using errcode = 'P0001';
  end if;
  v_was := x.status;                                                   -- 0072: under the row's lock
  update public.junior_dropins d
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where d.id = p_dropin and d.status in ('requested', 'approved')
  returning d.* into x;
  if not found then
    raise exception 'dropin_not_open' using errcode = 'P0001';
  end if;
  -- 0072: a confirmed date given up leaves Tara's roster, so she is told, as an
  -- adult's cancel tells her. A request she never answered is not a cancel.
  if v_was = 'approved' then
    select public.player_canceled_text(p.first_name || ' ' || p.last_name, g.name,
                                       public.junior_class_starts_at(x.session_id, x.class_date))
      into v_body
      from public.players p, public.junior_sessions s, public.junior_programs g
     where p.id = x.player_id and s.id = x.session_id and g.id = s.program_id;
    for v_admin in select public.admin_account_ids() loop
      perform public.notify_account(v_admin, 'player_canceled', 'player', x.player_id, v_body);
    end loop;
  end if;
  return query select x.id, x.status;
end;
$function$
;
revoke all on function public.junior_cancel_dropin(uuid) from public, anon;
grant execute on function public.junior_cancel_dropin(uuid) to authenticated;
