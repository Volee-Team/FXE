-- 20261210000003_cancel_notice_day_time.sql
--
-- Tara, 2026-12-10 (her "New update for app" text, item 3): "If player
-- cancels 105, indicate which 105 day and time." Her notice read "Maria
-- Alvarez canceled 105." and every 105 has the same name; from Thursday to
-- Saturday two weeks of clinics are open at once, so even a weekday alone can
-- be two clinics. It now reads "Maria Alvarez canceled 105 on Thursday, Dec 17
-- at 9:00 AM.", the suffixes (late fee, note) unchanged.
--
-- The body is copied from the live definition (20261030000002, unchanged
-- since; checked against pg_get_functiondef on the local stack 2026-12-10)
-- with that one sentence changed. The day and time are New York's, taken
-- after AT TIME ZONE (CLAUDE.md, the window rule's first trap), FM so there is
-- no padded weekday and no leading zero, as in Tara's other notices
-- (20261104000001). CREATE OR REPLACE keeps the owner and the grants.

CREATE OR REPLACE FUNCTION public.cancel_registration(p_registration uuid, p_note text DEFAULT NULL::text)
 RETURNS registrations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_row      public.registrations;
  v_player   public.players;
  v_admin    uuid;
  v_starts   timestamptz;
  v_late     boolean := false;
  v_courtesy boolean := false;
  v_note     text := nullif(btrim(coalesce(p_note, '')), '');
  v_prev     registration_status;
  v_clinic   text;
  v_clinic_status clinic_status;
begin
  select * into v_row from public.registrations where id = p_registration for update;
  if not found then
    raise exception 'registration_not_found' using errcode = 'P0002';
  end if;
  if not (public.owns_player(v_row.player_id) or public.is_admin()) then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  -- Held under the row lock above, so it is the status this cancel ends.
  v_prev := v_row.status;

  -- Tara removing someone else's charged spot: refund first (M4).
  if not public.owns_player(v_row.player_id) and public.registration_has_live_fee(p_registration) then
    raise exception 'charged_refund_first' using errcode = 'P0001';
  end if;

  select starts_at, name, status into v_starts, v_clinic, v_clinic_status
    from public.clinics where id = v_row.clinic_id;
  if v_row.status = 'in' and not public.is_admin()
     and v_starts - now() < make_interval(hours => public.cancel_cutoff_hours()) then
    v_late := true;
    v_courtesy := public.courtesy_available(v_row.player_id);
  end if;

  update public.registrations
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid(),
         late_cancel = v_late,
         courtesy_used = v_courtesy,
         cancel_note = case when v_late then left(v_note, 280) else null end
   where id = p_registration
     and status in ('in', 'pool', 'response_needed')
  returning * into v_row;

  if not found then
    raise exception 'already_canceled' using errcode = 'P0001';
  end if;

  select * into v_player from public.players where id = v_row.player_id;

  -- The admins hear about a player's OWN cancellation (#15, the catalogue's
  -- "{player} canceled {clinic}.", suffixes unchanged). An admin removing
  -- someone else already knows: that notice read as the player's act.
  if public.owns_player(v_row.player_id) then
    for v_admin in select public.admin_account_ids() loop
      perform public.notify_account(v_admin, 'player_canceled', 'registration', v_row.id,
        v_player.first_name || ' ' || v_player.last_name || ' canceled ' || v_clinic
        || ' on ' || to_char(v_starts at time zone 'America/New_York', 'FMDay, Mon FMDD')
        || ' at ' || to_char(v_starts at time zone 'America/New_York', 'FMHH12:MI AM') || '.'
        || case when v_late and v_courtesy then ' Late, courtesy used.'
                when v_late then ' Late, fee applies.'
                else '' end
        || case when v_row.cancel_note is not null then ' Note: "' || v_row.cancel_note || '"' else '' end);
    end loop;
  -- Tara removed someone from the Player Pool of a published clinic: her #6,
  -- to them. Removal from You're In! sends nothing: she has no words for it.
  elsif v_prev = 'pool' and v_clinic_status = 'published' then
    perform public.notify_account(v_player.account_id, 'removed_from_pool', 'registration', v_row.id,
      'You''ve been removed from the Waitlist for ' || v_clinic
      || '. Hope to see you at another clinic soon!');
  end if;

  -- What goes back to a player carries no court and no canceler (M6).
  if not public.is_admin() then
    v_row.court_number := null;
    v_row.canceled_by  := null;
  end if;

  return v_row;
end;
$function$
