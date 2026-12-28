-- "Ladies 105 (Tue Jan 12, 9:00 AM) has been canceled." and "A spot opened in
-- Ladies 105 (Tue Jan 12, 9:00 AM). Accept or decline." (decision 0072 point 8,
-- question 213): someone can be in two clinics with one name. New York time.
--
-- Bodies: cancel_clinic from 20261130000007, invite_from_pool from
-- 20261104000001, admin_invite_player from 20261107000002, each with only that
-- sentence changed. A canceled juniors session keeps "{session} has been
-- canceled.": it is many dates, and one of them would read as that class only.

create function public.clinic_with_time(p_name text, p_starts timestamptz)
returns text
language sql stable set search_path = public, pg_temp
as $$
  select p_name || ' (' || to_char(p_starts at time zone 'America/New_York', 'Dy Mon FMDD, FMHH12:MI AM') || ')';
$$;
revoke all on function public.clinic_with_time(text, timestamptz) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.cancel_clinic(p_clinic uuid, p_message text DEFAULT NULL::text)
 RETURNS clinics
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v     public.clinics;
  r     record;
  v_msg text := nullif(btrim(coalesce(p_message, ''), E' \t\r\n'), '');
begin
  perform public.require_admin();
  if length(v_msg) > 500 then
    raise exception 'message_too_long' using errcode = 'P0001';
  end if;

  update public.clinics set status = 'canceled', canceled_at = now()
   where id = p_clinic and status <> 'canceled'
  returning * into v;
  if not found then
    raise exception 'already_canceled' using errcode = 'P0001';
  end if;

  -- A rained-out clinic owes nothing: charges queued for it and not yet
  -- sent to Stripe are canceled with it (audit 2026-10-12). A refund still
  -- goes through; a charge already with Stripe is refunded by hand.
  update public.payments p
     set status = 'canceled', failure_reason = 'clinic_canceled', updated_at = now()
    from public.registrations reg
   where reg.id = p.registration_id and reg.clinic_id = p_clinic
     and p.status = 'pending' and p.kind <> 'refund'
     and p.stripe_payment_intent_id is null;

  -- Nobody is told about a clinic that was never published.
  if v.published_at is not null then
    if v_msg is not null then
      insert into public.clinic_messages (clinic_id, audience, body)
      values (p_clinic, 'everyone', v_msg);
    end if;

    for r in
      select p.account_id
        from public.registrations reg
        join public.players p on p.id = reg.player_id
       where reg.clinic_id = p_clinic
         and reg.status in ('in', 'pool', 'response_needed')
      union
      select p.account_id
        from public.late_requests lr
        join public.players p on p.id = lr.player_id
        join public.accounts a on a.id = p.account_id and a.deleted_at is null
       where lr.clinic_id = p_clinic
         and lr.status = 'pending'
      -- 20261130000007: every pro, with her message (Tara on the 2026-11-30
      -- call: "Whoever is labeled a pro on the app, if I cancel a clinic,
      -- they should see."). Not a deleted account; a never-published clinic
      -- still tells nobody (this loop is inside that check).
      union
      select a.id
        from public.accounts a
       where a.role::text = 'pro' and a.deleted_at is null
    loop
      perform public.notify_account(r.account_id, 'clinic_canceled', 'clinic', p_clinic,
        public.clinic_with_time(v.name, v.starts_at) || ' has been canceled.' || coalesce(' ' || v_msg, ''));
    end loop;
  end if;

  -- After the notices, which read the waiting requests.
  update public.late_requests
     set status = 'declined', resolved_at = now(), resolved_by = auth.uid()
   where clinic_id = p_clinic and status = 'pending';

  return v;
end; $function$
;
revoke all on function public.cancel_clinic(uuid, text) from public, anon;
grant execute on function public.cancel_clinic(uuid, text) to authenticated;

CREATE OR REPLACE FUNCTION public.invite_from_pool(p_registration uuid)
 RETURNS registrations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v public.registrations; v_player public.players; v_clinic public.clinics; v_clinic_id uuid;
  v_move_in boolean;
begin
  perform public.require_admin();

  -- The clinic first, locked FOR SHARE so cancel_clinic and this invitation
  -- are serialized; then the conditional transition (hard rule 3).
  select clinic_id into v_clinic_id from public.registrations where id = p_registration;
  select * into v_clinic from public.clinics where id = v_clinic_id for share;
  if found and v_clinic.status = 'canceled' then
    raise exception 'clinic_canceled' using errcode = 'P0001';
  end if;

  -- Before clinic day she places them; on the day they must still say yes.
  -- And only while the player can still cancel without a fee: a 12:30 AM
  -- clinic is "tomorrow" at 10 PM, and a spot they never said yes to must
  -- not make their first chance to cancel a late cancel (the sql-auditor,
  -- 2026-11-04). Inside the cutoff it is an invitation.
  v_move_in := (v_clinic.starts_at at time zone 'America/New_York')::date
             > (now() at time zone 'America/New_York')::date
           and v_clinic.starts_at - now() >= make_interval(hours => public.cancel_cutoff_hours());

  update public.registrations
     set status     = case when v_move_in then 'in'::registration_status else 'response_needed'::registration_status end,
         invited_at = case when v_move_in then invited_at else now() end
   where id = p_registration and status = 'pool'
  returning * into v;
  if not found then
    raise exception 'not_in_pool' using errcode = 'P0001';
  end if;

  select * into v_player from public.players where id = v.player_id;
  if v_move_in then
    -- #1, the same sentence and the same conditions as place_player: only for
    -- a clinic the player can open (a draft is invisible to them).
    if v_clinic.status = 'published' then
      perform public.notify_account(v_player.account_id, 'youre_in', 'registration', v.id,
        'You''re all set for ' || v_clinic.name || ' on '
        || to_char(v_clinic.starts_at at time zone 'America/New_York', 'FMDay') || ' at '
        || to_char(v_clinic.starts_at at time zone 'America/New_York', 'FMHH12:MI AM')
        || '. Looking forward to seeing you on court!');
    end if;
  else
    perform public.notify_account(v_player.account_id, 'invitation_received',
      'registration', v.id,
      'A spot opened in ' || public.clinic_with_time(v_clinic.name, v_clinic.starts_at) || '. Accept or decline.');
  end if;

  return v;
end;
$function$
;
revoke all on function public.invite_from_pool(uuid) from public, anon;
grant execute on function public.invite_from_pool(uuid) to authenticated;

CREATE OR REPLACE FUNCTION public.admin_invite_player(p_clinic uuid, p_player uuid)
 RETURNS registrations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c         public.clinics;
  v_member  boolean;
  v_account uuid;
  v_status  registration_status;
  v         public.registrations;
begin
  perform public.require_admin();

  -- The lock register_for_clinic and place_player take, so this and a
  -- registration by the same player happen one after the other.
  select * into c from public.clinics where id = p_clinic for update;
  if not found then
    raise exception 'clinic_not_found' using errcode = 'P0002';
  end if;
  if c.status = 'canceled' then
    raise exception 'clinic_canceled' using errcode = 'P0001';
  end if;
  -- A draft is invisible to players: an invitation to it could not be opened.
  if c.status <> 'published' then
    raise exception 'clinic_not_published' using errcode = 'P0001';
  end if;
  if c.ends_at <= now() then
    raise exception 'clinic_ended' using errcode = 'P0001';
  end if;

  select p.is_member, p.account_id into v_member, v_account
    from public.players p join public.accounts a on a.id = p.account_id
   where p.id = p_player and a.deleted_at is null;
  if v_member is null then
    raise exception 'player_not_found' using errcode = 'P0002';
  end if;

  -- Accept is the player's own tap, often from the lock screen, and
  -- respond_to_invitation does not ask for the waiver: register_for_clinic
  -- does. Someone invited who never asked to come must have signed it
  -- (decision 0013 §4; the sql-auditor, 2026-11-07).
  if not public.waiver_accepted(v_account) then
    raise exception 'waiver_required' using errcode = 'P0001';
  end if;

  -- Already In, on the Waitlist or invited: her other buttons are for that.
  select status into v_status from public.registrations
   where clinic_id = p_clinic and player_id = p_player
     and status in ('in', 'pool', 'response_needed');
  if found then
    raise exception 'already_registered' using errcode = 'P0001', hint = v_status::text;
  end if;

  insert into public.registrations (
      clinic_id, player_id, status, source, invited_at,
      price_cents_charged, was_member, duration_minutes)
  values (p_clinic, p_player, 'response_needed', 'invite', now(),
          case when v_member then c.member_price_cents else c.nonmember_price_cents end,
          v_member, c.duration_minutes)
  returning * into v;

  -- Her words for an invitation (#2 in the catalogue), the same as from the
  -- Waitlist.
  perform public.notify_account(v_account, 'invitation_received', 'registration', v.id,
    'A spot opened in ' || public.clinic_with_time(c.name, c.starts_at) || '. Accept or decline.');

  return v;
end;
$function$
;
revoke all on function public.admin_invite_player(uuid, uuid) from public, anon;
grant execute on function public.admin_invite_player(uuid, uuid) to authenticated;
