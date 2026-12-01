-- 20261130000007_pros_get_cancel_notices.sql
--
-- Tara, on the 2026-11-30 call: "Whoever is labeled a pro on the app, if I
-- cancel a clinic, they should see." John, 2026-11-30: "yes they get
-- notices" (reversing his 2026-11-27 "drop" in 20261130000004).
--
-- cancel_clinic's notice, with her message when she wrote one, now also goes
-- to every pro (role 'pro', not deleted), once per account (the union). A
-- clinic that was never published still tells nobody. Body copied from
-- 20261125000002; only the marked lines differ. Pinned by
-- tests/sql/pros_get_clinic_messages.sql.

create or replace function public.cancel_clinic(p_clinic uuid, p_message text default null)
 returns public.clinics
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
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
        v.name || ' has been canceled.' || coalesce(' ' || v_msg, ''));
    end loop;
  end if;

  -- After the notices, which read the waiting requests.
  update public.late_requests
     set status = 'declined', resolved_at = now(), resolved_by = auth.uid()
   where clinic_id = p_clinic and status = 'pending';

  return v;
end; $function$;

revoke all on function public.cancel_clinic(uuid, text) from public, anon;
grant execute on function public.cancel_clinic(uuid, text) to authenticated;
