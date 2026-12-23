-- Deleting an account left behind: the child's and parent's names and phone
-- on a walk-in, the member's own late-cancel note, the message on a late
-- request, and who they booked a court with. The privacy policy says they go.
--
-- forget_account_words blanks them, from a deleted_at trigger like the others.
-- Rows stay (hard rule 4). A late-cancel note Tara or a pro wrote is hers and
-- stays (decision 0039). Linking a walk-in now drops the parent's typed name
-- and phone: the child's own account has them.
--
-- The deletion also closes the member's waiting late requests, and
-- place_player refuses a deleted account, as admin_invite_player does.
--
-- The last statement blanks the same fields for accounts deleted before
-- today. Take the backup in this session's changelog entry first.

create function public.forget_account_words(p_account uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  update public.junior_walkins w
     set child_first_name = 'Deleted', child_last_name = 'Player',
         parent_name = '', parent_phone = '', note = ''
    from public.players p
   where p.id = w.player_id and p.account_id = p_account;
  update public.registrations r set cancel_note = null
    from public.players p
   where p.id = r.player_id and p.account_id = p_account
     and r.canceled_by = p_account and r.cancel_note is not null;
  update public.late_requests l set message = null
    from public.players p
   where p.id = l.player_id and p.account_id = p_account and l.message is not null;
  update public.court_bookings b set playing_with = null
   where b.account_id = p_account and b.playing_with is not null;
end;
$$;

create function public.accounts_deleted_forget_words()
returns trigger
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.forget_account_words(new.id);
  update public.late_requests l
     set status = 'declined', resolved_at = now(), resolved_by = new.id
    from public.players p
   where p.id = l.player_id and p.account_id = new.id and l.status = 'pending';
  return null;
end;
$$;
create trigger accounts_deleted_forget_words
  after update of deleted_at on public.accounts
  for each row when (old.deleted_at is null and new.deleted_at is not null)
  execute function public.accounts_deleted_forget_words();

create or replace function public.admin_link_walkin(p_walkin uuid, p_child uuid)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  w public.junior_walkins;
  v_dropin uuid;
begin
  perform public.require_admin();
  select * into w from public.junior_walkins where id = p_walkin for update;
  if not found or w.removed_at is not null then
    raise exception 'walkin_not_found' using errcode = 'P0002';
  end if;
  -- Linked once, never twice (spec 05): someone got there first.
  if w.player_id is not null then
    raise exception 'walkin_already_linked' using errcode = 'P0001';
  end if;
  perform 1 from public.junior_sessions j where j.id = w.session_id for share;
  if exists (select 1 from public.junior_walkins x
              where x.session_id = w.session_id and x.class_date = w.class_date
                and x.player_id = p_child and x.removed_at is null) then
    raise exception 'walkin_already_added' using errcode = 'P0001';
  end if;
  v_dropin := public.junior_walkin_dropin(w.session_id, w.class_date, p_child);
  update public.junior_walkins
     set player_id = p_child, dropin_id = v_dropin, parent_name = '', parent_phone = '', linked_by = auth.uid(), linked_at = now()
   where id = p_walkin and player_id is null and removed_at is null;
  return v_dropin;
end;
$$;

create or replace function public.place_player(p_clinic uuid, p_player uuid, p_status registration_status DEFAULT 'in'::registration_status)
 RETURNS registrations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c         public.clinics;
  v_member  boolean;
  v_account uuid;
  v_prev    registration_status;
  v         public.registrations;
begin
  perform public.require_admin();

  if p_status not in ('in', 'pool', 'response_needed') then
    raise exception 'invalid_status' using errcode = 'P0001';
  end if;

  -- FOR UPDATE: the lock register_for_clinic takes, so a placement and a
  -- registration for this clinic (or two taps of the same placement) happen
  -- one after the other, and v_prev below is exact. It serialises; capacity
  -- still never blocks Tara.
  select * into c from public.clinics where id = p_clinic for update;
  if not found then
    raise exception 'clinic_not_found' using errcode = 'P0002';
  end if;

  select p.is_member, p.account_id into v_member, v_account
    from public.players p join public.accounts a on a.id = p.account_id
   where p.id = p_player and a.deleted_at is null;
  if v_member is null then
    raise exception 'player_not_found' using errcode = 'P0002';
  end if;

  -- Where the player stood before this placement, locked so that their own
  -- Accept landing at the same moment waits for it rather than racing it.
  select status into v_prev from public.registrations
   where clinic_id = p_clinic and player_id = p_player
     and status in ('in', 'pool', 'response_needed')
   for update;

  -- Deliberately ignores the registration window and the capacity: Tara's
  -- judgement overrides both. She said so about invitations ("no, we show you
  -- the numbers, you make the call") and the same applies here.
  insert into public.registrations (
      clinic_id, player_id, status, source,
      price_cents_charged, was_member, duration_minutes)
  values (p_clinic, p_player, p_status, 'admin',
          case when v_member then c.member_price_cents else c.nonmember_price_cents end,
          v_member,
          c.duration_minutes)
  on conflict (clinic_id, player_id) where status in ('in','pool','response_needed')
  -- Tara moving an invitation (source 'invite') anywhere but Response Needed
  -- makes it hers: a later decline goes back to the Waitlist like any other
  -- (20261107000002).
  do update set status = excluded.status,
                source = case when registrations.source = 'invite' and excluded.status <> 'response_needed'
                              then 'admin'::registration_source else registrations.source end
  returning * into v;

  -- #1 You're In, when this placement is what put them in: not when they
  -- were already in, not for a clinic they cannot open or that has started,
  -- and not when the placement is a late request Tara approved in this
  -- transaction (resolve_late_request tells them itself). Nothing for the
  -- Pool: #5 is for registering.
  if v.status = 'in' and v_prev is distinct from 'in'
     and c.status = 'published' and c.starts_at > now()
     and not exists (select 1 from public.late_requests lr
                      where lr.clinic_id = p_clinic and lr.player_id = p_player
                        and lr.status = 'approved' and lr.resolved_at = now()) then
    perform public.notify_account(v_account, 'youre_in', 'registration', v.id,
      'You''re all set for ' || c.name || ' on '
      || to_char(c.starts_at at time zone 'America/New_York', 'FMDay') || ' at '
      || to_char(c.starts_at at time zone 'America/New_York', 'FMHH12:MI AM')
      || '. Looking forward to seeing you on court!');
  end if;

  return v;
end;
$function$;

revoke all on function public.forget_account_words(uuid) from public, anon, authenticated;
revoke all on function public.accounts_deleted_forget_words() from public, anon, authenticated;

select public.forget_account_words(a.id) from public.accounts a where a.deleted_at is not null;
