-- Late requests and drop-in requests catch up with the other doors in.
--
-- request_late_spot asks for a saved card that works, as register_for_clinic
-- and Accept do, in the same words and behind the same switches. Its message
-- stops at 280 characters, like the note on a late cancel.
--
-- Approving a late request for a clinic already over put the player in it
-- with "You're in for ...". It is refused (clinic_ended); Decline still works,
-- and Tara can still place the player herself. A drop-in is approved after its
-- class as before, since that is how she charges a child who played before she
-- answered; the parent is no longer told "See you then". An old request no
-- longer keeps a parent from removing a child.

create or replace function public.request_late_spot(p_clinic uuid, p_player uuid, p_message text DEFAULT NULL::text)
 RETURNS late_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c        public.clinics;
  v_req    public.late_requests;
  v_taken  int;
  v_name   text;
  v_admin  uuid;
  v_kind   public.player_kind;
  a        public.accounts;
begin
  if not public.owns_player(p_player) then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  -- 20261118000002: an archived child asks for nothing (FOR KEY SHARE,
  -- against remove_my_child's FOR UPDATE), and a child only with a
  -- signature on the current junior waiver, as register_for_clinic. An
  -- adult signs the adult waiver (20261210000002, below).
  select kind into v_kind from public.players
   where id = p_player and (is_active or kind = 'adult')
   for key share;
  if not found then
    raise exception 'player_not_found' using errcode = 'P0002';
  end if;

  -- 20261125000002: FOR SHARE, as respond_to_invitation. A cancel in flight
  -- (an UPDATE of this row) makes the request wait and then see 'canceled';
  -- a request in flight makes the cancel wait, and the cancel's own
  -- statements then see it, tell the player and close it. Without it a
  -- request filed while Tara canceled stayed pending, untold
  -- (tests/sql/late_request_cancel_race.sh).
  select * into c from public.clinics where id = p_clinic for share;
  if not found or c.status <> 'published' then
    raise exception 'clinic_not_found' using errcode = 'P0002';
  end if;
  -- 20261130000003, decision 0062: a private clinic takes no request.
  -- Anyone not on it hears what an unpublished clinic says; someone on it,
  -- what they would hear below (register_for_clinic's rule).
  if c.is_private then
    if exists (select 1 from public.registrations r
                where r.clinic_id = p_clinic and r.player_id = p_player
                  and r.status in ('in', 'pool', 'response_needed')) then
      raise exception 'already_registered' using errcode = 'P0001';
    end if;
    raise exception 'clinic_not_found' using errcode = 'P0002';
  end if;
  if c.canceled_at is not null then
    raise exception 'clinic_canceled' using errcode = 'P0001';
  end if;
  -- As register_for_clinic: the kind first, then the child's waiver.
  if (v_kind = 'junior') <> (c.audience = 'juniors') then
    raise exception 'wrong_player_kind' using errcode = 'P0001';
  end if;
  -- register_for_clinic's card check: a saved card, not declined.
  if public.payments_enabled() and public.card_required() and not public.is_admin() then
    select acc.* into a from public.accounts acc
      join public.players p on p.account_id = acc.id where p.id = p_player;
    if a.stripe_customer_id is null or a.card_last4 is null then
      raise exception 'card_required' using errcode = 'P0001';
    end if;
    if a.card_declined_at is not null then
      raise exception 'card_declined' using errcode = 'P0001', hint = coalesce(a.card_decline_code, '');
    end if;
  end if;
  if v_kind = 'junior' then
    if public.junior_waiver_version() is null then
      raise exception 'junior_waiver_not_available' using errcode = 'P0001';
    elsif not public.junior_waiver_signed(p_player) then
      raise exception 'junior_waiver_required' using errcode = 'P0001';
    end if;
  -- 20261210000002, decision 0069: an adult signs the adult waiver before a
  -- spot, as register_for_clinic asks. The apps' wall used to cover this.
  elsif not public.is_admin()
        and not public.waiver_accepted((select account_id from public.players where id = p_player)) then
    raise exception 'waiver_required' using errcode = 'P0001';
  end if;

  -- This path exists only INSIDE the closed window. Before it, the player
  -- registers normally, and offering both would be two doors to one room.
  if c.closes_at is null or now() < c.closes_at then
    raise exception 'registration_still_open' using errcode = 'P0001';
  end if;
  if now() >= c.starts_at then
    raise exception 'clinic_already_started' using errcode = 'P0001';
  end if;

  -- Already in, pooled, or invited: nothing to ask for.
  if exists (select 1 from public.registrations r
              where r.clinic_id = p_clinic and r.player_id = p_player
                and r.status <> 'canceled') then
    raise exception 'already_registered' using errcode = 'P0001';
  end if;

  -- Her condition, verbatim: "assuming there is space and it isn't full".
  -- You're In! and Tara's guests (20261107000003).
  v_taken := public.clinic_taken(p_clinic);
  if v_taken >= c.internal_capacity then
    raise exception 'clinic_full' using errcode = 'P0001';
  end if;

  insert into public.late_requests (clinic_id, player_id, message)
  values (p_clinic, p_player, left(nullif(btrim(coalesce(p_message, '')), ''), 280))
  returning * into v_req;

  -- Tell every admin. This is the "direct message" from her side.
  select p.first_name || ' ' || p.last_name into v_name
    from public.players p where p.id = p_player;

  -- admin_account_ids() returns SETOF uuid, so it is selected FROM, not
  -- unnested. Matches how respond_to_invitation already fans out to admins.
  for v_admin in select public.admin_account_ids() loop
    perform public.notify_account(
      v_admin, 'LATE_REQUEST', 'clinic', p_clinic,
      v_name || ' is asking to join ' || c.name || '.'
      || coalesce(' "' || v_req.message || '"', ''));
  end loop;

  return v_req;
end;
$function$;

create or replace function public.resolve_late_request(p_request uuid, p_approve boolean)
 RETURNS late_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_req   public.late_requests;
  c       public.clinics;
  v_taken int;
  v_acct  uuid;
  v_clinic_id uuid;
begin
  perform public.require_admin();

  -- The clinic first, FOR UPDATE: place_player below takes FOR UPDATE on it
  -- too, and a FOR SHARE here would let two approvals deadlock upgrading.
  select clinic_id into v_clinic_id from public.late_requests where id = p_request;
  select * into c from public.clinics where id = v_clinic_id for update;
  if p_approve and c.status = 'canceled' then
    raise exception 'clinic_canceled' using errcode = 'P0001';
  end if;
  if p_approve and c.ends_at <= now() then
    raise exception 'clinic_ended' using errcode = 'P0001';
  end if;

  -- Hard rule 3: conditional transition. Two taps cannot place someone twice,
  -- and resolving an already-resolved request is a no-op rather than a second
  -- registration.
  update public.late_requests
     set status      = case when p_approve then 'approved' else 'declined' end,
         resolved_at = now(),
         resolved_by = auth.uid()
   where id = p_request and status = 'pending'
  returning * into v_req;

  if not found then
    raise exception 'request_not_pending' using errcode = 'P0001';
  end if;

  if p_approve then
    -- Re-check capacity at approval time. The request was made when there was
    -- room; someone else may have been placed since.
    -- You're In! and Tara's guests (20261107000003).
    v_taken := public.clinic_taken(v_req.clinic_id);
    if v_taken >= c.internal_capacity then
      raise exception 'clinic_full' using errcode = 'P0001';
    end if;

    perform public.place_player(v_req.clinic_id, v_req.player_id, 'in');
  end if;

  select p.account_id into v_acct from public.players p where p.id = v_req.player_id;
  if v_acct is not null then
    perform public.notify_account(
      v_acct,
      case when p_approve then 'LATE_REQUEST_APPROVED' else 'LATE_REQUEST_DECLINED' end,
      'clinic', v_req.clinic_id,
      case when p_approve
           then 'You''re in for ' || c.name || '.'
           else 'Tara couldn''t fit you into ' || c.name || ' this time.' end);
  end if;

  return v_req;
end;
$function$;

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
  -- 0070: the session first, then the drop-in, as every writer takes them,
  -- so a parent's date approved at once counts this approval (or waits for
  -- it). Capacity still never blocks Tara.
  perform 1 from public.junior_sessions j                               -- 0070
   where j.id = (select d.session_id from public.junior_dropins d where d.id = p_dropin)   -- 0070
     for update;                                                        -- 0070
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
  -- as level_request). A deleted account is told nothing, and nobody is told
  -- "See you then" about a class that is over.
  if exists (select 1 from public.accounts a
              where a.id = r.account_id and a.deleted_at is null) then
    if p_approve then
      if now() < public.junior_class_ends_at(r.session_id, r.class_date) then
        perform public.notify_account(r.account_id, 'dropin_approved', 'player', r.player_id,
                                      public.junior_dropin_approved_text(r.session_id, r.class_date));
      end if;
    else                                                                -- 2026-12-10
      perform public.notify_account(r.account_id, 'dropin_declined', 'player', r.player_id,
        (select p.first_name from public.players p where p.id = r.player_id)
        || '''s drop-in on ' || to_char(r.class_date, 'Dy Mon FMDD') || ' wasn''t approved.');
    end if;
  end if;
  return query select p_dropin, v;
end;
$$;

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
                  join public.clinics c on c.id = l.clinic_id
                 where l.player_id = p_child and l.status = 'pending' and c.ends_at > now())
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
