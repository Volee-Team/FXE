-- 20261228000006_one_class_one_fee.sql
--
-- A child in a one-class session (a mini camp) could owe twice for the same
-- two hours (the pre-mortem of 2026-12-27). The parent signs up and waits for
-- Tara; at the gate a pro adds the child as a walk-in, which is an approved
-- drop-in; Tara says yes to the sign-up while the class is on. A sign-up
-- covers only the drop-ins still to come (question 178's default), so the
-- drop-in stayed, and her page offered Charge on both.
--
-- In a session with one class the sign-up and the drop-in are the same class,
-- so the sign-up now covers it after the start too. The rest is the body of
-- 20261203000003, unchanged. In a longer session
-- nothing changes: a drop-in already played is still owed on its own.
-- A drop-in she has charged or marked paid is left alone: canceling it would
-- hide money that was taken.
create or replace function public.junior_signup_covers_dropins(p_session uuid, p_child uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  update public.junior_dropins d
     set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
   where d.session_id = p_session and d.player_id = p_child
     and d.status in ('requested', 'approved')
     and (now() < public.junior_class_starts_at(p_session, d.class_date)
          or ((select count(*) from public.junior_session_dates(p_session)) = 1
              and d.paid_at is null
              and not public.junior_has_live_fee(null, d.id)));
  update public.payments p
     set status = 'canceled', failure_reason = 'dropin_canceled'
   where p.status = 'pending' and p.kind <> 'refund' and p.stripe_payment_intent_id is null
     and p.junior_dropin_id in (select d.id from public.junior_dropins d
                                 where d.session_id = p_session and d.player_id = p_child and d.status = 'canceled');
end;
$$;
revoke all on function public.junior_signup_covers_dropins(uuid, uuid) from public, anon, authenticated;
