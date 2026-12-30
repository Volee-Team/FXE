-- A late request on a full clinic asks Tara "are you sure", then lets her put
-- the player in (decision 0072 point 6, question 216), as Invite and Add do
-- (0051, 0054). Until now the server refused her.
--
-- The first call is still refused with clinic_full, and now carries the count.
-- The app asks, and her yes calls again with p_even_if_full. A call without it
-- (app 1.1.2, a laptop page already open) gets today's answer.
--
-- The body is 20261223000004's with that one check changed. The old version is
-- dropped: beside this one, a two-argument call would match both.

drop function public.resolve_late_request(uuid, boolean);
create function public.resolve_late_request(p_request uuid, p_approve boolean, p_even_if_full boolean default false)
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
    -- 0072: refused once, with the count for her question ("Your clinic is
    -- full (12/12)."); her yes comes back as p_even_if_full.
    if v_taken >= c.internal_capacity and not coalesce(p_even_if_full, false) then
      raise exception 'clinic_full' using errcode = 'P0001',
        hint = v_taken || '/' || c.internal_capacity;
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
$function$
;
revoke all on function public.resolve_late_request(uuid, boolean, boolean) from public, anon, authenticated;
grant execute on function public.resolve_late_request(uuid, boolean, boolean) to authenticated;
